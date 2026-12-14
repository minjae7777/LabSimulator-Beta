import Foundation
import SwiftData

enum SyncEntity: String, Codable, CaseIterable {
    case session = "measurement_sessions"
    case measurement = "measurements"
    case progress = "experiment_progress"
    case run = "simulation_runs"
}

struct SyncKey: Hashable, Codable {
    let entity: SyncEntity
    let id: String

    init(_ entity: SyncEntity, _ id: UUID) {
        self.init(entity, id.uuidString.lowercased())
    }

    init(_ entity: SyncEntity, _ id: String) {
        self.entity = entity
        self.id = id
    }
}

enum SyncRecordError: Error {
    case invalidRecord, missingSession, oversizedRecord
}

struct SyncRecord {
    let key: SyncKey
    let body: Data?
    var expectedRevision: Int64? = nil

    static func json(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func object(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncRecordError.invalidRecord
        }
        return value
    }

    static func object(_ data: Data?) throws -> Any {
        guard let data else { return NSNull() }
        return try object(data) as [String: Any]
    }

    static func snapshot(_ value: Any?) throws -> Data? {
        guard let value, !(value is NSNull) else { return nil }
        guard value is [String: Any] else { throw SyncRecordError.invalidRecord }
        return try json(value)
    }

    static let experimentIDs = [
        "volumetric-calibration", "stoichiometry", "khp-naoh", "acetic-naoh", "buffer", "permanganate-redox",
        "equilibrium", "kinetics", "calorimetry", "recrystallization", "metal-reactivity", "gas-laws"
    ]

    static func experimentID(_ week: Int) throws -> String {
        guard (2...13).contains(week) else { throw SyncRecordError.invalidRecord }
        return experimentIDs[week - 2]
    }

    static func week(_ id: Any?) throws -> Int {
        guard let id = id as? String, let index = experimentIDs.firstIndex(of: id) else {
            throw SyncRecordError.invalidRecord
        }
        return index + 2
    }

