import ChemCore
import Foundation
import Testing
@testable import LabSimulator

struct PrecipitationSimulatorTests {
    private func masses() throws -> PrecipitationMolarMasses {
        let catalog = try CatalogLoader.reagents(in: AnalysisFixtures.bundle)
        let ca = try #require(catalog.reagents.first { $0.id == "calcium-chloride" }?.molarMass?.value)
        let co = try #require(catalog.reagents.first { $0.id == "sodium-carbonate" }?.molarMass?.value)
        let caco3 = try #require(catalog.products.first { $0.id == "calcium-carbonate" }?.molarMass.value)
        return PrecipitationMolarMasses(calciumChloride: ca, sodiumCarbonate: co, calciumCarbonate: caco3)
    }

    @Test func fixtureReproducesReportWithoutIntermediateRounding() throws {
        let r = try PrecipitationResult.reaction(calciumMoles: 0.0200, carbonateMoles: 0.0413, productMolarMass: 100.09)
        #expect(r.limiting == .calciumChloride)
        #expect(abs(r.theoreticalG - 2.0018) < 1e-9)
        #expect(simNumber(r.theoreticalG) == "2.00")
        let yield = try percentYield(actualGrams: 1.200, theoreticalGrams: r.theoreticalG)
        #expect(simNumber(yield, 1) == "59.9")
        // 이론값을 2.00으로 먼저 반올림하면 60.0 %가 된다.
        #expect(simNumber(try percentYield(actualGrams: 1.200, theoreticalGrams: 2.00), 1) == "60.0")
    }

    @Test func defaultConditionsMatchReportMoles() throws {
        let r = try PrecipitationResult.evaluate(PrecipitationConditions(), PrecipitationErrors(), masses: masses())
        #expect(r.limiting == .calciumChloride)
        #expect(simNumber(r.calciumMoles, 4) == "0.0198")
        #expect(simNumber(r.carbonateMoles, 4) == "0.0415")
        #expect(simNumber(r.excessMoles, 4) == "0.0217")
        #expect(abs(r.yieldPercent - 100) < 1e-9)
    }

    @Test func errorModelsAreDeterministic() throws {
        let m = try masses()
        var errors = PrecipitationErrors(transferLoss: true, filtrateLoss: true)
        let lossy = try PrecipitationResult.evaluate(PrecipitationConditions(), errors, masses: m)
        let expected = lossy.theoreticalG * (1 - 0.20) * (1 - 0.10)
        #expect(abs(lossy.netG - expected) < 1e-9)
        #expect(lossy.yieldPercent < 100)
        // 덜 마르면 수분이 남아 100 %를 넘는다.
        errors = PrecipitationErrors(underDried: true)
        var short = PrecipitationConditions()
        short.dryHours = 1
        #expect(try PrecipitationResult.evaluate(short, errors, masses: m).yieldPercent > 100)
        #expect(try PrecipitationResult.evaluate(PrecipitationConditions(), errors, masses: m).residualWaterG < 1e-3)
    }
}
