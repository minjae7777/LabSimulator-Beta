import Testing
@testable import ChemCore

@Suite("화학양론")
struct StoichiometryTests {
    @Test func yields() throws {
        let theo = try theoreticalYieldGrams(limitingMoles: 0.0200, productMolarMass: 100.09)
        #expect(abs(theo - 2.0018) < 5e-5)
        #expect(abs(try percentYield(actualGrams: 1.200, theoreticalGrams: 2.0018) - 59.946) < 5e-3)
        let y = try percentYield(actualGrams: 1.200, theoreticalGrams: 2.00)
        #expect(abs(y - 60.0) < 1e-9)
        #expect(try formatFixed(y, decimals: 1) == "60.0")
    }

    @Test func limiting() throws {
        #expect(try limitingExtent([(0.05, 1), (0.03, 2), (1, 1)]) == 0.015)
        #expect(throws: ChemCoreError.self) { try limitingExtent([]) }
        #expect(throws: ChemCoreError.self) { try limitingExtent([(1, 0)]) }
    }

    @Test func invalid() {
        #expect(throws: ChemCoreError.self) { try molesFromMass(grams: 1, molarMass: 0) }
        #expect(throws: ChemCoreError.self) { try molesFromMass(grams: -1, molarMass: 1) }
        #expect(throws: ChemCoreError.self) { try percentYield(actualGrams: 1, theoreticalGrams: 0) }
        #expect(throws: ChemCoreError.self) { try theoreticalYieldGrams(limitingMoles: .nan, productMolarMass: 1) }
    }
}
