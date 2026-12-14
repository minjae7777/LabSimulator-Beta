import Foundation
import SwiftData

@Model final class SyncJournal {
    var data: Data = Data()

    init() {}
}

struct SyncOperation: Codable {
    let id: UUID
    let key: SyncKey
    var base: Int64
    var body: Data?
    var attempted = false

    init(key: SyncKey, base: Int64, body: Data?) {
        id = UUID()
        self.key = key
        self.base = base
        self.body = body
    }

    func request() throws -> [String: Any] {
        ["operation_id": id.uuidString.lowercased(), "entity": key.entity.rawValue, "id": key.id,
         "base_revision": base, "record": try SyncRecord.object(body)]
    }
}

struct SyncConflict: Codable, Identifiable {
    let id: SyncKey
    var local: Data?
    var server: Data?
    let reason: String

    var canRetry: Bool {
        guard reason == "revision", let server, let row = try? SyncRecord.object(server) else { return false }
        return id.entity == .progress || row["deleted_at"] is NSNull
    }
}

struct SyncJournalState: Codable {
    var version: Int64?
    var importedLegacy: Bool?
    var revisions: [SyncKey: Int64] = [:]
    var operations: [SyncOperation] = []
    var conflicts: [SyncConflict] = []
}

@MainActor final class RecordSyncStore {
    let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private var running = false
    static let accountName = "SyncedRecords"
    static let schema = Schema([ExperimentProgress.self, MeasurementSession.self, Measurement.self,
                                SimulationRun.self, SyncJournal.self])

    static func accountContainer(at url: URL) throws -> ModelContainer {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let configuration = ModelConfiguration(accountName, schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: configuration)
        container.mainContext.autosaveEnabled = false
        return container
    }

    init(_ container: ModelContainer) {
        self.container = container
    }

    private static func isAccount(_ context: ModelContext) -> Bool {
        context.container.configurations.contains { $0.name == accountName }
    }

    private static func state(in context: ModelContext) throws -> (SyncJournal?, SyncJournalState) {
        let journal = try context.fetch(FetchDescriptor<SyncJournal>()).first
        let state = try journal.map { try JSONDecoder().decode(SyncJournalState.self, from: $0.data) }
        return (journal, state ?? SyncJournalState())
    }

    func state() throws -> SyncJournalState { try Self.state(in: context).1 }

    private static func commit(_ state: SyncJournalState, to journal: SyncJournal?, in context: ModelContext) throws {
        let row = journal ?? SyncJournal()
        row.data = try JSONEncoder().encode(state)
        if journal == nil { context.insert(row) }
        try context.save()
    }

    private static func enqueue(_ records: [SyncRecord], in next: inout SyncJournalState) throws {
        for record in records {
            guard (record.body?.count ?? 0) <= 512 * 1024 else { throw SyncRecordError.oversizedRecord }
            if let index = next.conflicts.firstIndex(where: { $0.id == record.key }) {
                next.conflicts[index].local = record.body
            } else if let index = next.operations.lastIndex(where: { $0.key == record.key && !$0.attempted }) {
                if record.body == nil, next.operations[index].base == 0,
                   !next.operations.contains(where: { $0.key == record.key && $0.attempted }) {
                    next.operations.remove(at: index)
                } else {
                    next.operations[index].body = record.body
                    if let expected = record.expectedRevision {
                        next.operations[index].base = min(next.operations[index].base, expected)
                    }
                }
            } else {
                let base = record.expectedRevision ?? next.revisions[record.key] ?? 0
                next.operations.append(SyncOperation(key: record.key, base: base, body: record.body))
            }
        }
    }

    static func save(in context: ModelContext, changes: () throws -> [SyncRecord]) throws {
        do {
            guard isAccount(context) else { try context.save(); return }
            let (journal, current) = try state(in: context)
            var next = current
            try enqueue(changes(), in: &next)
            try commit(next, to: journal, in: context)
        } catch {
            context.rollback()
            throw error
        }
    }

