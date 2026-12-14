import Foundation
import Testing
@testable import ChemCore

struct TitrationTests {
    @Test(arguments: [0.100, 0.106])
    func khpEquivalence(base: Double) throws {
        let curve = try TitrationCurve(acidMoles: 0.5 / 204.22, sampleML: 50, baseMolarity: base, pKa: 5.4083)
        #expect(abs(curve.equivalenceML - 0.5 / 204.22 / base * 1000) < 0.01)
        if base == 0.100 { #expect(abs(curve.equivalenceML - 24.48) < 0.01) }
        #expect(curve.values.count == 5001)
        #expect(zip(curve.values, curve.values.dropFirst()).allSatisfy(<))
    }

    @Test func aceticAcidCurve() throws {
        let curve = try TitrationCurve(acidMoles: 0.002, sampleML: 10, baseMolarity: 0.100, pKa: 4.76)
        #expect(abs(curve.halfEquivalencePH - 4.76) < 0.05)
        let kb = 1e-14 / pow(10.0, -4.76)
        let hydroxide = sqrt(kb * (0.002 / 0.030))
        let approximate = 14 + log10(hydroxide)
        #expect(abs(curve.equivalencePH - approximate) < 0.05)
        #expect(abs(curve.pH(at: curve.equivalenceML) - curve.equivalencePH) < 1e-10)
        #expect(zip(curve.values, curve.values.dropFirst()).allSatisfy(<))
        #expect(throws: ChemCoreError.self) {
            try TitrationCurve(acidMoles: 0, sampleML: 10, baseMolarity: 0.1, pKa: 4.76)
        }
    }

    @Test func indicatorBoundariesAndSmoothOKLabMidpoint() {
        let red = IndicatorColor(red: 1, green: 0, blue: 0)
        let blue = IndicatorColor(red: 0, green: 0, blue: 1)
        #expect(IndicatorColor.transition(pH: 3, range: 4...5, from: red, to: blue) == red)
        #expect(IndicatorColor.transition(pH: 6, range: 4...5, from: red, to: blue) == blue)
        let midpoint = IndicatorColor.transition(pH: 4.5, range: 4...5, from: red, to: blue)
        #expect(abs(midpoint.red - 0.55044) < 0.0001)
        #expect(abs(midpoint.green - 0.32562) < 0.0001)
        #expect(abs(midpoint.blue - 0.63650) < 0.0001)
    }

    @Test func overshootParallaxAndBubbleAreDeterministic() throws {
        var errors = TitrationErrors()
        errors.extraDrops = 4
        let over = try errors.volumes(at: 24.48, dropML: 0.05)
        #expect(abs(over.readML - 24.48 - 4 * 0.05) < 1e-12)
        let actual = try AnalysisFormula.monoproticConcentration.evaluate([0.5, 204.22, 24.48])
        let apparent = try AnalysisFormula.monoproticConcentration.evaluate([0.5, 204.22, over.readML])
        let difference = try AnalysisFormula.percentDifference.evaluate([apparent, actual])
        #expect(abs(difference - ((24.48 / 24.68) - 1) * 100) < 1e-10)

        errors.parallaxML = -0.1
        errors.bubbleML = 0.15
        errors.roundedBalance = true
        let all = try errors.volumes(at: 24.48, dropML: 0.05)
        #expect(all == (try errors.volumes(at: 24.48, dropML: 0.05)))
        #expect(abs(all.indicatedML - all.deliveredML - 0.15) < 1e-12)
        #expect(abs(all.readML - all.indicatedML + 0.1) < 1e-12)
        #expect(errors.recordedMass(0.47) == 0.5)
        let range = try errors.concentrationRange(recordedMass: 0.5, molarMass: 204.22, readML: all.readML)
        #expect(abs(range.lowerBound - 0.45 / 204.22 / all.readML * 1000) < 1e-12)
        #expect(abs(range.upperBound - 0.55 / 204.22 / all.readML * 1000) < 1e-12)
    }
}
