import Testing
import ChemCore

struct AnalysisFormulaTests {
    @Test(arguments: AnalysisFormula.allCases)
    func formula(_ formula: AnalysisFormula) throws {
        let sample: ([Double], Double)
        switch formula {
        case .densityVolume: sample = ([20, 2], 10)
        case .massMoles: sample = ([20, 10], 2)
        case .volumeMoles: sample = ([2, 20], 0.04)
        case .volumeMillimoles: sample = ([4.5, 19], 85.5)
        case .limitingReactant: sample = ([2, 1], 2)
        case .limitingMoles: sample = ([2, 1], 1)
        case .theoreticalYield: sample = ([0.02, 100.09], 2.0018)
        case .yieldPercent: sample = ([2, 4], 50)
        case .monoproticConcentration: sample = ([0.5, 204.22, 24.5], 0.09993224594)
        case .equivalentConcentration: sample = ([4.5, 19, 30], 2.85)
        case .redoxStandardization: sample = ([0.17, 134, 25.3, 0.4], 0.02005781370)
        case .redoxSample: sample = ([0.02, 16, 10, 0.4], 0.08)
        case .massVolumePercent: sample = ([2.85, 60.05], 17.11425)
        case .undiluted: sample = ([0.08, 100], 8)
        case .normalityToMolarity: sample = ([0.1, 1, 5], 0.02)
        case .mixture: sample = ([0.5, 4, 1], 0.4)
        case .hendersonHasselbalch: sample = ([4.76, 0.4, 0.1], 4.157940009)
        case .relativeDeviation: sample = ([98, 100], 2)
        case .percentDifference: sample = ([98, 100], -2)
        case .withinLimit: sample = ([0.5, 0.5], 1)
        case .sum: sample = ([20, 5.6], 25.6)
        case .difference: sample = ([2, 3], -1)
        case .ratio: sample = ([2, 4], 0.5)
        case .product: sample = ([2.5, 4], 10)
        case .reciprocal: sample = ([4], 0.25)
        case .negate: sample = ([-54], 54)
        case .sensibleHeat: sample = ([50, 4.18, 20.9], 4368.1)
        case .reactionHeatJoules: sample = ([100, 4.18, 20, 6.5], -2847)
        case .enthalpyPerMole: sample = ([-2847, 0.05], -56.94)
        case .gasMoles: sample = ([760, 1000, 0], 0.04461503340629259) // 1 atm, 1 L, 273.15 K
        case .stpMolarVolume: sample = ([0.02, 0.04], 11.206984772300519)
        case .inverseKelvin: sample = ([26.85], 1.0 / 300)
        case .lnReciprocal: sample = ([4], -1.3862943611198906)
        }
        #expect(abs(try formula.evaluate(sample.0) - sample.1) < 1e-7)
        #expect(!formula.expression(sample.0.map { String($0) }).isEmpty)
        #expect(throws: ChemCoreError.self) { try formula.evaluate([]) }
    }

    @Test func invalidDomainsAndScientificText() throws {
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.monoproticConcentration.evaluate([1, 10, 0]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.hendersonHasselbalch.evaluate([4.76, 0.25, 0]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.undiluted.evaluate([0.1, 0]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.reciprocal.evaluate([0]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.sensibleHeat.evaluate([-1, 4.18, 1]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.enthalpyPerMole.evaluate([-100, 0]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.gasMoles.evaluate([760, 1000, -300]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.gasMoles.evaluate([-1, 1000, 20]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.stpMolarVolume.evaluate([0.02, 0]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.reciprocal.evaluate([1, 2]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.inverseKelvin.evaluate([-300]) }
        #expect(throws: ChemCoreError.self) { try AnalysisFormula.lnReciprocal.evaluate([0]) }
        #expect(try formatScientific(0.5 / 204.22, digits: 4) == "2.448 × 10⁻³")
        #expect(try formatScientific(-0.009999, digits: 3) == "−1.00 × 10⁻²")
    }
}
