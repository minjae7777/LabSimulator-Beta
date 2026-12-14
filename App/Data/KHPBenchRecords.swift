import Foundation
import SwiftData

@MainActor
struct KHPBenchRecords {
    // Phase 5 uses positive template versions. Bench sessions use their own record format.
    nonisolated static let sessionVersion = -1
    private static let trialKey = "khpBench.trial.v1"
    private static let stateKey = "khpBench.state.v1"
    let container: ModelContainer

    enum StoreError: Error {
        case invalidSession, invalidTrial, invalidRecord
    }

    func createSession(title: String, id: UUID = UUID(), projectID: String? = nil) throws -> UUID {
        let context = ModelContext(container)
        let session = MeasurementSession(week: 4, title: title)
        session.projectID = projectID
        session.templateVersion = Self.sessionVersion
        session.templateData = Data(id.uuidString.utf8)
        context.insert(session)
        try context.save()
        return id
    }

    func projectSession(_ id: UUID, title: String) throws -> UUID {
        let context = ModelContext(container)
        do {
            let existing = try session(id, in: context)
            guard existing.projectID == id.uuidString else { throw StoreError.invalidRecord }
            return id
        } catch StoreError.invalidSession {
            return try createSession(title: title, id: id, projectID: id.uuidString)
        }
    }

    func trials(in id: UUID, source: KHPBenchTrial.Source) throws -> [KHPBenchTrial] {
        let context = ModelContext(container)
        let session = try session(id, in: context)
        return try (1...3).map { number in
            try trial(number, source: source, in: session).value
        }
    }

    @discardableResult
    func update(_ number: Int, source: KHPBenchTrial.Source, in id: UUID,
                _ edit: (inout KHPBenchTrial) throws -> Void) throws -> KHPBenchTrial {
        try save(number, source: source, in: id, edit).value
    }

    /// 회차 판독값과, 같은 조작에서 함께 바뀌는 화면 상태(state)를 한 번의 저장으로 기록합니다.
    /// 저장에 실패하면 둘 다 바뀌지 않습니다. savedAt은 저장에 성공한 시각이고, 바뀐 것이 없으면 nil입니다.
    /// `commit`을 주면 같은 context에 다른 변경(예: SimulationRun)을 넣고 확정 저장까지 그것이 대신해, 모두 한 번의 저장이 됩니다.
    func save(_ number: Int, source: KHPBenchTrial.Source, in id: UUID, state: Data? = nil,
              commit: ((ModelContext) throws -> Void)? = nil,
              _ edit: (inout KHPBenchTrial) throws -> Void) throws -> (value: KHPBenchTrial, savedAt: Date?) {
        guard (1...3).contains(number) else { throw StoreError.invalidTrial }
        let context = ModelContext(container)
        let session = try session(id, in: context)
        let stored = try trial(number, source: source, in: session)
        var value = stored.value
        try edit(&value)
        guard value.number == number, value.source == source else { throw StoreError.invalidTrial }
        try value.validate()
        guard stored.value != value || state != nil else { return (value, nil) }

        let now = Date.now
        if stored.value != value {
            let data = try JSONEncoder().encode(value)
            let record: Measurement
            if let existing = stored.record {
                record = existing
            } else {
                record = Measurement(quantityKey: Self.trialKey, trial: number, value: 0,
                                     unit: "—", kind: source.kind)
                record.valueType = "observation"
                record.session = session
                context.insert(record)
            }
            record.textValue = String(decoding: data, as: UTF8.self)
            record.recordedAt = now
        }
        if let state { try put(state, in: session, context: context, at: now) }
        try (commit ?? { try $0.save() })(context)
        return (value, now)
    }

    /// 진행 중인 모의 상태(회차별 화면 눈금·이력, 배치). 회차 기록과 다른 키로 한 건만 둡니다.
    func benchState(in id: UUID) throws -> (data: Data, savedAt: Date)? {
        let session = try session(id, in: ModelContext(container))
        let matching = (session.measurements ?? []).filter { $0.quantityKey == Self.stateKey }
        guard let record = matching.first else { return nil }
        guard matching.count == 1, let payload = record.textValue else { throw StoreError.invalidRecord }
        return (Data(payload.utf8), record.recordedAt)
    }

    @discardableResult
    func saveBenchState(_ data: Data, in id: UUID) throws -> Date {
        let context = ModelContext(container)
        let now = Date.now
        try put(data, in: try session(id, in: context), context: context, at: now)
        try context.save()
        return now
    }

    private func put(_ data: Data, in session: MeasurementSession, context: ModelContext, at time: Date) throws {
        let matching = (session.measurements ?? []).filter { $0.quantityKey == Self.stateKey }
        guard matching.count <= 1 else { throw StoreError.invalidRecord }
        let record: Measurement
        if let existing = matching.first {
            record = existing
        } else {
            record = Measurement(quantityKey: Self.stateKey, trial: 1, value: 0, unit: "—", kind: .simulated)
            record.valueType = "observation"
            record.session = session
            context.insert(record)
        }
        record.textValue = String(decoding: data, as: UTF8.self)
        record.recordedAt = time
    }

    private func session(_ id: UUID, in context: ModelContext) throws -> MeasurementSession {
        let benchVersion = Self.sessionVersion
        let request = FetchDescriptor<MeasurementSession>(predicate: #Predicate {
            $0.week == 4 && $0.templateVersion == benchVersion
        })
        let idData = Data(id.uuidString.utf8)
        let matches = try context.fetch(request).filter { $0.templateData == idData }
        guard matches.count <= 1 else { throw StoreError.invalidRecord }
        guard let session = matches.first else { throw StoreError.invalidSession }
        return session
    }

    private func trial(_ number: Int, source: KHPBenchTrial.Source, in session: MeasurementSession) throws
        -> (record: Measurement?, value: KHPBenchTrial) {
        let matching = (session.measurements ?? []).filter {
            $0.quantityKey == Self.trialKey && $0.trial == number && $0.kind == source.kind
        }
        guard let record = matching.first else { return (nil, .init(number: number, source: source)) }
        guard matching.count == 1, let payload = record.textValue else { throw StoreError.invalidRecord }
        let value = try JSONDecoder().decode(KHPBenchTrial.self, from: Data(payload.utf8))
        guard value.number == number, value.source == source else { throw StoreError.invalidRecord }
        try value.validate()
        return (record, value)
    }
}
