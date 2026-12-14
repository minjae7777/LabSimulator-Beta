// KHPBenchOutput.swift
// 측정 기록 표와 두 그래프가 함께 읽는 출력 데이터. 실측 회차만 통과시킵니다.

import ChemCore
import Foundation

/// 측정 기록 표의 칸. 표와 그래프의 선택이 이 값을 공유합니다.
struct KHPBenchCell: Hashable {
    enum Row: String, CaseIterable {
        case mass, initial, intermediate, refill, final, consumed, concentration

        var field: KHPBenchTrial.Field? { KHPBenchTrial.Field(rawValue: rawValue) }
        /// 표에서 바로 고칠 수 있는 실측 칸. 중간·재충전 눈금은 둘을 함께 저장해야 해 분할 입력에서 고칩니다.
        var editable: KHPBenchTrial.Field? { self == .intermediate || self == .refill ? nil : field }

        var title: String {
            switch self {
            case .mass: "KHP 질량"
            case .initial: "초기 눈금"
            case .intermediate: "중간 눈금"
            case .refill: "재충전 눈금"
            case .final: "종말 눈금"
            case .consumed: "소비 부피"
            case .concentration: "NaOH 농도"
            }
        }

        var unit: String {
            switch self {
            case .mass: "g"
            case .concentration: "M"
            default: "mL"
            }
        }

        /// 분할 적정 기록이 없으면 중간·재충전 행을 숨깁니다.
        static func visible(split: Bool) -> [Row] {
            split ? allCases : allCases.filter { $0 != .intermediate && $0 != .refill }
        }
    }

    var trial: Int
    var row: Row

    func moved(rows: Int, columns: Int, in visible: [Row]) -> KHPBenchCell {
        let index = visible.firstIndex(of: row) ?? 0
        return .init(trial: min(3, max(1, trial + columns)),
                     row: visible[min(visible.count - 1, max(0, index + rows))])
    }
}

struct KHPBenchOutput {
    struct Point: Identifiable {
        let trial: Int
        let value: Double
        var id: Int { trial }
    }

    struct CurvePoint: Identifiable {
        let volume: Double
        let pH: Double
        var id: Double { volume }
    }

    /// 제조 농도와, 실측 평균이 없을 때만 쓰는 모의 곡선용 대체 농도.
    static let nominalM = 0.1, fallbackTitrantM = 0.1009
    /// 실측 종말 위치 ◇의 세로 좌표. 표시용 기준이며 실측 pH가 아닙니다.
    static let markerPH = 8.6
    static let curveRange = 0.0...30.0

    /// 실측 회차 전체(제외·미완성 포함).
    let trials: [KHPBenchTrial]
    /// 제외하지 않은 실측 회차.
    let reported: [KHPBenchTrial]
    let statistics: KHPBenchStatistics

    init(trials: [KHPBenchTrial]) {
        // 모의 기록은 여기서 걸러 통계와 그래프 어디에도 들어가지 않습니다.
        self.trials = trials.filter { $0.source == .measured }
        reported = self.trials.filter { !$0.excluded }
        statistics = KHPBenchStatistics(trials: reported)
    }

    func trial(_ number: Int) -> KHPBenchTrial? { trials.first { $0.number == number } }

    // MARK: 표

    static func text(_ row: KHPBenchCell.Row, in trial: KHPBenchTrial) -> String? {
        switch row {
        case .consumed: trial.consumedML.map { KHPBenchStatistics.fixedText($0) }
        case .concentration: trial.concentration.map { KHPBenchStatistics.concentrationText($0) }
        default: row.field.flatMap { trial.readings[$0] }
        }
    }

    /// 고른 칸이 바뀌면 다시 계산되는 행.
    static func dependents(of row: KHPBenchCell.Row) -> Set<KHPBenchCell.Row> {
        switch row {
        case .mass: [.concentration]
        case .consumed, .concentration: []
        default: [.consumed, .concentration]
        }
    }

    /// 수식 입력줄: 실측 칸은 출처와 반영 경로, 계산 칸은 수치 대입식.
    func formula(for cell: KHPBenchCell) -> String {
        guard let trial = trial(cell.trial) else { return "" }
        let readings = trial.readings
        switch cell.row {
        case .consumed:
            guard let initial = readings[.initial], let final = readings[.final],
                  let consumed = trial.consumedML else { return "초기·종말 눈금이 있어야 계산합니다" }
            if let intermediate = readings[.intermediate], let refill = readings[.refill] {
                return "= (중간 \(intermediate) − 초기 \(initial)) + (종말 \(final) − 재충전 \(refill))"
                    + " = \(KHPBenchStatistics.fixedText(consumed)) mL · 분할 적정"
            }
            return "= 종말 \(final) − 초기 \(initial)"
        case .concentration:
            guard let mass = readings[.mass], let consumed = trial.consumedML, trial.concentration != nil else {
                return "KHP 질량과 소비 부피가 있어야 계산합니다"
            }
            return "= (\(mass) g ÷ 204.22) ÷ (\(KHPBenchStatistics.fixedText(consumed)) mL ÷ 1000)"
        default:
            let field = cell.row.field!
            let path = (cell.row == .mass ? "ƒ 농도" : "ƒ 소비 부피 → ƒ 농도") + " → 평균·s → 그래프 2개"
            guard readings[field] != nil else { return "비어 있음 → 값을 넣으면 \(path)" }
            return "실측 원본" + (trial.originals[field].map { " (원래 \($0))" } ?? "") + " → \(path)"
        }
    }

