import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// 2c: SwiftData 작업 사본 ↔ records.json. 모든 시험은 프로젝트(projectID) 범위만 건드리는지 함께 확인합니다.
@MainActor
enum ProjectFixtures {
    static func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    static func reagents() throws -> ReagentCatalog { try CatalogLoader.reagents(in: AnalysisFixtures.bundle) }

    /// 4주차 분석 세션(측정값 5종) 하나. 시약 스냅샷을 담는다.
    @discardableResult
    static func analysisSession(_ projectID: String?, title: String = "분석", naoh: String = "24.5",
                                in context: ModelContext) throws -> MeasurementSession {
        let template = try AnalysisFixtures.template(4)
        let session = try MeasurementSession.capturing(title: title, template: template, content: nil, reagents: reagents())
        session.projectID = projectID
        context.insert(session)
        let rows: [(String, String, [String])] = [
            ("main", "khpMass", ["0.5", "0.5", "0.5"]), ("main", "waterVolume", ["50", "50", "50"]),
            ("main", "naohVolume", [naoh, "22", "23"]), ("prep", "naohMass", ["0.4"]), ("prep", "naohPrepVolume", ["100"]),
        ]
        for (group, key, values) in rows {
            let field = try #require(template.inputs.first { $0.key == key && $0.group == group })
            for (index, raw) in values.enumerated() {
                let record = try LabSimulator.Measurement.userEntered(quantityKey: key, trial: index + 1,
                    value: AnalysisTemplate.Input.number(raw) ?? 0, unit: field.unit.isEmpty ? "—" : field.unit, in: session)
                record.groupKey = group
                record.rawText = raw
                record.valueType = field.valueType.rawValue
                context.insert(record)
            }
        }
        try context.save()
        return session
    }

