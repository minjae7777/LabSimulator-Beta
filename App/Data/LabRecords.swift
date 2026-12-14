// LabRecords.swift
// Phase 2: 사용자 기록(SwiftData). CloudKit 호환 규칙: 모든 속성은 기본값이 있고, 관계는 옵셔널,
// @Attribute(.unique)는 쓰지 않습니다(중복 방지는 코드에서). 규격은 Docs/phase2.md 7장.

import Foundation
import SwiftData

enum MeasurementKind: String, Codable, CaseIterable {
    case measured, calculated, simulated
}

@Model final class ExperimentProgress {
    var week: Int = 0
    var scheduledDate: Date?
    var rehearsalCompletedAt: Date?
    var memo: String = ""

    init(week: Int) { self.week = week }
}

@Model final class MeasurementSession {
    var projectID: String?
    var syncID: UUID?
    var week: Int = 0
    var createdAt: Date = Date.now
    var title: String = ""
    var templateWeek: Int?
    var templateVersion: Int?
    var templateData: Data?
    var releaseID: UUID?
    var contentVersion: Int?
    var reagentData: Data?
    @Relationship(inverse: \Measurement.session) var measurements: [Measurement]? = []

    init(week: Int, title: String) {
        syncID = UUID()
        self.week = week
        self.title = title
    }
}

@Model final class Measurement {
    var id: UUID = UUID()
    var quantityKey: String = ""
    var trial: Int = 1
    var value: Double = 0
    var unit: String = ""
    var kindRaw: String = MeasurementKind.measured.rawValue
    var recordedAt: Date = Date.now
    var note: String = ""
    var rawText: String = ""
    var valueType: String = "numeric"
    var textValue: String?
    var isEstimate: Bool = false
    var groupKey: String?
    var referenceSource: String?
    var derivedFrom: [UUID] = []
    var session: MeasurementSession?

    /// 알 수 없는 raw 값은 nil (fail-closed: 보고서 빌더가 제외합니다).
    var kind: MeasurementKind? { MeasurementKind(rawValue: kindRaw) }

    /// 계산 스냅샷 및 시뮬레이션용. 사용자 입력은 userEntered에서 생성합니다.
    init(quantityKey: String, trial: Int, value: Double, unit: String,
         kind: MeasurementKind, derivedFrom: [UUID] = []) {
        self.quantityKey = quantityKey
        self.trial = trial
        self.value = value
        self.unit = unit
        self.kindRaw = kind.rawValue
        self.derivedFrom = derivedFrom
    }

    enum InputError: Error { case notFinite, invalidTrial, emptyQuantityKey, emptyUnit }

    /// 사용자 직접 입력 경로. 항상 `.measured`이며 calculated 생성 경로는 두지 않습니다.
    @discardableResult
    static func userEntered(quantityKey: String, trial: Int, value: Double, unit: String,
                            note: String = "", in session: MeasurementSession) throws -> Measurement {
        guard value.isFinite else { throw InputError.notFinite }
        guard trial >= 1 else { throw InputError.invalidTrial }
        guard !quantityKey.isEmpty else { throw InputError.emptyQuantityKey }
        guard !unit.isEmpty else { throw InputError.emptyUnit }
        let m = Measurement(quantityKey: quantityKey, trial: trial, value: value, unit: unit, kind: .measured)
        m.note = note
        m.session = session
        return m
    }
}

/// 보고서 내보내기용 종류. simulated가 없으므로 타입 수준에서 받을 수 없습니다.
enum ReportKind: String { case measured, calculated }

struct ReportValue: Hashable {
    let id: UUID
    let quantityKey: String
    let trial: Int
    let value: Double
    let unit: String
    let kind: ReportKind
    let derivedFrom: [UUID]
}

enum ReportBuilder {
    /// nil(알 수 없는 raw 값)과 simulated는 제외합니다.
    static func values(from measurements: [Measurement]) -> [ReportValue] {
        measurements.compactMap { m in
            let kind: ReportKind
            switch m.kind {
            case .measured: kind = .measured
            case .calculated: kind = .calculated
            case .simulated, .none: return nil
            }
            return ReportValue(id: m.id, quantityKey: m.quantityKey, trial: m.trial, value: m.value,
                               unit: m.unit, kind: kind, derivedFrom: m.derivedFrom)
        }
    }
}