    /// 일부만 채워졌거나 제외된 회차의 안내. 아무 값도 없는 회차는 아직 시작 전으로 봅니다.
    func missingNotice(inProgress: Int?) -> (trial: KHPBenchTrial, text: String, cell: KHPBenchCell)? {
        guard let trial = trials.first(where: {
            !$0.missing.isEmpty && !$0.readings.isEmpty && !($0.number == inProgress && $0.missing == [.final])
        }), let first = trial.missing.first else { return nil }
        let names = trial.missing.map { KHPBenchCell.Row(rawValue: $0.rawValue)!.title }.joined(separator: "·")
        let tail = trial.excluded ? " — 평균에서 제외됨" : " — 농도를 계산할 수 없어 평균은 나머지 회차로만 냅니다"
        return (trial, "\(trial.number)회차 \(names)\(tail)",
                .init(trial: trial.number, row: .init(rawValue: first.rawValue)!))
    }

    static func message(for error: Error, editing field: KHPBenchTrial.Field, in trial: KHPBenchTrial) -> String {
        guard let error = error as? KHPBenchTrial.InputError else { return "저장하지 못했습니다. 이전 값은 그대로입니다" }
        func title(_ field: KHPBenchTrial.Field) -> String { KHPBenchCell.Row(rawValue: field.rawValue)!.title }
        switch error {
        case .invalidNumber: return "숫자만 입력할 수 있습니다"
        case .precision(let field):
            return "\(title(field))은 소수 \(field.decimalPlaces)자리까지 읽습니다 (\(field == .mass ? "저울 0.0001 g" : "뷰렛 0.01 mL"))"
        case .outsideBurette: return "뷰렛 눈금은 0.00–50.00 mL 사이입니다"
        case .incompleteRefill: return "중간 눈금과 재충전 눈금은 함께 적어야 합니다"
        case .readingsOutOfOrder:
            if field == .final, let initial = trial.readings[.refill] ?? trial.readings[.initial] {
                return "종말 눈금은 초기 눈금 \(initial)보다 커야 합니다"
            }
            if field == .initial, let final = trial.readings[.intermediate] ?? trial.readings[.final] {
                return "초기 눈금은 종말 눈금 \(final)보다 작아야 합니다"
            }
            return "눈금 순서가 맞지 않습니다. 초기 < 중간, 재충전 < 종말이어야 합니다"
        }
    }

    // MARK: 그래프

    /// 그림 1의 점: 계산할 수 있는 포함 실측 회차.
    var points: [Point] {
        statistics.reportTrials.compactMap { trial in trial.concentration.map { Point(trial: trial.number, value: $0) } }
    }

    /// 평균 ± s. 표본이 하나면 띠가 없습니다.
    var band: ClosedRange<Double>? {
        guard let mean = statistics.mean, let deviation = statistics.standardDeviation else { return nil }
        return (mean - deviation)...(mean + deviation)
    }

    /// 모의 곡선에 쓰는 NaOH 농도. 실측 평균이 없으면 대체값이며 그때는 모의 입력입니다.
    var titrant: (molarity: Double, simulatedInput: Bool) {
        statistics.mean.map { ($0, false) } ?? (Self.fallbackTitrantM, true)
    }

    /// 실측 종말 위치: 누적 소비 부피가 축 안에 있는 실측 회차(제외 회차도 위치는 보입니다).
    var endpoints: [Point] {
        trials.compactMap { trial in
            trial.consumedML.flatMap { Self.curveRange.contains($0) ? Point(trial: trial.number, value: $0) : nil }
        }
    }

    static func curve(massG: Double, titrantM: Double) -> [CurvePoint] {
        stride(from: curveRange.lowerBound, through: curveRange.upperBound, by: 0.25).compactMap { volume in
            (try? khpPH(massG: massG, titrantM: titrantM, volumeML: volume)).map { .init(volume: volume, pH: $0) }
        }
    }

    // MARK: 통계

    var statisticsLine: String {
        "평균 \(KHPBenchStatistics.concentrationText(statistics.mean)) M, "
            + "s = \(KHPBenchStatistics.deviationText(statistics.standardDeviation)) M, "
            + "RSD \(KHPBenchStatistics.fixedText(statistics.rsd)) % (n = \(statistics.reportTrials.count))"
    }
}
