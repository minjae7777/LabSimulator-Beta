import ChemCore
import Foundation
import SwiftData
import Testing
@testable import LabSimulator

@MainActor struct RecordSyncTests {
    private struct Spec: Decodable {
        struct Login: Decodable { let email: String; let password: String }
        let endpoint: String
        let publicKey: String
        let owner: Login
        let other: Login
        let releaseID: UUID
        let package: String
        let templates: String

        static func read() throws -> (Self, URL) {
            let path = try #require(ProcessInfo.processInfo.environment["LAB_RECORD_SYNC_SPEC"])
            let file = URL(filePath: path)
            return (try JSONDecoder().decode(Self.self, from: Data(contentsOf: file)), file.deletingLastPathComponent())
        }
    }

    private static let fixtureDate = Date(timeIntervalSince1970: 1_767_232_800)
    private static let measurementID = UUID(uuidString: "e087f26c-e36d-483e-8305-d2a9160e58a7")!

    /// 저장소가 열려 있는 동안 임시 폴더를 지우면 sqlite가 "vnode unlinked while in use" 경고를 냅니다. 폴더는 지우지 않고 시스템 임시 폴더에 맡깁니다.
    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func bundledContent() throws -> ([AnalysisTemplate], ReagentCatalog) {
        (try AnalysisTemplateCatalog.load().templates, try CatalogLoader.reagents())
    }

    private func legacyStore() throws -> ModelContainer {
        try ModelContainer(for: MeasurementSession.self, ExperimentProgress.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func createMeasurement(in context: ModelContext, content: PublishedKHP?) throws -> MeasurementSession {
        let bundled = try bundledContent().0
        let template = try #require(content?.template ?? bundled.first { $0.week == 4 })
        let session = try MeasurementSession.capturing(title: "복제한 KHP 세션", template: template, content: content)
        session.createdAt = Self.fixtureDate
        context.insert(session)
        let measurement = try Measurement.userEntered(quantityKey: "khp.mass", trial: 1, value: 0.4, unit: "g", in: session)
        measurement.id = Self.measurementID
        measurement.rawText = "0.4000"
        measurement.recordedAt = Self.fixtureDate
        context.insert(measurement)
        try context.save()
        return session
    }

    private func store(_ root: URL, _ name: String) throws -> RecordSyncStore {
        try RecordSyncStore(RecordSyncStore.accountContainer(at: root.appending(path: name + ".store")))
    }

    private func fetch<T: PersistentModel>(_ type: T.Type, _ store: RecordSyncStore) throws -> [T] {
        try store.container.mainContext.fetch(FetchDescriptor<T>())
    }

    @Test func stagingUsesHTTPSPublishableKeyAndItsOwnRecordDirectory() throws {
        let project = "https://aaaaaaaaaaaaaaaaaaaa.supabase.co"
        let key = "sb_publishable_test"
        let staging = try #require(RecordSyncClient(endpoint: project, publicKey: key, staging: true))
        let local = try #require(RecordSyncClient(endpoint: "http://127.0.0.1:55441", publicKey: key))
        let other = try #require(RecordSyncClient(endpoint: "https://bbbbbbbbbbbbbbbbbbbb.supabase.co",
                                                 publicKey: key, staging: true))
        for endpoint in ["http://aaaaaaaaaaaaaaaaaaaa.supabase.co", project + "/rest/v1", project + ".example.com",
                         project + "?x=1", "http://127.0.0.1:55441"] {
            #expect(RecordSyncClient(endpoint: endpoint, publicKey: key, staging: true) == nil)
        }
        #expect(RecordSyncClient(endpoint: project, publicKey: "sb_secret_test", staging: true) == nil)
        #expect(RecordSyncClient(endpoint: project, publicKey: key) == nil)
        let owner = UUID()
        let root = FileManager.default.temporaryDirectory
        #expect(staging.storeURL(for: owner, in: root) != local.storeURL(for: owner, in: root))
        #expect(staging.storeURL(for: owner, in: root) != other.storeURL(for: owner, in: root))
    }

