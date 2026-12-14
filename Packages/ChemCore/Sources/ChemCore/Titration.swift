import Foundation

public struct TitrationCurve: Sendable {
    public static let intervalML = 0.01
    public let values: [Double]
    public let equivalenceML: Double
    public let equivalencePH: Double
    public let halfEquivalencePH: Double
    public var maximumML: Double { Double(values.count - 1) * Self.intervalML }

    public init(acidMoles: Double, sampleML: Double, baseMolarity: Double, pKa: Double,
                maximumML: Double = 50) throws {
        guard acidMoles.isFinite, acidMoles > 0, sampleML.isFinite, sampleML > 0,
              baseMolarity.isFinite, baseMolarity > 0, pKa.isFinite,
              maximumML.isFinite, maximumML >= Self.intervalML, maximumML <= 100 else {
            throw ChemCoreError.invalidInput("적정 조건")
        }
        // HP⁻ → P²⁻ can be represented by HA → A⁻ after subtracting the initial spectator charges.
        func pH(at volume: Double) throws -> Double {
            let totalLiters = (sampleML + volume) / 1000
            return try solvePH(totalWeakAcid: acidMoles / totalLiters, pKa: pKa,
                               netStrongCation: baseMolarity * (volume / 1000) / totalLiters)
        }
        equivalenceML = acidMoles / baseMolarity * 1000
        guard equivalenceML.isFinite else { throw ChemCoreError.invalidInput("당량점 부피") }
        equivalencePH = try pH(at: equivalenceML)
        halfEquivalencePH = try pH(at: equivalenceML / 2)
        let steps = Int((maximumML / Self.intervalML).rounded(.down))
        values = try (0...steps).map { try pH(at: Double($0) * Self.intervalML) }
    }

    public func pH(at volumeML: Double) -> Double {
        let position = min(max(volumeML.isNaN ? 0 : volumeML, 0), maximumML) / Self.intervalML
        let lower = min(Int(position), values.count - 1)
        let upper = min(lower + 1, values.count - 1)
        return values[lower] + (values[upper] - values[lower]) * (position - Double(lower))
    }
}

public struct TitrationErrors: Codable, Equatable, Sendable {
    public var extraDrops = 0
    public var parallaxML = 0.0
    public var bubbleML = 0.0
    public var roundedBalance = false

    public init() {}

    public struct Volumes: Equatable, Sendable {
        public let deliveredML: Double
        public let indicatedML: Double
        public let readML: Double
    }

    public func volumes(at endpointML: Double, dropML: Double) throws -> Volumes {
        guard endpointML.isFinite, endpointML > 0, dropML.isFinite, dropML > 0,
              extraDrops >= 0, parallaxML.isFinite, bubbleML.isFinite, bubbleML >= 0 else {
            throw ChemCoreError.invalidInput("적정 오차 조건")
        }
        let delivered = endpointML + Double(extraDrops) * dropML
        let indicated = delivered + bubbleML
        let read = indicated + parallaxML
        guard delivered.isFinite, indicated.isFinite, read.isFinite, read > 0 else {
            throw ChemCoreError.invalidInput("판독 부피")
        }
        return Volumes(deliveredML: delivered, indicatedML: indicated, readML: read)
    }

    public func recordedMass(_ mass: Double) -> Double {
        roundedBalance ? (mass * 10).rounded() / 10 : mass
    }

    public func concentrationRange(recordedMass: Double, molarMass: Double, readML: Double) throws -> ClosedRange<Double> {
        let low = try AnalysisFormula.monoproticConcentration.evaluate([max(0, recordedMass - 0.05), molarMass, readML])
        let high = try AnalysisFormula.monoproticConcentration.evaluate([recordedMass + 0.05, molarMass, readML])
        return low...high
    }
}
