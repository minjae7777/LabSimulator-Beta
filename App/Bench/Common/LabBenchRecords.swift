// LabBenchRecords.swift
// 공통 실험대의 화면 상태를 스키마 변경 없이 저장합니다. KHPBenchRecords와 같은 관례(세션 버전 -1)를 따르며
// 기본 제공 실험은 주차당 세션 하나(projectID nil), 사용자 프로젝트는 projectID로 구분합니다.

import Foundation
import SwiftData

@MainActor
struct LabBenchRecords {
    private static let stateKey = "labBench.state.v1"
    /// 같은 버전 값(-1)을 쓰는 4주차 실험대 세션과 구분하는 표지.
    private static let marker = Data("labBench".utf8)
    let container: ModelContainer

    func load(week: Int, projectID: String?) throws -> (data: Data, savedAt: Date)? {
        let context = ModelContext(container)
        guard let session = try session(week: week, projectID: projectID, in: context) else { return nil }
        let matching = (session.measurements ?? []).filter { $0.quantityKey == Self.stateKey }
        guard let record = matching.first else { return nil }
        guard matching.count == 1, let payload = record.textValue else { throw KHPBenchRecords.StoreError.invalidRecord }
        return (Data(payload.utf8), record.recordedAt)
    }

    /// 첫 저장에서 세션을 만듭니다. 저장에 실패하면 아무것도 남지 않습니다.
    /// `commit`을 주면 같은 context의 확정 저장을 그것이 대신합니다(같은 변경을 함께 넣고 한 번에 저장할 때).
    @discardableResult
    func save(_ data: Data, week: Int, projectID: String?, title: String,
              commit: ((ModelContext) throws -> Void)? = nil) throws -> Date {
        let context = ModelContext(container)
        let now = Date.now
        let session: MeasurementSession
        if let existing = try self.session(week: week, projectID: projectID, in: context) {
            session = existing
        } else {
            session = MeasurementSession(week: week, title: title)
            session.projectID = projectID
            session.templateVersion = KHPBenchRecords.sessionVersion
            session.templateData = Self.marker
            context.insert(session)
        }
        let matching = (session.measurements ?? []).filter { $0.quantityKey == Self.stateKey }
        guard matching.count <= 1 else { throw KHPBenchRecords.StoreError.invalidRecord }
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
        record.recordedAt = now
        do { try (commit ?? { try $0.save() })(context) } catch { context.rollback(); throw error }
        return now
    }

    private func session(week: Int, projectID: String?, in context: ModelContext) throws -> MeasurementSession? {
        let benchVersion = KHPBenchRecords.sessionVersion
        let request = FetchDescriptor<MeasurementSession>(predicate: #Predicate {
            $0.week == week && $0.templateVersion == benchVersion
        })
        let matches = try context.fetch(request).filter { $0.templateData == Self.marker && $0.projectID == projectID }
        guard matches.count <= 1 else { throw KHPBenchRecords.StoreError.invalidRecord }
        return matches.first
    }
}