    @Test func legacyCopyKeepsIdentityAndRollsBackFailedAtomicEdit() throws {
        let root = try temporaryDirectory()
        let source = try legacyStore()
        let legacy = source.mainContext
        let session = try createMeasurement(in: legacy, content: nil)
        session.syncID = nil
        try legacy.save()

        let benchID = try KHPBenchRecords(container: source).createSession(title: "기기 전용 실험대")
        try KHPBenchRecords(container: source).update(1, source: .measured, in: benchID) {
            try $0.edit([.mass: "0.5000"])
        }
        let account = try store(root, "copy")
        #expect(try account.state().operations.isEmpty)
        #expect(try fetch(MeasurementSession.self, account).isEmpty)
        try account.importLegacy(from: legacy)
        #expect(try fetch(MeasurementSession.self, account).count == 1)
        #expect(try KHPBenchRecords(container: source).trials(in: benchID, source: .measured)[0].readings[.mass] == "0.5000")
        let assigned = try #require(session.syncID)
        let copied = try #require(try fetch(MeasurementSession.self, account).first)
        #expect(copied.syncID == assigned)
        #expect(copied.templateVersion == session.templateVersion)
        let measurement = try #require(copied.measurements?.first)
        #expect(measurement.id == Self.measurementID)
        #expect(measurement.rawText == "0.4000")
        #expect(measurement.unit == "g")
        let ids = try account.state().operations.map(\.id)
        #expect(ids.count == 2)
        try account.importLegacy(from: legacy)
        #expect(try account.state().operations.map(\.id) == ids)

        measurement.rawText = String(repeating: "a", count: 520 * 1024)
        #expect(throws: SyncRecordError.oversizedRecord) {
            try RecordSyncStore.save(in: account.container.mainContext) { [try SyncRecord.measurement(measurement)] }
        }
        #expect(try account.state().operations.map(\.id) == ids)
        #expect(try fetch(Measurement.self, account).first?.rawText == "0.4000")
    }

    #if os(macOS)
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LAB_RECORD_SYNC_SPEC"] != nil))
    func persistOfflineFixture() async throws {
        let (spec, root) = try Spec.read()
        let content = try KHPPackage.validate(Data(contentsOf: URL(filePath: spec.package)),
                                              templateData: Data(contentsOf: URL(filePath: spec.templates)),
                                              releaseID: spec.releaseID)
        let source = try legacyStore()
        let legacy = source.mainContext
        let session = try createMeasurement(in: legacy, content: content)
        session.syncID = nil
        try legacy.save()
        let firstDevice = try store(root, "device-a")
        try firstDevice.importLegacy(from: legacy)
        let operationIDs = try firstDevice.state().operations.map(\.id)
        #expect(operationIDs.count == 2)
        do {
            try await firstDevice.synchronize { _, _ in throw URLError(.notConnectedToInternet) }
            Issue.record("Expected an offline failure")
        } catch let error as URLError {
            #expect(error.code == .notConnectedToInternet)
        }
        #expect(try firstDevice.state().operations.first?.attempted == true)
        #expect(try firstDevice.state().operations.map(\.id) == operationIDs)
        try JSONEncoder().encode(operationIDs).write(to: root.appending(path: "offline-operations.json"), options: .atomic)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LAB_RECORD_SYNC_SPEC"] != nil))
    func liveReplicasResumeAndStayIsolated() async throws {
        let (spec, root) = try Spec.read()
        let operationIDs = try JSONDecoder().decode([UUID].self, from: Data(contentsOf: root.appending(path: "offline-operations.json")))
        let client = try #require(RecordSyncClient(endpoint: spec.endpoint, publicKey: spec.publicKey,
                                                  keychainService: "LabSimulator.RecordSyncTest.\(UUID())"))
        let owner = try await client.signIn(email: spec.owner.email, password: spec.owner.password)
        func rpc(_ name: String, _ body: Data) async throws -> Data {
            try await client.rpc(name, body: body, session: owner)
        }
        let firstDevice = try store(root, "device-a")
        #expect(try firstDevice.state().operations.map(\.id) == operationIDs)
        #expect(try fetch(Measurement.self, firstDevice).first?.rawText == "0.4000")
        let otherDevice = try store(root, "device-b")
        let staleDevice = try store(root, "device-stale")
        var dropped = false
        do {
            try await firstDevice.synchronize { name, body in
                let response = try await rpc(name, body)
                if name == "push_sync" && !dropped {
                    dropped = true
                    throw URLError(.networkConnectionLost)
                }
                return response
            }
            Issue.record("Expected a dropped acknowledgement")
        } catch let error as URLError {
            #expect(error.code == .networkConnectionLost)
        }
        #expect(try firstDevice.state().operations.map(\.id) == operationIDs)
        try await firstDevice.synchronize(using: rpc)
        #expect(try firstDevice.state().operations.isEmpty)
        try await otherDevice.synchronize(using: rpc)
        try await staleDevice.synchronize(using: rpc)
        #expect(try otherDevice.state().version == 2)
        let copiedSessions = try fetch(MeasurementSession.self, otherDevice)
        #expect(copiedSessions.count == 1)
        let session = try #require(copiedSessions.first)
        #expect(session.syncID == (try fetch(MeasurementSession.self, firstDevice).first?.syncID))
        #expect(session.releaseID == spec.releaseID)
        #expect(session.templateVersion == 2)
        #expect(session.contentVersion == 2)
        let (bundled, reagents) = try bundledContent()
        #expect(session.analysisSnapshot(templates: bundled, reagents: reagents)?.0.version == 2)
        let measurements = try fetch(Measurement.self, otherDevice)
        #expect(measurements.count == 1)
        #expect(measurements.first?.id == Self.measurementID)
        #expect(measurements.first?.unit == "g")
        #expect(measurements.first?.rawText == "0.4000")

        let scopeRoot = root.appending(path: "scoped")
        let account = RecordSyncAccount(client: client, directory: scopeRoot)
        defer { try? account.signOut() }
        try await account.signIn(email: spec.owner.email, password: spec.owner.password)
        await account.synchronize(force: true)
        let scopedOwner = try #require(account.store)
        #expect(account.owner == owner.user.id)
        try update(scopedOwner, raw: "0.4200", value: 0.42)
        try update(otherDevice, raw: "0.4100", value: 0.41)
        try await otherDevice.synchronize(using: rpc)
        await account.synchronize(force: true)
        let conflict = try #require(try scopedOwner.state().conflicts.first)
        #expect(try SyncRecord.object(#require(conflict.local))["raw_text"] as? String == "0.4200")
        #expect(try SyncRecord.object(#require(conflict.server))["raw_text"] as? String == "0.4100")
        #expect(try fetch(Measurement.self, scopedOwner).first?.rawText == "0.4200")

        let content = try KHPPackage.validate(Data(contentsOf: URL(filePath: spec.package)),
                                              templateData: Data(contentsOf: URL(filePath: spec.templates)),
                                              releaseID: spec.releaseID)
        let conditions = try content.package.simulationConditions()
        try SimulationRun.finish(scenario: .standardization, conditions: conditions, indicator: .phenolphthalein,
                                 errors: TitrationErrors(), dropML: 0.05, endpointML: 16.4, userReadingML: 16.4,
                                 content: content, at: Self.fixtureDate, in: scopedOwner.container.mainContext)
        let progress = try #require(try fetch(ExperimentProgress.self, scopedOwner).first)
        progress.memo = "기기 A 메모"
        progress.scheduledDate = ExperimentSchedule.calendar.startOfDay(for: Self.fixtureDate)
        try RecordSyncStore.save(in: scopedOwner.container.mainContext) { [try SyncRecord.progress(progress)] }
        #expect(try scopedOwner.state().operations.count == 2)

        try account.signOut()
        #expect(account.store == nil)
        #expect(try client.savedSession() == nil)
        try await account.signIn(email: spec.other.email, password: spec.other.password)
        await account.synchronize(force: true)
        let scopedOther = try #require(account.store)
        #expect(account.owner != owner.user.id)
        #expect(try fetch(MeasurementSession.self, scopedOther).isEmpty)
        #expect(try fetch(ExperimentProgress.self, scopedOther).isEmpty)
        #expect(try fetch(SimulationRun.self, scopedOther).isEmpty)
        #expect(try scopedOther.state().operations.isEmpty)
        #expect(try scopedOther.state().conflicts.isEmpty)

        let saved = try #require(try client.savedSession())
        try client.save(.init(access_token: "expired", refresh_token: saved.refresh_token, user: saved.user))
        let restored = RecordSyncAccount(client: client, directory: scopeRoot)
        #expect(restored.owner == account.owner)
        #expect(try #require(restored.store).state().conflicts.isEmpty)
        await restored.synchronize(force: true)
        #expect(restored.status == .synced)
        #expect(try client.savedSession()?.access_token != "expired")

        try client.save(.init(access_token: "expired", refresh_token: "revoked", user: saved.user))
        let paused = RecordSyncAccount(client: client, directory: scopeRoot)
        await paused.synchronize(force: true)
        #expect(paused.status == .signInRequired)
        try account.signOut()
        try await account.signIn(email: spec.owner.email, password: spec.owner.password)
        let reopened = try #require(account.store)
        #expect(try reopened.state().operations.count == 2)
        #expect(try reopened.state().conflicts.count == 1)
        try reopened.resolve(conflict.id, keepingLocal: false)
        #expect(try fetch(Measurement.self, reopened).first?.rawText == "0.4100")
        await account.synchronize(force: true)
        try await otherDevice.synchronize(using: rpc)
        let syncedProgress = try #require(try fetch(ExperimentProgress.self, otherDevice).first)
        #expect(syncedProgress.memo == "기기 A 메모")
        #expect(syncedProgress.scheduledDate == progress.scheduledDate)
        #expect(syncedProgress.rehearsalCompletedAt == Self.fixtureDate)
        let run = try #require(try fetch(SimulationRun.self, otherDevice).first)
        #expect(run.kindRaw == "simulated")
        #expect(run.contentVersion == 2)
        #expect(run.releaseID == spec.releaseID)
        #expect(run.engineVersion == 1)
        let pinned = try SyncRecord.object(run.conditionsData)
        #expect(pinned["khpMass"] as? Double == 0.4)
        #expect(pinned["packageSnapshot"] != nil)
        let rehearsal = Measurement(quantityKey: "khp.mass", trial: 1, value: 0.4, unit: "g", kind: .simulated)
        #expect(ReportBuilder.values(from: try fetch(Measurement.self, otherDevice) + [rehearsal]).map(\.id) == [Self.measurementID])

        try await staleDevice.synchronize(using: rpc)
        let staleProgress = try #require(try fetch(ExperimentProgress.self, staleDevice).first)
        syncedProgress.memo = "기기 B 메모"
        let memoKey = SyncKey(.progress, "khp-naoh")
        let draftRevision = try #require(try staleDevice.state().revisions[memoKey])
        try RecordSyncStore.save(in: otherDevice.container.mainContext) { [try SyncRecord.progress(syncedProgress)] }
        try await otherDevice.synchronize(using: rpc)
        try await staleDevice.synchronize(using: rpc)
        #expect(staleProgress.memo == "기기 B 메모")
        staleProgress.memo = "오프라인 메모"
        try RecordSyncStore.save(in: staleDevice.container.mainContext) {
            var change = try SyncRecord.progress(staleProgress)
            change.expectedRevision = draftRevision
            return [change]
        }
        try await staleDevice.synchronize(using: rpc)
        let memoConflict = try #require(try staleDevice.state().conflicts.first)
        #expect(try SyncRecord.object(#require(memoConflict.server))["memo"] as? String == "기기 B 메모")
        #expect(try SyncRecord.object(#require(memoConflict.local))["memo"] as? String == "오프라인 메모")
        try staleDevice.resolve(memoConflict.id, keepingLocal: true)
        try await staleDevice.synchronize(using: rpc)
        #expect(try staleDevice.state().conflicts.isEmpty)

        try update(staleDevice, raw: "0.4300", value: 0.43)
        try RecordSyncStore.delete(session, in: otherDevice.container.mainContext)
        try await otherDevice.synchronize(using: rpc)
        try await staleDevice.synchronize(using: rpc)
        #expect(try fetch(MeasurementSession.self, staleDevice).isEmpty)
        #expect(try fetch(Measurement.self, staleDevice).isEmpty)
        let deletionConflict = try #require(try staleDevice.state().conflicts.first)
        #expect(try SyncRecord.object(#require(deletionConflict.local))["raw_text"] as? String == "0.4300")
        #expect(try SyncRecord.object(#require(deletionConflict.server))["deleted_at"] is String)
        #expect(!deletionConflict.canRetry)
        try staleDevice.resolve(deletionConflict.id, keepingLocal: false)
        try await staleDevice.synchronize(using: rpc)
        #expect(try fetch(Measurement.self, staleDevice).isEmpty)
        #expect(try staleDevice.state().conflicts.isEmpty)
    }

    private func update(_ store: RecordSyncStore, raw: String, value: Double) throws {
        let measurement = try #require(try fetch(Measurement.self, store).first)
        measurement.rawText = raw
        measurement.value = value
        try RecordSyncStore.save(in: store.container.mainContext) { [try SyncRecord.measurement(measurement)] }
    }
    #endif
}