    /// 분석 세션 + (kind 3종 · 파생 관계가 있는) 측정 + 실험대 세션 2종 + 실행 하나.
    static func fill(_ container: ModelContainer, project pid: String) throws {
        let context = ModelContext(container)
        let session = try analysisSession(pid, in: context)
        let measured = try #require(session.measurements?.first)
        let calculated = LabSimulator.Measurement(quantityKey: "calc", trial: 1, value: 1.5, unit: "g", kind: .calculated, derivedFrom: [measured.id])
        let simulated = LabSimulator.Measurement(quantityKey: "sim", trial: 2, value: 2.5, unit: "mL", kind: .simulated)
        simulated.textValue = "관찰"; simulated.isEstimate = true; simulated.groupKey = "main"; simulated.referenceSource = "출처"
        for record in [calculated, simulated] { record.session = session; context.insert(record) }
        try SimulationRun.record(week: 5, scenarioRaw: "acetic-naoh", conditionsData: Data("조건".utf8), errorsData: Data("오차".utf8),
                                 endpointML: 20.25, userReadingML: 20.5, projectID: pid, in: context)
        try LabBenchRecords(container: container).save(Data(#"{"a":1}"#.utf8), week: 5, projectID: pid, title: "공통 실험대")
        let khp = KHPBenchRecords(container: container)
        let id = try #require(UUID(uuidString: pid))
        _ = try khp.projectSession(id, title: "KHP")
        try khp.update(1, source: .measured, in: id) { try $0.edit([.mass: "0.5004"]) }
        try khp.saveBenchState(Data("상태".utf8), in: id)
    }

    /// projectID가 pid가 아닌 모든 행의 내용 요약(범위 격리 확인용).
    static func outside(_ container: ModelContainer, excluding pid: String) throws -> [String] {
        let context = ModelContext(container)
        let sessions = try context.fetch(FetchDescriptor<MeasurementSession>()).filter { $0.projectID != pid }.map { s in
            "\(s.projectID ?? "-")|\(String(describing: s.syncID))|\(s.title)|\(s.templateData?.base64EncodedString() ?? "")|"
                + (s.measurements ?? []).map { "\($0.id):\($0.value):\($0.kindRaw):\($0.rawText)" }.sorted().joined(separator: ",")
        }
        let runs = try context.fetch(FetchDescriptor<SimulationRun>()).filter { $0.projectID != pid }.map {
            "\($0.projectID ?? "-")|\(String(describing: $0.syncID))|\($0.scenarioRaw)|\($0.endpointML)"
        }
        return (sessions + runs).sorted()
    }

    static func count<T: PersistentModel>(_ type: T.Type, _ container: ModelContainer) throws -> Int {
        try ModelContext(container).fetchCount(FetchDescriptor<T>())
    }
}

@MainActor
struct ProjectRecordsTests {
    private let pid = UUID().uuidString

    private func exported(_ container: ModelContainer, _ projectID: String? = nil) throws -> RecordsFile {
        try ProjectRecords.export(projectID: projectID ?? pid, in: ModelContext(container))
    }

    private func filled() throws -> (ModelContainer, RecordsFile) {
        let container = try ProjectFixtures.container()
        try ProjectFixtures.fill(container, project: pid)
        return (container, try exported(container))
    }

    @Test func roundTripIsByteIdentical() throws {
        let (_, records) = try filled()
        #expect(records.sessions.count == 3 && records.runs.count == 1)
        #expect(records.sessions.contains { $0.templateData != nil && $0.reagentData != nil && $0.measurements.count == 11 + 2 })
        let other = try ProjectFixtures.container()
        try ProjectRecords.replace(projectID: pid, with: records, in: ModelContext(other))
        #expect(try exported(other).encoded() == records.encoded())
    }

    @Test func replaceTwiceKeepsRowCounts() throws {
        let (_, records) = try filled()
        let other = try ProjectFixtures.container()
        for _ in 0..<2 { try ProjectRecords.replace(projectID: pid, with: records, in: ModelContext(other)) }
        #expect(try ProjectFixtures.count(MeasurementSession.self, other) == 3)
        #expect(try ProjectFixtures.count(SimulationRun.self, other) == 1)
        #expect(try ProjectFixtures.count(LabSimulator.Measurement.self, other) == records.sessions.reduce(0) { $0 + $1.measurements.count })
    }

    @Test func fileDeletionsAreReflectedAndLocalDeletionsExport() throws {
        var (container, records) = try filled()
        let context = ModelContext(container)
        var trimmed = records
        let analysis = try #require(trimmed.sessions.firstIndex { $0.measurements.count > 10 })
        let droppedMeasurement = trimmed.sessions[analysis].measurements.removeLast().id
        let droppedSession = trimmed.sessions.remove(at: trimmed.sessions.firstIndex { $0.templateVersion == -1 && $0.week == 5 }!).syncID
        let droppedRun = trimmed.runs.removeLast().syncID
        try ProjectRecords.replace(projectID: pid, with: trimmed, in: context)
        let after = try exported(container)
        #expect(after.sessions.count == 2 && after.runs.isEmpty)
        #expect(!after.sessions.contains { $0.syncID == droppedSession })
        #expect(!after.sessions.flatMap(\.measurements).contains { $0.id == droppedMeasurement })
        #expect(!after.runs.contains { $0.syncID == droppedRun })
        #expect(try ProjectFixtures.count(LabSimulator.Measurement.self, container) == trimmed.sessions.reduce(0) { $0 + $1.measurements.count })

        // 작업 사본에서 지우면 내보내기에서도 사라진다. 파일 모델로 되살아나지 않는다.
        let session = try #require(try context.fetch(FetchDescriptor<MeasurementSession>()).first { $0.syncID == after.sessions[0].syncID })
        try RecordSyncStore.delete(session, in: context)
        #expect(try exported(container).sessions.count == 1)
        records = try exported(container)
        #expect(records.sessions.allSatisfy { $0.syncID != after.sessions[0].syncID })
    }

    @Test func existingRowsKeepIdentityAndGetUpdated() throws {
        let (container, records) = try filled()
        let context = ModelContext(container)
        let before = try context.fetch(FetchDescriptor<MeasurementSession>()).map(\.persistentModelID)
        let beforeRun = try context.fetch(FetchDescriptor<SimulationRun>()).map(\.persistentModelID)
        var edited = records
        for index in edited.sessions.indices { edited.sessions[index].title += "!" }
        let measurement = try #require(edited.sessions.firstIndex { $0.measurements.count > 10 })
        edited.sessions[measurement].measurements[0].value = 99
        edited.runs[0].endpointML = 7
        try ProjectRecords.replace(projectID: pid, with: edited, in: context)
        let sessions = try context.fetch(FetchDescriptor<MeasurementSession>())
        #expect(Set(sessions.map(\.persistentModelID)) == Set(before) && sessions.allSatisfy { $0.title.hasSuffix("!") })
        #expect(try context.fetch(FetchDescriptor<SimulationRun>()).map(\.persistentModelID) == beforeRun)
        #expect(try exported(container).encoded() == edited.encoded())
    }

    @Test func otherRowsAreNeitherExportedNorTouched() throws {
        let other = UUID().uuidString
        let container = try ProjectFixtures.container()
        let context = ModelContext(container)
        try ProjectFixtures.analysisSession(nil, title: "기본 주차", in: context)
        try SimulationRun.record(week: 5, scenarioRaw: "acetic-naoh", conditionsData: Data(), endpointML: 1, userReadingML: 1, projectID: nil, in: context)
        try ProjectFixtures.fill(container, project: other)
        try ProjectFixtures.fill(container, project: pid)
        let untouched = try ProjectFixtures.outside(container, excluding: pid)
        let records = try exported(container)
        #expect(records.sessions.count == 3 && !records.sessions.contains { $0.title == "기본 주차" })

        var empty = records
        empty.sessions = []; empty.runs = []
        try ProjectRecords.replace(projectID: pid, with: empty, in: context)
        #expect(try ProjectFixtures.outside(container, excluding: pid) == untouched)
        try ProjectRecords.replace(projectID: pid, with: records, in: context)
        #expect(try ProjectFixtures.outside(container, excluding: pid) == untouched)
        #expect(try ProjectRecords.hasLocal(projectID: pid, in: context))
        #expect(try !ProjectRecords.hasLocal(projectID: UUID().uuidString, in: context))
    }

    @Test func kindsArePreserved() throws {
        let (_, records) = try filled()
        let other = try ProjectFixtures.container()
        try ProjectRecords.replace(projectID: pid, with: records, in: ModelContext(other))
        let kinds = Set(try exported(other).sessions.flatMap(\.measurements).map(\.kindRaw))
        #expect(kinds == ["measured", "calculated", "simulated"])
        #expect(try exported(other).runs[0].kindRaw == "simulated")
        let derived = try exported(other).sessions.flatMap(\.measurements).first { $0.kindRaw == "calculated" }
        #expect(derived?.derivedFrom.count == 1 && derived?.textValue == nil)
    }

    @Test func failedReplaceLeavesWorkingCopyUnchanged() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        func open(allowsSave: Bool) throws -> ModelContainer {
            try ModelContainer(for: Schema([ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self, SimulationRun.self]),
                               configurations: [ModelConfiguration(url: directory.appendingPathComponent("records.store"), allowsSave: allowsSave, cloudKitDatabase: .none)])
        }
        let before: RecordsFile
        do {
            let writable = try open(allowsSave: true)
            try ProjectFixtures.fill(writable, project: pid)
            before = try exported(writable)
        }
        let readonly = try open(allowsSave: false)
        var edited = before
        edited.sessions.removeLast()
        edited.runs = []
        edited.sessions[0].title = "바뀜"
        #expect(throws: (any Error).self) { try ProjectRecords.replace(projectID: pid, with: edited, in: ModelContext(readonly)) }
        #expect(try exported(readonly).encoded() == before.encoded())
    }

    @Test func importedRowsAreInvisibleToAccountSync() throws {
        let (_, records) = try filled()
        let other = try ProjectFixtures.container()
        let context = ModelContext(other)
        try ProjectRecords.replace(projectID: pid, with: records, in: context)
        #expect(try context.fetch(RecordSyncStore.importableSessions).isEmpty)
        #expect(try context.fetch(RecordSyncStore.importableRuns).isEmpty)
    }

    @Test func benchRecordsReadTheSameAfterRoundTrip() throws {
        let (source, records) = try filled()
        let target = try ProjectFixtures.container()
        try ProjectRecords.replace(projectID: pid, with: records, in: ModelContext(target))
        let id = try #require(UUID(uuidString: pid))
        for kind in [KHPBenchTrial.Source.measured, .simulated] {
            #expect(try KHPBenchRecords(container: target).trials(in: id, source: kind) == KHPBenchRecords(container: source).trials(in: id, source: kind))
        }
        #expect(try KHPBenchRecords(container: target).trials(in: id, source: .measured)[0].readings[.mass] == "0.5004")
        let state = try #require(try KHPBenchRecords(container: target).benchState(in: id))
        #expect(try state.data == Data("상태".utf8) && state.savedAt == KHPBenchRecords(container: source).benchState(in: id)?.savedAt)
        let lab = try #require(try LabBenchRecords(container: target).load(week: 5, projectID: pid))
        let original = try #require(try LabBenchRecords(container: source).load(week: 5, projectID: pid))
        #expect(lab.data == original.data && lab.savedAt == original.savedAt)
    }

    @Test func duplicateIdentifiersAreRepairedNotDeleted() throws {
        let container = try ProjectFixtures.container()
        let context = ModelContext(container)
        let first = try ProjectFixtures.analysisSession(pid, title: "하나", in: context)
        let second = try ProjectFixtures.analysisSession(pid, title: "둘", in: context)
        second.syncID = first.syncID
        let duplicate = try #require(second.measurements?.first)
        let sibling = try #require(second.measurements?.last)
        sibling.id = duplicate.id
        try context.save()
        let records = try ProjectRecords.export(projectID: pid, in: context)
        #expect(records.sessions.count == 2 && Set(records.sessions.map(\.syncID)).count == 2)
        #expect(records.sessions.allSatisfy { Set($0.measurements.map(\.id)).count == $0.measurements.count && $0.measurements.count == 11 })
        #expect(try ProjectFixtures.count(MeasurementSession.self, container) == 2)
    }

    @Test func legacySessionsAreFrozenOnce() throws {
        let container = try ProjectFixtures.container()
        let context = ModelContext(container)
        let session = try ProjectFixtures.analysisSession(pid, in: context)
        session.templateData = nil
        session.reagentData = nil
        try context.save()
        let templates = [try AnalysisFixtures.template(4)]
        let catalog = try ProjectFixtures.reagents()
        let first = try ProjectRecords.export(projectID: pid, in: context, freezing: (templates, catalog))
        #expect(first.sessions[0].templateData != nil && first.sessions[0].reagentData != nil && first.sessions[0].releaseID == nil)
        let changed = ReagentCatalog(schemaVersion: 99, reagents: [], products: [])
        let second = try ProjectRecords.export(projectID: pid, in: context, freezing: (templates, changed))
        #expect(try second.encoded() == first.encoded())
        #expect(try ProjectRecords.export(projectID: pid, in: context).encoded() == first.encoded())
    }

    /// 문서화용: 같은 컨테이너의 다른 ModelContext가 save()할 때 ModelContext.didSave 알림이 오는지.
    @Test func didSaveFromSiblingContext() throws {
        nonisolated final class Seen: @unchecked Sendable { var fromWriter = 0; var keys: [String] = [] }
        let seen = Seen()
        let container = try ProjectFixtures.container()
        let watcher = ModelContext(container)
        let writer = ModelContext(container)
        let writerID = ObjectIdentifier(writer)
        let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            guard let sender = note.object as AnyObject?, ObjectIdentifier(sender) == writerID else { return }
            seen.fromWriter += 1
            seen.keys = (note.userInfo?.keys.map { "\($0)" } ?? []).sorted()
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let session = MeasurementSession(week: 1, title: "t")
        session.projectID = pid
        writer.insert(session)
        try writer.save()
        #expect(seen.fromWriter == 1 && seen.keys == ["deleted", "historyTokens", "inserted", "updated"])
        _ = watcher
    }
}