    static func time(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon))
    }

    static func date(_ raw: Any?) throws -> Date {
        guard let raw = raw as? String,
              let result = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw))
                ?? (try? Date.ISO8601FormatStyle().parse(raw)) else {
            throw SyncRecordError.invalidRecord
        }
        return result
    }

    static func session(_ session: MeasurementSession, deleting: Bool = false) throws -> Self {
        let id = session.syncID ?? UUID()
        session.syncID = id
        let body = deleting ? nil : try json([
            "experiment_id": experimentID(session.week),
            "title": session.title,
            "created_at": time(session.createdAt),
            "template_week": session.templateWeek as Any? ?? NSNull(),
            "template_version": session.templateVersion as Any? ?? NSNull(),
            "template_snapshot": object(session.templateData),
            "release_id": session.releaseID?.uuidString.lowercased() as Any? ?? NSNull(),
            "content_version": session.contentVersion as Any? ?? NSNull(),
            "reagent_snapshot": object(session.reagentData)
        ])
        return Self(key: SyncKey(.session, id), body: body)
    }

    static func measurement(_ measurement: Measurement, deleting: Bool = false) throws -> Self {
        guard let sessionID = measurement.session?.syncID else { throw SyncRecordError.missingSession }
        let body = deleting ? nil : try json([
            "session_id": sessionID.uuidString.lowercased(),
            "quantity_key": measurement.quantityKey,
            "trial": measurement.trial,
            "value": measurement.value,
            "unit": measurement.unit,
            "kind": measurement.kindRaw,
            "recorded_at": time(measurement.recordedAt),
            "note": measurement.note,
            "raw_text": measurement.rawText,
            "value_type": measurement.valueType,
            "text_value": measurement.textValue as Any? ?? NSNull(),
            "is_estimate": measurement.isEstimate,
            "group_key": measurement.groupKey as Any? ?? NSNull(),
            "reference_source": measurement.referenceSource as Any? ?? NSNull(),
            "derived_from": measurement.derivedFrom.map { $0.uuidString.lowercased() }
        ])
        return Self(key: SyncKey(.measurement, measurement.id), body: body)
    }

    private static let scheduledDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = ExperimentSchedule.calendar
        formatter.timeZone = ExperimentSchedule.calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func progress(_ progress: ExperimentProgress) throws -> Self {
        Self(key: SyncKey(.progress, try experimentID(progress.week)), body: try json([
            "scheduled_date": progress.scheduledDate.map(scheduledDateFormatter.string) as Any? ?? NSNull(),
            "memo": progress.memo,
            "rehearsal_completed_at": progress.rehearsalCompletedAt.map(time) as Any? ?? NSNull()
        ]))
    }

    static func run(_ run: SimulationRun, deleting: Bool = false) throws -> Self {
        let id = run.syncID ?? UUID()
        run.syncID = id
        let conditions = deleting ? [:] : try object(run.conditionsData)
        let body = deleting ? nil : try json([
            "experiment_id": experimentID(run.week),
            "scenario_id": run.scenarioRaw,
            "kind": run.kindRaw,
            "conditions": conditions,
            "errors": run.errorsData.isEmpty ? [:] : object(run.errorsData),
            "endpoint_ml": run.endpointML,
            "user_reading_ml": run.userReadingML,
            "release_id": run.releaseID?.uuidString.lowercased() as Any? ?? NSNull(),
            "engine_version": run.engineVersion as Any? ?? NSNull(),
            "content_version": run.contentVersion as Any? ?? NSNull(),
            "seed": conditions["seed"] ?? NSNull(),
            "recorded_at": time(run.recordedAt)
        ])
        return Self(key: SyncKey(.run, id), body: body)
    }

    static func key(_ entity: SyncEntity, _ row: [String: Any]) throws -> SyncKey {
        if entity == .progress, let id = row["experiment_id"] as? String {
            _ = try week(id)
            return SyncKey(.progress, id)
        }
        guard let raw = row["id"] as? String, let id = UUID(uuidString: raw) else {
            throw SyncRecordError.invalidRecord
        }
        return SyncKey(entity, id)
    }

    static func deleteSession(_ session: MeasurementSession, in context: ModelContext) {
        for measurement in session.measurements ?? [] { context.delete(measurement) }
        context.delete(session)
    }

    static func apply(_ key: SyncKey, row: [String: Any]?, in context: ModelContext) throws {
        if key.entity == .progress {
            let week = try week(key.id)
            let existing = try context.fetch(FetchDescriptor<ExperimentProgress>(predicate: #Predicate { $0.week == week })).first
            guard let row, let memo = row["memo"] as? String else {
                if let existing { context.delete(existing) }
                return
            }
            let progress = existing ?? ExperimentProgress(week: week)
            progress.scheduledDate = (row["scheduled_date"] as? String).flatMap(scheduledDateFormatter.date)
            progress.rehearsalCompletedAt = try (row["rehearsal_completed_at"] as? String).map { try date($0) }
            progress.memo = memo
            if existing == nil { context.insert(progress) }
            return
        }
        guard let id = UUID(uuidString: key.id) else { throw SyncRecordError.invalidRecord }
        let active = row.flatMap { $0["deleted_at"] is NSNull ? $0 : nil }
        switch key.entity {
        case .progress:
            throw SyncRecordError.invalidRecord
        case .run:
            let existing = try context.fetch(FetchDescriptor<SimulationRun>(predicate: #Predicate { $0.syncID == id })).first
            guard let active else {
                if let existing { context.delete(existing) }
                return
            }
            guard let scenario = active["scenario_id"] as? String,
                  active["kind"] as? String == MeasurementKind.simulated.rawValue,
                  let conditions = try snapshot(active["conditions"]),
                  let errors = active["errors"] as? [String: Any],
                  let endpoint = active["endpoint_ml"] as? Double, let reading = active["user_reading_ml"] as? Double
            else { throw SyncRecordError.invalidRecord }
            let week = try week(active["experiment_id"])
            let recordedAt = try date(active["recorded_at"])
            let errorsData = errors.isEmpty ? Data() : try json(errors)
            let run = existing ?? SimulationRun(week: week, scenarioRaw: scenario, conditionsData: conditions,
                                               errorsData: errorsData, endpointML: endpoint, userReadingML: reading,
                                               recordedAt: recordedAt)
            run.syncID = id
            run.week = week
            run.scenarioRaw = scenario
            run.conditionsData = conditions
            run.errorsData = errorsData
            run.endpointML = endpoint
            run.userReadingML = reading
            run.recordedAt = recordedAt
            run.releaseID = (active["release_id"] as? String).flatMap(UUID.init(uuidString:))
            run.engineVersion = active["engine_version"] as? Int
            run.contentVersion = active["content_version"] as? Int
            if existing == nil { context.insert(run) }
        case .session:
            let existing = try context.fetch(FetchDescriptor<MeasurementSession>(predicate: #Predicate { $0.syncID == id })).first
            guard let active else {
                if let existing { deleteSession(existing, in: context) }
                return
            }
            guard let title = active["title"] as? String else { throw SyncRecordError.invalidRecord }
            let week = try week(active["experiment_id"])
            let session = existing ?? MeasurementSession(week: week, title: title)
            session.syncID = id
            session.title = title
            session.week = week
            session.createdAt = try date(active["created_at"])
            session.templateWeek = active["template_week"] as? Int
            session.templateVersion = active["template_version"] as? Int
            session.templateData = try snapshot(active["template_snapshot"])
            session.releaseID = (active["release_id"] as? String).flatMap(UUID.init(uuidString:))
            session.contentVersion = active["content_version"] as? Int
            session.reagentData = try snapshot(active["reagent_snapshot"])
            if existing == nil { context.insert(session) }
        case .measurement:
            let existing = try context.fetch(FetchDescriptor<Measurement>(predicate: #Predicate { $0.id == id })).first
            guard let active else {
                if let existing { context.delete(existing) }
                return
            }
            guard let parent = (active["session_id"] as? String).flatMap(UUID.init(uuidString:)),
                  let key = active["quantity_key"] as? String, let trial = active["trial"] as? Int,
                  let value = active["value"] as? Double, let unit = active["unit"] as? String,
                  let rawKind = active["kind"] as? String, let kind = MeasurementKind(rawValue: rawKind),
                  let note = active["note"] as? String, let rawText = active["raw_text"] as? String,
                  let valueType = active["value_type"] as? String, let isEstimate = active["is_estimate"] as? Bool,
                  let derived = active["derived_from"] as? [String] else { throw SyncRecordError.invalidRecord }
            guard let session = try context.fetch(FetchDescriptor<MeasurementSession>(predicate: #Predicate { $0.syncID == parent })).first
            else { throw SyncRecordError.missingSession }
            let measurement = existing ?? Measurement(quantityKey: key, trial: trial, value: value, unit: unit, kind: kind)
            measurement.id = id
            measurement.quantityKey = key
            measurement.trial = trial
            measurement.value = value
            measurement.unit = unit
            measurement.kindRaw = rawKind
            measurement.recordedAt = try date(active["recorded_at"])
            measurement.note = note
            measurement.rawText = rawText
            measurement.valueType = valueType
            measurement.textValue = active["text_value"] as? String
            measurement.isEstimate = isEstimate
            measurement.groupKey = active["group_key"] as? String
            measurement.referenceSource = active["reference_source"] as? String
            measurement.derivedFrom = derived.compactMap(UUID.init(uuidString:))
            if existing == nil { context.insert(measurement) }
            measurement.session = session
        }
    }
}
