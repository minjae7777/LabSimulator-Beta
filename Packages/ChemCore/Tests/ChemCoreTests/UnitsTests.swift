import Testing
@testable import ChemCore

@Suite("단위")
struct UnitsTests {
    @Test func kelvin() throws {
        #expect(abs(try celsiusToKelvin(25.0) - 298.15) < 1e-9)
        #expect(throws: ChemCoreError.self) { try celsiusToKelvin(-273.16) }
        #expect(throws: ChemCoreError.self) { try celsiusToKelvin(.nan) }
    }

    @Test func volume() throws {
        #expect(abs(try volumeML(massGrams: 10.0, densityGramsPerML: 0.99705) - 10.0296) < 5e-5)
        #expect(throws: ChemCoreError.self) { try volumeML(massGrams: 10, densityGramsPerML: 0) }
        #expect(throws: ChemCoreError.self) { try volumeML(massGrams: -1, densityGramsPerML: 1) }
        #expect(throws: ChemCoreError.self) { try volumeML(massGrams: .infinity, densityGramsPerML: 1) }
    }
}