    static var importableSessions: FetchDescriptor<MeasurementSession> {
        let benchVersion = KHPBenchRecords.sessionVersion
        return FetchDescriptor(predicate: #Predicate {
            $0.projectID == nil && ($0.templateVersion == nil || $0.templateVersion != benchVersion)
        }, sortBy: [SortDescriptor(\.createdAt)])
    }

    static var importableRuns: FetchDescriptor<SimulationRun> {
        FetchDescriptor(predicate: #Predicate { $0.projectID == nil })
    }

    func importLegacy(from legacy: ModelContext, excluding: Set<PersistentIdentifier> = []) throws {
        let (journal, current) = try Self.state(in: context)
        guard current.importedLegacy != true, legacy !== context, !Self.isAccount(legacy) else { return }
        let sessions = try legacy.fetch(Self.importableSessions)
            .filter { !excluding.contains($0.persistentModelID) }
        let runs = try legacy.fetch(Self.importableRuns)
        let progress = try legacy.fetch(FetchDescriptor<ExperimentProgress>())
        var records: [SyncRecord] = []
        do {
            records = try sessions.map { try SyncRecord.session($0) }
            for session in sessions {
                records += try (session.measurements ?? []).map { try SyncRecord.measurement($0) }
            }
            records += try progress.map(SyncRecord.progress)
            records += try runs.map { try SyncRecord.run($0) }
            // Assign IDs to pre-D records before copying so retrying uses the same identity.
            try legacy.save()
        } catch {
            legacy.rollback()
            throw error
        }

        var next = current
        var known = Set(current.revisions.keys).union(current.operations.map(\.key)).union(current.conflicts.map(\.id))
        var newRecords: [SyncRecord] = []
        do {
            for record in records where known.insert(record.key).inserted {
                guard let body = record.body else { continue }
                var row = try SyncRecord.object(body)
                row["id"] = record.key.id
                row["deleted_at"] = NSNull()
                do {
                    try SyncRecord.apply(record.key, row: row, in: context)
                    newRecords.append(record)
                } catch SyncRecordError.missingSession {
                    // A known account tombstone takes precedence over its legacy children.
                    guard let id = row["session_id"] as? String,
                          current.revisions[SyncKey(.session, id)] != nil else { throw SyncRecordError.missingSession }
                }
            }
            try Self.enqueue(newRecords, in: &next)
            next.importedLegacy = true
            try Self.commit(next, to: journal, in: context)
        } catch {
            context.rollback()
            throw error
        }
    }

    static func delete(_ session: MeasurementSession, in context: ModelContext) throws {
        // Child edits already sent must be acknowledged before deleting their parent.
        do {
            if isAccount(context) {
                let (journal, current) = try state(in: context)
                var next = current
                let children = Set((session.measurements ?? []).map { SyncKey(.measurement, $0.id) })
                next.operations.removeAll { children.contains($0.key) && !$0.attempted }
                let record = try SyncRecord.session(session, deleting: true)
                if let index = next.operations.lastIndex(where: { $0.key == record.key && !$0.attempted }) {
                    next.operations.remove(at: index)
                }
                if let index = next.conflicts.firstIndex(where: { $0.id == record.key }) {
                    next.conflicts[index].local = nil
                } else if next.revisions[record.key] != nil || next.operations.contains(where: { $0.key == record.key }) {
                    next.operations.append(SyncOperation(key: record.key, base: next.revisions[record.key] ?? 0, body: nil))
                }
                SyncRecord.deleteSession(session, in: context)
                try commit(next, to: journal, in: context)
            } else {
                SyncRecord.deleteSession(session, in: context)
                try context.save()
            }
        } catch {
            context.rollback()
            throw error
        }
    }

    typealias RPC = (String, Data) async throws -> Data

    func synchronize(using rpc: RPC) async throws {
        guard !running else { return }
        running = true
        defer { running = false }
        do {
            // Limit a cycle so a long queue cannot starve pulls or keep a window busy indefinitely.
            for _ in 0..<50 {
                try Task.checkCancellation()
                let (journal, current) = try Self.state(in: context)
                guard var operation = current.operations.first else { break }
                if !operation.attempted {
                    var next = current
                    operation.attempted = true
                    next.operations[0] = operation
                    try Self.commit(next, to: journal, in: context)
                }
                let request = try SyncRecord.json(["p_operations": [operation.request()]])
                let reply = try SyncRecord.object(await rpc("push_sync", request))
                try Task.checkCancellation()
                try acknowledge(operation, reply: reply)
            }
            let version = try state().version
            let request = try SyncRecord.json(["p_server_version": version as Any? ?? NSNull()])
            let reply = try SyncRecord.object(await rpc("pull_sync", request))
            try Task.checkCancellation()
            try merge(reply, requested: version)
        } catch {
            context.rollback()
            throw error
        }
    }

    private func acknowledge(_ operation: SyncOperation, reply: [String: Any]) throws {
        let (journal, current) = try Self.state(in: context)
        guard current.operations.first?.id == operation.id,
              let results = reply["results"] as? [[String: Any]], results.count == 1, let result = results.first,
              let rawID = result["operation_id"] as? String, UUID(uuidString: rawID) == operation.id
        else { throw SyncRecordError.invalidRecord }
        var next = current
        next.operations.removeFirst()
        switch result["status"] as? String {
        case "applied":
            guard let revision = result["revision"] as? Int64, revision > operation.base else {
                throw SyncRecordError.invalidRecord
            }
            next.revisions[operation.key] = revision
            if let index = next.operations.firstIndex(where: { $0.key == operation.key }),
               next.operations[index].base == operation.base {
                next.operations[index].base = revision
            }
        case "conflict", "invalid":
            let successor = next.operations.last { $0.key == operation.key }
            next.operations.removeAll { $0.key == operation.key }
            let server = try SyncRecord.snapshot(result["server"])
            next.conflicts.append(SyncConflict(id: operation.key, local: successor == nil ? operation.body : successor?.body,
                                               server: server, reason: result["reason"] as? String ?? "record_validation"))
        default: throw SyncRecordError.invalidRecord
        }
        try Self.commit(next, to: journal, in: context)
    }

    private func merge(_ reply: [String: Any], requested: Int64?) throws {
        guard let version = reply["server_version"] as? Int64 else { throw SyncRecordError.invalidRecord }
        guard let snapshot = reply["snapshot"] as? [String: Any] else {
            guard version == requested else { throw SyncRecordError.invalidRecord }
            return
        }
        let (journal, current) = try Self.state(in: context)
        // A user may have resolved a conflict while this response was in flight.
        guard current.version == requested else { return }
        var next = current
        let pending = Set(current.operations.map(\.key))
        let shadowed = pending.union(current.conflicts.map(\.id))
        for entity in SyncEntity.allCases {
            guard let rows = snapshot[entity.rawValue] as? [[String: Any]] else { throw SyncRecordError.invalidRecord }
            for row in rows {
                let key = try SyncRecord.key(entity, row)
                guard let revision = row["row_revision"] as? Int64, revision > 0 else { throw SyncRecordError.invalidRecord }
                next.revisions[key] = revision
                if let index = next.conflicts.firstIndex(where: { $0.id == key }) {
                    next.conflicts[index].server = try SyncRecord.json(row)
                } else if !pending.contains(key) {
                    do {
                        try SyncRecord.apply(key, row: row, in: context)
                    } catch SyncRecordError.missingSession {
                        guard let parent = row["session_id"] as? String, shadowed.contains(SyncKey(.session, parent)) else {
                            throw SyncRecordError.missingSession
                        }
                    }
                }
            }
        }
        next.version = version
        try Self.commit(next, to: journal, in: context)
    }

    func resolve(_ key: SyncKey, keepingLocal: Bool) throws {
        let (journal, current) = try Self.state(in: context)
        guard let conflict = current.conflicts.first(where: { $0.id == key }) else { return }
        var next = current
        let server = try conflict.server.map(SyncRecord.object)
        do {
            if keepingLocal {
                guard conflict.canRetry, let base = server?["row_revision"] as? Int64 else {
                    throw SyncRecordError.invalidRecord
                }
                next.operations.append(SyncOperation(key: key, base: base, body: conflict.local))
            } else {
                try SyncRecord.apply(key, row: server, in: context)
                next.version = nil
            }
            next.conflicts.removeAll { $0.id == key }
            try Self.commit(next, to: journal, in: context)
        } catch {
            context.rollback()
            throw error
        }
    }
}
