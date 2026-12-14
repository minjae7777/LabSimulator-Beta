import ChemCore
import Foundation

nonisolated enum SimulationScenario: Int, Codable, Sendable {
    case standardization = 4
    case indicatorComparison = 5

    var title: String {
        switch self {
        case .standardization: "KHP–NaOH 표준화"
        case .indicatorComparison: "아세트산–NaOH 지시약 비교"
        }
    }

    var acidID: String { self == .standardization ? "khp" : "acetic-acid" }
    var defaultConditions: SimulationConditions {
        switch self {
        case .standardization: .init(sampleML: 50, acidMolarity: 0, baseMolarity: 0.100)
        case .indicatorComparison: .init(sampleML: 10, acidMolarity: 0.20, baseMolarity: 0.100)
        }
    }

    var sampleSource: SourcedValue {
        Self.sourced(defaultConditions.sampleML, "mL",
                self == .standardization ? .classInstruction : .appDefault,
                self == .standardization ? Self.khpPreparationDetail : "당량점이 20 mL인 연습 조건으로 앱에서 정한 분취량")
    }

    var baseSource: SourcedValue {
        Self.sourced(defaultConditions.baseMolarity, "M", .reportStated,
                self == .standardization ? "예시 조건 — NaOH 제조 농도"
                    : "예시 조건 — 후속 실험용 NaOH 농도")
    }

    var acidSource: SourcedValue {
        Self.sourced(defaultConditions.acidMolarity, "M", .reportStated,
                "예시 조건 — 후속 실험용 희석 아세트산 농도")
    }

    static let khpPreparationDetail = "예시 조건 — KHP 0.5 g과 증류수 50 mL"
    static let khpMassSource = sourced(SimulationConditions.khpMass, "g", .classInstruction, khpPreparationDetail)
    static let buretteSource = sourced(Double(BuretteCapacity.standard.rawValue), "mL", .reportStated,
                                       "예시 조건 — 25 mL 뷰렛 사용")

    private static func sourced(_ value: Double, _ unit: String, _ source: SourceKind, _ detail: String) -> SourcedValue {
        SourcedValue(value: value, unit: unit, source: source, sourceDetail: detail,
                     needsConfirmation: false, alternatives: [])
    }

    var steps: [String] {
        switch self {
        case .standardization:
            ["약 0.1 M NaOH 준비", "KHP를 칭량하고 증류수에 녹이기", "페놀프탈레인 2~3방울 넣기", "적정 후 색이 유지되는 종말점 판정"]
        case .indicatorComparison:
            ["시료를 동일한 양으로 분취", "각 시료에 서로 다른 지시약 2~3방울 넣기", "표준 NaOH로 적정하고 변색 판정", "소비 부피를 기록하고 결과 비교"]
        }
    }

    var procedureSource: String {
        "일반적인 적정 절차 요약"
    }

    func safety(at stage: Int) -> String? {
        guard self == .standardization else { return nil }
        switch stage {
        case 0, 3: return "보안경을 착용하고 NaOH가 피부나 눈에 닿지 않도록 주의하세요."
        default: return nil
        }
    }

    func curve(_ conditions: SimulationConditions, reagent: Reagent) throws -> TitrationCurve {
        guard let pKa = reagent.pKa?.value else { throw ChemCoreError.invalidInput("pKa") }
        let moles: Double
        if self == .standardization {
            guard let mass = reagent.molarMass?.value else { throw ChemCoreError.invalidInput("KHP 몰질량") }
            moles = try AnalysisFormula.massMoles.evaluate([conditions.actualKHPMass, mass])
        } else {
            moles = conditions.acidMolarity * conditions.sampleML / 1000
        }
        return try TitrationCurve(acidMoles: moles, sampleML: conditions.sampleML,
                                  baseMolarity: conditions.baseMolarity, pKa: pKa,
                                  maximumML: 2 * conditions.buretteCapacity.milliliters)
    }
}

