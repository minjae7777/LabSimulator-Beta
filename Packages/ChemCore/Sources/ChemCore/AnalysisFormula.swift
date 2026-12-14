import Foundation

/// 계산 템플릿이 참조할 수 있는 함수와 인수 순서.
public enum AnalysisFormula: String, CaseIterable, Codable, Sendable {
    case densityVolume = "density.volume"
    case massMoles = "stoichiometry.massMoles"
    case volumeMoles = "stoichiometry.volumeMoles"
    case volumeMillimoles = "stoichiometry.volumeMillimoles"
    case limitingReactant = "stoichiometry.limitingReactant"
    case limitingMoles = "stoichiometry.limitingMoles"
    case theoreticalYield = "stoichiometry.theoreticalYield"
    case yieldPercent = "stoichiometry.percentYield"
    case monoproticConcentration = "titration.monoproticConcentration"
    case equivalentConcentration = "titration.equivalentConcentration"
    case redoxStandardization = "titration.redoxStandardization"
    case redoxSample = "titration.redoxSample"
    case massVolumePercent = "concentration.massVolumePercent"
    case undiluted = "concentration.undiluted"
    case normalityToMolarity = "concentration.normalityToMolarity"
    case mixture = "concentration.mixture"
    case hendersonHasselbalch = "buffer.hendersonHasselbalch"
    case relativeDeviation = "statistics.relativeDeviation"
    case percentDifference = "statistics.percentDifference"
    case withinLimit = "statistics.withinLimit"
    case sum = "arithmetic.sum"
    case difference = "arithmetic.difference"
    case ratio = "arithmetic.ratio"
    case product = "arithmetic.product"
    case reciprocal = "arithmetic.reciprocal"
    case negate = "arithmetic.negate"
    case sensibleHeat = "calorimetry.heat"
    case reactionHeatJoules = "calorimetry.reactionHeat"
    case enthalpyPerMole = "calorimetry.molarEnthalpy"
    case gasMoles = "gas.idealMoles"
    case stpMolarVolume = "gas.stpMolarVolume"
    case inverseKelvin = "kinetics.inverseKelvin"
    case lnReciprocal = "kinetics.lnReciprocal"

    public var inputCount: Int {
        switch self {
        case .reciprocal, .negate, .inverseKelvin, .lnReciprocal: 1
        case .monoproticConcentration, .equivalentConcentration, .normalityToMolarity,
             .mixture, .hendersonHasselbalch, .sensibleHeat, .gasMoles: 3
        case .redoxStandardization, .redoxSample, .reactionHeatJoules: 4
        default: 2
        }
    }

    public func evaluate(_ input: [Double]) throws -> Double {
        guard input.count == inputCount, input.allSatisfy(\.isFinite) else {
            throw ChemCoreError.invalidInput(rawValue)
        }
        let a = input[0], b = input.count > 1 ? input[1] : 0
        let result: Double
        switch self {
        case .densityVolume:
            result = try volumeML(massGrams: a, densityGramsPerML: b)
        case .massMoles:
            result = try molesFromMass(grams: a, molarMass: b)
        case .volumeMoles, .volumeMillimoles:
            try Self.require(a >= 0 && b >= 0)
            result = self == .volumeMoles ? a * b / 1000 : a * b
        case .limitingReactant:
            try Self.require(a >= 0 && b >= 0)
            result = a == b ? 0 : a < b ? 1 : 2
        case .limitingMoles:
            result = try limitingExtent([(a, 1), (b, 1)])
        case .theoreticalYield:
            result = try theoreticalYieldGrams(limitingMoles: a, productMolarMass: b)
        case .yieldPercent:
            result = try percentYield(actualGrams: a, theoreticalGrams: b)
        case .monoproticConcentration:
            let moles = try molesFromMass(grams: a, molarMass: b)
            result = try Self.concentration(moles: moles, volumeML: input[2])
        case .equivalentConcentration:
            let moles = try Self.volumeMoles.evaluate([a, b])
            result = try Self.concentration(moles: moles, volumeML: input[2])
        case .redoxStandardization:
            try Self.require(input[3] > 0)
            let moles = try molesFromMass(grams: a, molarMass: b) * input[3]
            result = try Self.concentration(moles: moles, volumeML: input[2])
        case .redoxSample:
            try Self.require(input[3] > 0)
            let moles = try Self.volumeMoles.evaluate([a, b]) / input[3]
            result = try Self.concentration(moles: moles, volumeML: input[2])
        case .massVolumePercent:
            try Self.require(a >= 0 && b > 0)
            result = a * b / 10
        case .undiluted:
            try Self.require(a >= 0 && b >= 1)
            result = a * b
        case .normalityToMolarity:
            try Self.require(a >= 0 && b > 0 && input[2] > 0)
            result = a * b / input[2]
        case .mixture:
            try Self.require(a >= 0 && b >= 0 && input[2] >= 0 && b + input[2] > 0)
            result = a * (b / (b + input[2]))
        case .hendersonHasselbalch:
            try Self.require(b > 0 && input[2] > 0)
            result = a + log10(input[2]) - log10(b)
        case .relativeDeviation, .percentDifference:
            try Self.require(b > 0)
            let difference = 100 * (a - b) / b
            result = self == .relativeDeviation ? abs(difference) : difference
        case .withinLimit:
            try Self.require(b >= 0)
            result = abs(a) <= b ? 1 : 0
        case .sum:
            result = a + b
        case .difference:
            result = a - b
        case .ratio:
            try Self.require(b != 0)
            result = a / b
        case .product:
            result = a * b
        case .reciprocal:
            try Self.require(a != 0)
            result = 1 / a
        case .negate:
            result = -a
        case .sensibleHeat:
            result = try heat(mass: a, specificHeat: b, deltaT: input[2])
        case .reactionHeatJoules:
            result = try reactionHeat(solutionMass: a, specificHeat: b, calorimeterConstant: input[2], deltaT: input[3])
        case .enthalpyPerMole:
            result = try molarEnthalpy(heatJoules: a, moles: b)
        case .gasMoles:
            // 입력: 압력 mmHg, 부피 mL, 온도 ℃. 760 mmHg = 1 atm.
            result = try idealGasMoles(pressureAtm: a / Self.mmHgPerAtm, volumeL: b / 1000,
                                                kelvin: celsiusToKelvin(input[2]))
        case .stpMolarVolume:
            // 입력: 실험 기체 몰수, 이론 몰수. 0 ℃·1 atm에서 실험 기체 몰수가 차지하는 부피 ÷ 이론 몰수.
            let volume = try idealGasVolumeL(pressureAtm: 1, moles: a, kelvin: celsiusToKelvin(0))
            result = try molarVolume(volumeL: volume, moles: b)
        case .inverseKelvin:
            // 입력: 온도 ℃. 결과 1/T (K⁻¹).
            result = try 1 / celsiusToKelvin(a)
        case .lnReciprocal:
            // 입력: 반응시간 t. k = 1/t(상대 속도)이므로 ln k = ln(1/t).
            try Self.require(a > 0)
            result = log(1 / a)
        }
        try Self.require(result.isFinite)
        return result
    }

