import Testing
@testable import ChemCore

@Suite("실험 픽스처")
struct LabFixturesTests {
    private func summary(_ masses: [Double]) throws -> (mean: Double, sd: Double, rsd: Double) {
        let vols = try masses.map { try volumeML(massGrams: $0, densityGramsPerML: 0.99705) }
        return (try arithmeticMean(vols), try sampleStandardDeviation(vols),
                try relativeStandardDeviationPercent(vols))
    }

    private func check(_ s: (mean: Double, sd: Double, rsd: Double),
                       raw: (Double, Double, Double), shown: (String, String, String)) throws {
        #expect(abs(s.mean - raw.0) < 5e-4)
        #expect(abs(s.sd - raw.1) < 5e-4)
        #expect(abs(s.rsd - raw.2) < 5e-3)
        #expect(try formatFixed(s.mean, decimals: 2) == shown.0)
        #expect(try formatFixed(s.sd, decimals: 2) == shown.1)
        #expect(try formatFixed(s.rsd, decimals: 2) == shown.2)
    }

    @Test func week2() throws {
        try check(summary([9.8, 9.9, 10.0, 10.1, 10.2]), raw: (10.0296, 0.1586, 1.581), shown: ("10.03", "0.16", "1.58"))
        try check(summary([9.9, 9.9, 10.0, 10.1, 10.1]), raw: (10.0296, 0.1003, 1.000), shown: ("10.03", "0.10", "1.00"))
        try check(summary([49.7, 49.9, 50.1]), raw: (50.0476, 0.2006, 0.401), shown: ("50.05", "0.20", "0.40"))
    }

    @Test func week3() throws {
        let theo = try theoreticalYieldGrams(
            limitingMoles: try limitingExtent([(0.0200, 1)]), productMolarMass: 100.09)
        #expect(abs(theo - 2.0018) < 5e-5)
        #expect(try formatSignificant(theo, digits: 3) == "2.00")
        let y = try percentYield(actualGrams: 1.200, theoreticalGrams: theo)
        #expect(abs(y - 59.946) < 5e-3)
        #expect(try formatFixed(y, decimals: 1) == "59.9")
        #expect(try formatFixed(try percentYield(actualGrams: 1.200, theoreticalGrams: 2.00), decimals: 1) == "60.0")
    }

    @Test func week4() throws {
        // Synthetic titration volumes, chosen for this test.
        let nKHP = try molesFromMass(grams: 0.5, molarMass: 204.22)
        let concentrations = [20.0, 25.0, 30.0].map { nKHP / ($0 / 1000) }
        let expected = [0.1224170013, 0.0979336010, 0.0816113342]
        for (actual, reference) in zip(concentrations, expected) {
            #expect(abs(actual - reference) < 1e-9)
        }
        let mean = try arithmeticMean(concentrations)
        let sd = try sampleStandardDeviation(concentrations)
        let rsd = try relativeStandardDeviationPercent(concentrations)
        #expect(abs(mean - 0.1006539788) < 1e-9)
        #expect(abs(sd - 0.0205384020) < 1e-9)
        #expect(abs(rsd - 20.40495793) < 1e-7)
        #expect(try formatSignificant(mean, digits: 3) == "0.101")
        #expect(try formatSignificant(sd, digits: 2) == "0.021")
        #expect(try formatSignificant(rsd, digits: 2) == "20")
    }
}