nonisolated enum BuretteCapacity: Int, Codable, CaseIterable, Sendable {
    case standard = 25
    case large = 50

    var milliliters: Double { Double(rawValue) }
}

nonisolated struct SimulationConditions: Codable, Equatable, Sendable {
    static let khpMass = 0.5
    var actualKHPMass: Double { sampleMass ?? Self.khpMass }
    var sampleML: Double
    var acidMolarity: Double
    var baseMolarity: Double
    var buretteCapacity: BuretteCapacity = .standard
    var sampleMass: Double? = nil
}

nonisolated enum SimulationIndicator: String, Codable, CaseIterable, Identifiable, Sendable {
    case phenolphthalein
    case methylOrange = "methyl-orange"

    var id: String { rawValue }
    var title: String { self == .phenolphthalein ? "페놀프탈레인" : "메틸오렌지" }
}

nonisolated struct SimulationIndicatorScale: Sendable {
    let range: ClosedRange<Double>
    let low: IndicatorColor
    let high: IndicatorColor
    let lowName: String
    let highName: String
    let needsConfirmation: Bool

    init?(_ entry: Indicator?) {
        guard let entry, let minimum = entry.rangeLow, let maximum = entry.rangeHigh, minimum < maximum,
              let lowName = entry.colorLow, let highName = entry.colorHigh,
              let low = Self.swatch(lowName), let high = Self.swatch(highName) else { return nil }
        self.range = minimum...maximum
        self.low = low
        self.high = high
        self.lowName = lowName
        self.highName = highName
        needsConfirmation = entry.needsConfirmation
    }

    func color(at pH: Double) -> IndicatorColor { .transition(pH: pH, range: range, from: low, to: high) }

    func label(at pH: Double) -> String {
        if pH <= range.lowerBound { return lowName }
        if pH >= range.upperBound { return highName }
        return "\(lowName) → \(highName)"
    }

    // Report color names map to display swatches, independent of the app accent.
    private static func swatch(_ name: String) -> IndicatorColor? {
        switch name {
        case "무색": return .init(red: 1, green: 1, blue: 1, opacity: 0)
        case "자홍색": return .init(red: 0.79, green: 0.05, blue: 0.43)
        case "적색": return .init(red: 0.77, green: 0.07, blue: 0.12)
        case "황색": return .init(red: 0.98, green: 0.76, blue: 0.12)
        default: return nil
        }
    }
}

nonisolated struct SimulationComparison {
    let endpointML: Double
    let volumes: TitrationErrors.Volumes
    let idealMolarity: Double
    let apparentMolarity: Double
    let molarityChange: Double
    let balanceRange: ClosedRange<Double>?
    let recordedMass: Double?

    init(scenario: SimulationScenario, conditions: SimulationConditions, molarMass: Double,
         errors: TitrationErrors, endpointML: Double, dropML: Double) throws {
        self.endpointML = endpointML
        volumes = try errors.volumes(at: endpointML, dropML: dropML)
        switch scenario {
        case .standardization:
            let mass = errors.recordedMass(conditions.actualKHPMass)
            idealMolarity = try AnalysisFormula.monoproticConcentration.evaluate(
                [conditions.actualKHPMass, molarMass, endpointML])
            apparentMolarity = try AnalysisFormula.monoproticConcentration.evaluate([mass, molarMass, volumes.readML])
            balanceRange = errors.roundedBalance
                ? try errors.concentrationRange(recordedMass: mass, molarMass: molarMass, readML: volumes.readML) : nil
            recordedMass = mass
        case .indicatorComparison:
            idealMolarity = try AnalysisFormula.equivalentConcentration.evaluate(
                [conditions.baseMolarity, endpointML, conditions.sampleML])
            apparentMolarity = try AnalysisFormula.equivalentConcentration.evaluate(
                [conditions.baseMolarity, volumes.readML, conditions.sampleML])
            balanceRange = nil
            recordedMass = nil
        }
        molarityChange = try AnalysisFormula.percentDifference.evaluate([apparentMolarity, idealMolarity])
    }
}