    public func expression(_ values: [String]) -> String {
        guard values.count == inputCount else { return "" }
        let a = values[0], b = values.count > 1 ? values[1] : ""
        switch self {
        case .densityVolume, .massMoles, .ratio: return "\(a) ÷ \(b)"
        case .volumeMoles: return "\(a) × (\(b) × 10⁻³ L/mL)"
        case .volumeMillimoles: return "\(a) × \(b)"
        case .limitingReactant, .limitingMoles: return "min(\(a), \(b))"
        case .theoreticalYield, .undiluted: return "\(a) × \(b)"
        case .yieldPercent: return "\(a) ÷ \(b) × 100"
        case .monoproticConcentration: return "(\(a) ÷ \(b)) ÷ (\(values[2]) × 10⁻³ L/mL)"
        case .equivalentConcentration: return "\(a) × \(b) ÷ \(values[2])"
        case .redoxStandardization: return "(\(a) ÷ \(b)) × \(values[3]) ÷ (\(values[2]) × 10⁻³ L/mL)"
        case .redoxSample: return "\(a) × \(b) ÷ \(values[3]) ÷ \(values[2])"
        case .massVolumePercent: return "\(a) × \(b) ÷ 10"
        case .normalityToMolarity: return "\(a) × \(b) ÷ \(values[2])"
        case .mixture: return "\(a) × \(b) ÷ (\(b) + \(values[2]))"
        case .hendersonHasselbalch: return "\(a) + log₁₀(\(values[2]) ÷ \(b))"
        case .relativeDeviation: return "|\(a) − \(b)| ÷ \(b) × 100"
        case .percentDifference: return "(\(a) − \(b)) ÷ \(b) × 100"
        case .withinLimit: return "|\(a)| ≤ \(b)"
        case .sum: return "\(a) + \(b)"
        case .difference: return "\(a) − \(b)"
        case .product: return "\(a) × \(b)"
        case .reciprocal: return "1 ÷ \(a)"
        case .negate: return "−(\(a))"
        case .sensibleHeat: return "\(a) × \(b) × \(values[2])"
        case .reactionHeatJoules: return "−(\(a) × \(b) × \(values[3]) + \(values[2]) × \(values[3]))"
        case .enthalpyPerMole: return "\(a) ÷ \(b) ÷ (10³ J/kJ)"
        case .gasMoles:
            return "(\(a) ÷ 760 mmHg/atm) × (\(b) × 10⁻³ L/mL) ÷ (0.08206 L·atm/(mol·K) × (\(values[2]) + 273.15) K)"
        case .inverseKelvin: return "1 ÷ (\(a) + 273.15) K"
        case .lnReciprocal: return "ln(1 ÷ \(a))"
        case .stpMolarVolume: return "(\(a) × 0.08206 L·atm/(mol·K) × 273.15 K ÷ 1 atm) ÷ \(b)"
        }
    }

    private static let mmHgPerAtm = 760.0

    private static func require(_ condition: Bool) throws {
        guard condition else { throw ChemCoreError.invalidInput("계산 인수 범위") }
    }

    private static func concentration(moles: Double, volumeML: Double) throws -> Double {
        try require(volumeML > 0)
        return moles / (volumeML / 1000)
    }
}

public func formatScientific(_ value: Double, digits: Int) throws -> String {
    guard value.isFinite, digits > 0 else { throw ChemCoreError.invalidInput("과학 표기") }
    if value == 0 { return try formatSignificant(0, digits: digits) }
    let parts = String(format: "%.16e", value).lowercased().split(separator: "e")
    guard parts.count == 2, let mantissa = Double(parts[0]), var exponent = Int(parts[1]) else {
        throw ChemCoreError.invalidInput("과학 표기")
    }
    var text = try formatSignificant(mantissa, digits: digits)
    if text.hasPrefix("10") || text.hasPrefix("−10") {
        text = try formatSignificant(value < 0 ? -1 : 1, digits: digits)
        exponent += 1
    }
    let superscripts = Array("⁰¹²³⁴⁵⁶⁷⁸⁹")
    let power = String(abs(exponent)).compactMap(\.wholeNumberValue).map { superscripts[$0] }
    return "\(text) × 10\(exponent < 0 ? "⁻" : "")\(String(power))"
}
