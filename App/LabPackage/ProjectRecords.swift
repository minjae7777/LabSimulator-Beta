// ProjectRecords.swift
// 작업 사본(SwiftData) ↔ records.json 모델. 한 프로젝트(projectID) 범위의 세션·측정·실행만 읽고 쓴다.
// 저장은 context.save()를 직접 쓴다(RecordSyncStore.save는 동기화 큐에 넣으므로 쓰지 않는다).

import Foundation
import SwiftData

@MainActor enum ProjectRecords {
    typealias Freezing = (templates: [AnalysisTemplate], reagents: ReagentCatalog)

    static func hasLocal(projectID: String, in context: ModelContext) throws -> Bool {
        var sessions = FetchDescriptor<MeasurementSession>(predicate: #Predicate { $0.projectID == projectID })
        sessions.fetchLimit = 1
        if try !context.fetch(sessions).isEmpty { return true }
        var runs = FetchDescriptor<SimulationRun>(predicate: #Predicate { $0.projectID == projectID })
        runs.fetchLimit = 1
        return try !context.fetch(runs).isEmpty
    }

    /// 작업 사본 → 파일 모델(정렬됨). 내보내기 전에 syncID·측정 id를 정리하고, `freezing`이 있으면 옛 분석 세션의 스냅샷을 한 번 써 넣는다.
    static func export(projectID: String, in context: ModelContext, freezing: Freezing? = nil) throws -> RecordsFile {
        do {
            try SyncIDBackfill.run(projectID: projectID, in: context)
            let sessions = try fetchSessions(projectID, in: context)
            let runs = try fetchRuns(projectID, in: context)
            var changed = false
            var seen = Set<UUID>()
            for session in sessions {
                if let id = session.syncID, !seen.insert(id).inserted { session.syncID = UUID(); changed = true }
                var ids = Set<UUID>()
                for measurement in session.measurements ?? [] where !ids.insert(measurement.id).inserted {
                    measurement.id = UUID()
                    changed = true
                }
                if let freezing, session.templateVersion != KHPBenchRecords.sessionVersion,
                   session.templateData == nil || session.reagentData == nil,
                   let (template, reagents) = session.analysisSnapshot(templates: freezing.templates, reagents: freezing.reagents) {
                    let encoder = JSONEncoder()
                    if session.templateData == nil { session.templateData = try encoder.encode(template) }
                    if session.reagentData == nil { session.reagentData = try encoder.encode(reagents) }
                    changed = true
                }
            }
            seen = []
            for run in runs {
                if let id = run.syncID, !seen.insert(id).inserted { run.syncID = UUID(); changed = true }
            }
            if changed { try context.save() }
            return RecordsFile(sessions: sessions.map(file), runs: runs.map(file)).canonical()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// 작업 사본을 파일 내용과 똑같이 만든다. 기존 행은 갱신(PersistentIdentifier 유지), 파일에 없는 행은 삭제, 저장은 마지막에 한 번.
    static func replace(projectID: String, with records: RecordsFile, in context: ModelContext) throws {
        try records.validated()
        do {
            var existing: [UUID: MeasurementSession] = [:]
            var obsolete: [MeasurementSession] = []
            for session in try fetchSessions(projectID, in: context) {
                if let id = session.syncID, existing[id] == nil { existing[id] = session } else { obsolete.append(session) }
            }
            for file in records.sessions {
                let session: MeasurementSession
                if let found = existing.removeValue(forKey: file.syncID) {
                    session = found
                } else {
                    session = MeasurementSession(week: file.week, title: file.title)
                    context.insert(session)
                }
                apply(file, to: session, projectID: projectID)
                var rows: [UUID: Measurement] = [:]
                for row in session.measurements ?? [] {
                    if rows[row.id] == nil { rows[row.id] = row } else { context.delete(row) }
                }
                for measurement in file.measurements {
                    let row: Measurement
                    if let found = rows.removeValue(forKey: measurement.id) {
                        row = found
                    } else {
                        row = Measurement(quantityKey: measurement.quantityKey, trial: measurement.trial, value: measurement.value,
                                          unit: measurement.unit, kind: .measured)
                        context.insert(row)
                    }
                    apply(measurement, to: row)
                    row.session = session
                }
                for stale in rows.values { context.delete(stale) }
            }
            for session in obsolete + Array(existing.values) { SyncRecord.deleteSession(session, in: context) }

            var existingRuns: [UUID: SimulationRun] = [:]
            var obsoleteRuns: [SimulationRun] = []
            for run in try fetchRuns(projectID, in: context) {
                if let id = run.syncID, existingRuns[id] == nil { existingRuns[id] = run } else { obsoleteRuns.append(run) }
            }
            for file in records.runs {
                let run: SimulationRun
                if let found = existingRuns.removeValue(forKey: file.syncID) {
                    run = found
                } else {
                    run = SimulationRun(week: file.week, scenarioRaw: file.scenarioRaw, conditionsData: file.conditionsData,
                                        errorsData: file.errorsData, endpointML: file.endpointML,
                                        userReadingML: file.userReadingML, recordedAt: date(file.recordedAt))
                    context.insert(run)
                }
                run.syncID = file.syncID
                run.projectID = projectID
                run.week = file.week
                run.scenarioRaw = file.scenarioRaw
                run.kindRaw = file.kindRaw
                run.releaseID = file.releaseID
                run.contentVersion = file.contentVersion
                run.engineVersion = file.engineVersion
                run.conditionsData = file.conditionsData
                run.errorsData = file.errorsData
                run.endpointML = file.endpointML
                run.userReadingML = file.userReadingML
                run.recordedAt = date(file.recordedAt)
            }
            for run in obsoleteRuns + Array(existingRuns.values) { context.delete(run) }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    // MARK: - 내부

    private static func fetchSessions(_ projectID: String, in context: ModelContext) throws -> [MeasurementSession] {
        try context.fetch(FetchDescriptor(predicate: #Predicate<MeasurementSession> { $0.projectID == projectID },
                                          sortBy: [SortDescriptor(\.createdAt)]))
    }

    private static func fetchRuns(_ projectID: String, in context: ModelContext) throws -> [SimulationRun] {
        try context.fetch(FetchDescriptor(predicate: #Predicate<SimulationRun> { $0.projectID == projectID },
                                          sortBy: [SortDescriptor(\.recordedAt)]))
    }

    private static func date(_ value: Double) -> Date { Date(timeIntervalSinceReferenceDate: value) }

    private static func file(_ session: MeasurementSession) -> RecordsFile.Session {
        RecordsFile.Session(
            syncID: session.syncID!, week: session.week, title: session.title,
            createdAt: session.createdAt.timeIntervalSinceReferenceDate, templateWeek: session.templateWeek,
            templateVersion: session.templateVersion, templateData: session.templateData, reagentData: session.reagentData,
            releaseID: session.releaseID, contentVersion: session.contentVersion, snapshotSource: nil, resultDigest: nil,
            measurements: (session.measurements ?? []).map(file))
    }

    private static func file(_ m: Measurement) -> RecordsFile.Measurement {
        RecordsFile.Measurement(
            id: m.id, quantityKey: m.quantityKey, trial: m.trial, value: m.value, unit: m.unit, kindRaw: m.kindRaw,
            recordedAt: m.recordedAt.timeIntervalSinceReferenceDate, note: m.note, rawText: m.rawText,
            valueType: m.valueType, textValue: m.textValue, isEstimate: m.isEstimate, groupKey: m.groupKey,
            referenceSource: m.referenceSource, derivedFrom: m.derivedFrom)
    }

    private static func file(_ run: SimulationRun) -> RecordsFile.Run {
        RecordsFile.Run(
            syncID: run.syncID!, week: run.week, scenarioRaw: run.scenarioRaw, kindRaw: run.kindRaw,
            releaseID: run.releaseID, contentVersion: run.contentVersion, engineVersion: run.engineVersion,
            conditionsData: run.conditionsData, errorsData: run.errorsData, endpointML: run.endpointML,
            userReadingML: run.userReadingML, recordedAt: run.recordedAt.timeIntervalSinceReferenceDate)
    }

    private static func apply(_ file: RecordsFile.Session, to session: MeasurementSession, projectID: String) {
        session.projectID = projectID
        session.syncID = file.syncID
        session.week = file.week
        session.title = file.title
        session.createdAt = date(file.createdAt)
        session.templateWeek = file.templateWeek
        session.templateVersion = file.templateVersion
        session.templateData = file.templateData
        session.reagentData = file.reagentData
        session.releaseID = file.releaseID
        session.contentVersion = file.contentVersion
    }

    private static func apply(_ file: RecordsFile.Measurement, to m: Measurement) {
        m.id = file.id
        m.quantityKey = file.quantityKey
        m.trial = file.trial
        m.value = file.value
        m.unit = file.unit
        m.kindRaw = file.kindRaw
        m.recordedAt = date(file.recordedAt)
        m.note = file.note
        m.rawText = file.rawText
        m.valueType = file.valueType
        m.textValue = file.textValue
        m.isEstimate = file.isEstimate
        m.groupKey = file.groupKey
        m.referenceSource = file.referenceSource
        m.derivedFrom = file.derivedFrom
    }
}
