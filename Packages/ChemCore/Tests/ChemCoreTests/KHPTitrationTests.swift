import Testing
@testable import ChemCore

@Suite struct KHPTitrationTests {
    let mass = 0.5021, titrant = 0.1009

    @Test func equivalencePointFollowsOneToOneStoichiometry() throws {
        let volume = try khpEquivalenceML(massG: mass, titrantM: titrant)
        #expect(abs(volume - 24.367) < 0.005)
    }

    @Test func startIsTheAmphiproticSaltPH() throws {
        // HP⁻만 있을 때 pH ≈ (pKa1 + pKa2)/2 = 4.18 근처.
        let pH = try khpPH(massG: mass, titrantM: titrant, volumeML: 0)
        #expect(abs(pH - 4.18) < 0.15)
    }

    @Test func halfwayIsNearPKa2AndCurveJumpsAtEquivalence() throws {
        let equivalence = try khpEquivalenceML(massG: mass, titrantM: titrant)
        let half = try khpPH(massG: mass, titrantM: titrant, volumeML: equivalence / 2)
        #expect(abs(half - 5.41) < 0.05)
        let before = try khpPH(massG: mass, titrantM: titrant, volumeML: equivalence - 0.5)
        let at = try khpPH(massG: mass, titrantM: titrant, volumeML: equivalence)
        let after = try khpPH(massG: mass, titrantM: titrant, volumeML: equivalence + 0.5)
        #expect(before < 7.5)
        #expect(at > 8.5 && at < 9.5)
        #expect(after > 10.5)
    }

    @Test func curveRisesMonotonicallyAcrossTheAxis() throws {
        let values = try stride(from: 0.0, through: 30, by: 0.25).map {
            try khpPH(massG: mass, titrantM: titrant, volumeML: $0)
        }
        #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 })
        #expect(values.last! < 13)
    }

    @Test func rejectsMissingAndOutOfRangeInputs() {
        #expect(throws: ChemCoreError.self) { try khpPH(massG: 0, titrantM: titrant, volumeML: 1) }
        #expect(throws: ChemCoreError.self) { try khpPH(massG: mass, titrantM: 0, volumeML: 1) }
        #expect(throws: ChemCoreError.self) { try khpPH(massG: mass, titrantM: titrant, volumeML: -0.01) }
        #expect(throws: ChemCoreError.self) { try khpPH(massG: .nan, titrantM: titrant, volumeML: 1) }
        #expect(throws: ChemCoreError.self) { try khpPH(massG: mass, titrantM: .infinity, volumeML: 1) }
        #expect(throws: ChemCoreError.self) { try khpEquivalenceML(massG: mass, titrantM: -0.1) }
    }
}
