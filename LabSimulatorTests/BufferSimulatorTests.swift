import ChemCore
import Foundation
import Testing
@testable import LabSimulator

struct BufferSimulatorTests {
    private func pKa() throws -> Double {
        let catalog = try CatalogLoader.reagents(in: AnalysisFixtures.bundle)
        let acid = try #require(catalog.reagents.first { $0.id == "acetic-acid" })
        return try #require(acid.pKa?.value)
    }

    @Test func initialPHMatchesChargeBalanceSolver() throws {
        let pKa = try pKa()
        let conditions = BufferConditions()
        // 1 : 1 → 0.25 M HA + 0.25 M A⁻ (총 0.5 M, Na⁺ 0.25 M)
        let expected = try solvePH(totalWeakAcid: 0.5, pKa: pKa, netStrongCation: 0.25)
        #expect(try conditions.pH(.buffer, pKa: pKa) == expected)
        #expect(abs(expected - pKa) < 0.01)
        #expect(conditions.hendersonPH(.buffer, pKa: pKa) == pKa)
    }

    @Test func bufferResistsAcidBetterThanWater() throws {
        let pKa = try pKa()
        var conditions = BufferConditions()
        let bufferStart = try conditions.pH(.buffer, pKa: pKa)
        let waterStart = try conditions.pH(.water, pKa: pKa)
        conditions.hclDrops = 5
        let bufferDelta = abs(try conditions.pH(.buffer, pKa: pKa) - bufferStart)
        let waterDelta = abs(try conditions.pH(.water, pKa: pKa) - waterStart)
        #expect(bufferDelta < 0.2)
        #expect(bufferDelta < waterDelta)
    }

    @Test func hendersonUnavailableAfterCapacityExceeded() throws {
        let pKa = try pKa()
        var conditions = BufferConditions()
        conditions.acidParts = 4
        conditions.titrantMolarity = 6
        conditions.hclDrops = 4  // 1.2 mmol H⁺ > n(A⁻) 1.0 mmol
        #expect(conditions.hendersonPH(.buffer, pKa: pKa) == nil)
        #expect(try conditions.pH(.buffer, pKa: pKa) < 2)
    }
}
