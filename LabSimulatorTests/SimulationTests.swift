import ChemCore
import Foundation
import RealityKit
import SwiftData
import Testing
@testable import LabSimulator

struct SimulationTests {
    @MainActor @Test func flaskImportsWithTransparentGlassAndOpaqueMarkings() async throws {
        let model = try await Entity(named: "Erlenmeyer250mL", in: .main)
        func surface(_ name: String) throws -> PhysicallyBasedMaterial {
            let part = try #require(model.findEntity(named: name))
            let surfaces = [part] + Array(part.children)
            let materials = surfaces.compactMap {
                $0.components[ModelComponent.self]?.materials.first as? PhysicallyBasedMaterial
            }
            return try #require(materials.first)
        }
        let glass = try surface("GlassBody")
        guard case .transparent = glass.blending else {
            Issue.record("The flask glass was imported as an opaque material.")
            return
        }
        let enamel = try surface("NominalCapacity")
        if case .transparent = enamel.blending {
            Issue.record("The graduation enamel should remain opaque.")
        }
    }

    @MainActor @Test func bundledLabEquipmentLoadsInRealityKit() async throws {
        let assets = Bundle.main.urls(forResourcesWithExtension: "usdz", subdirectory: nil) ?? []
        let items = EquipmentItem.catalog.flatMap(\.items)
        let ids = items.map(\.id)
        #expect(ids.count == Set(ids).count)
        #expect(Set(ids) == Set(assets.map { $0.deletingPathExtension().lastPathComponent }))
        for item in items {
            let model = try await Entity(named: item.id, in: .main)
            let size = model.visualBounds(relativeTo: nil).extents
            #expect(size.x > 0 && size.y > 0 && size.z > 0, "Empty model: \(item.id)")
            for part in item.glassParts {
                #expect(model.findEntity(named: part) != nil, "Missing glass part: \(item.id)/\(part)")
            }
        }
    }

    @MainActor @Test func benchLoadsDetailedBuretteOnlyFor25ML() async throws {
        let detailed = LabBenchScene()
        await detailed.load(capacity: 25)
        let zero = try #require(detailed.root.findEntity(named: "Mark0"))
        let full = try #require(detailed.root.findEntity(named: "MarkFull"))
        let nozzle = try #require(detailed.root.findEntity(named: "NozzleTip"))
        let stopcock = try #require(detailed.root.findEntity(named: "Stopcock"))
        #expect(detailed.root.findEntity(named: "Graduations") != nil)
        #expect(detailed.root.findEntity(named: "StandClamp") != nil)
        #expect(detailed.root.findEntity(named: "WeightedBase") != nil)
        #expect(detailed.root.findEntity(named: "GlassBody") != nil)
        #expect(abs(zero.position(relativeTo: detailed.root).y - full.position(relativeTo: detailed.root).y - 0.431) < 0.001)
        #expect(abs(nozzle.position(relativeTo: detailed.root).y - 0.20) < 0.001)
        let axis = stopcock.orientation(relativeTo: detailed.root).act([0, 0, 1])
        #expect(abs(axis.z - 1) < 0.001)

        let fallback = LabBenchScene()
        await fallback.load(capacity: 50)
        #expect(fallback.root.findEntity(named: "Graduations") == nil)
        #expect(fallback.root.findEntity(named: "Tube") != nil)
        #expect(fallback.root.findEntity(named: "StandClamp") != nil)
    }

    @Test func catalogDrivesBothCurvesAndColorRanges() throws {
        let catalog = try CatalogLoader.reagents(in: AnalysisFixtures.bundle)
        let khp = try #require(catalog.reagents.first { $0.id == "khp" })
        #expect(khp.pKa?.value == 5.4083)
        #expect(khp.pKa?.source == .literature)
        #expect(khp.pKa?.needsConfirmation == true)
        #expect(khp.pKa?.sourceDetail.contains("Hamer & Acree") == true)
        let acid = try #require(catalog.reagents.first { $0.id == "acetic-acid" })
        #expect(acid.pKa?.source == .literature)
        for scenario in [SimulationScenario.standardization, .indicatorComparison] {
            let reagent = scenario == .standardization ? khp : acid
            let clock = ContinuousClock()
            let start = clock.now
            let curve = try scenario.curve(scenario.defaultConditions, reagent: reagent)
            let elapsed = start.duration(to: clock.now)
            print("\(scenario.title) curve: \(elapsed)")
            #expect(curve.values.count == 5001)
        }
        let phenol = try #require(SimulationIndicatorScale(catalog.reagents.first { $0.id == "phenolphthalein" }?.indicator))
        let methyl = try #require(SimulationIndicatorScale(catalog.reagents.first { $0.id == "methyl-orange" }?.indicator))
        #expect(phenol.range == 8.2...10)
        #expect(phenol.highName == "자홍색")
        #expect(phenol.color(at: 7).opacity == 0)
        #expect(methyl.range == 3.1...4.4)
        #expect(methyl.label(at: 5) == "황색")
    }

    @Test func completedRunDoesNotChangeReportsOrSchedule() throws {
        let schema = Schema([ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self, SimulationRun.self])
        let container = try ModelContainer(for: schema, configurations: [.init(isStoredInMemoryOnly: true)])
        let context = container.mainContext
        let progress = ExperimentProgress(week: 4)
        let now = Date(timeIntervalSince1970: 1_794_009_600)
        let scheduled = now.addingTimeInterval(3 * 86_400)
        progress.scheduledDate = scheduled
        context.insert(progress)

        let (template, readings) = try AnalysisFixtures.week4()
        let session = try #require(readings.first?.session)
        context.insert(session)
        for reading in readings { context.insert(reading) }
        try context.save()
        let before = try AnalysisFixtures.result(template, session.measurements ?? [])
        let table = template.tables[0]
        let original = before.reportTable(table, number: 1, combinedStats: false)
        var errors = TitrationErrors()
        errors.extraDrops = 2
        try SimulationRun.finish(scenario: .standardization, conditions: SimulationScenario.standardization.defaultConditions,
                                 indicator: .phenolphthalein, errors: errors, dropML: 0.05,
                                 endpointML: 24.49, userReadingML: 24.50, at: now, in: context)
        let reader = ModelContext(container)
        let run = try #require(reader.fetch(FetchDescriptor<SimulationRun>()).first)
        #expect(run.kindRaw == MeasurementKind.simulated.rawValue)
        #expect(run.week == 4)
        #expect(run.endpointML == 24.49)
        #expect(run.userReadingML == 24.50)
        #expect(try JSONDecoder().decode(TitrationErrors.self, from: run.errorsData) == errors)
        let savedProgress = try #require(reader.fetch(FetchDescriptor<ExperimentProgress>()).first)
        #expect(savedProgress.scheduledDate == scheduled)
        #expect(savedProgress.rehearsalCompletedAt == now)
        let week4 = try #require(CatalogLoader.experiments(in: AnalysisFixtures.bundle).experiments.first { $0.week == 4 })
        #expect(week4.engineImplemented)
        let schedule = ExperimentSchedule(week4, scheduledDate: savedProgress.scheduledDate,
                                          rehearsalCompletedAt: savedProgress.rehearsalCompletedAt, now: now)
        #expect(schedule.status == .rehearsed)
        let sessions = try reader.fetch(FetchDescriptor<MeasurementSession>())
        #expect(sessions.count == 1)
        let persisted = try #require(sessions.first?.measurements)
        #expect(persisted.count == readings.count)
        let after = try AnalysisFixtures.result(template, persisted).reportTable(table, number: 1, combinedStats: false)
        #expect(after.html == original.html)
        #expect(after.plainText == original.plainText)
    }

    @Test func defaultSourcesAndBuretteSelection() throws {
        let scenario = SimulationScenario.standardization
        #expect(scenario.defaultConditions.buretteCapacity == .standard)
        #expect(SimulationScenario.buretteSource.value == 25)
        #expect(SimulationScenario.buretteSource.sourceDetail.contains("25 mL 뷰렛 사용"))
        #expect(SimulationScenario.khpMassSource.value == 0.5)
        #expect(scenario.sampleSource.value == 50)
        #expect(scenario.baseSource.value == 0.100)
        let sample = SimulationScenario.indicatorComparison.sampleSource
        #expect(sample.value == 10)
        #expect(sample.source == .appDefault)
        #expect(!sample.needsConfirmation)
        let catalog = try CatalogLoader.reagents(in: AnalysisFixtures.bundle)
        let khp = try #require(catalog.reagents.first { $0.id == scenario.acidID })
        var large = scenario.defaultConditions
        large.buretteCapacity = .large
        #expect(try scenario.curve(large, reagent: khp).maximumML == 100)
    }

    @Test func standardizationFinishesWithinOneBuretteAtDefaultConcentration() throws {
        let scenario = SimulationScenario.standardization
        let conditions = scenario.defaultConditions
        let reagent = try #require(CatalogLoader.reagents(in: AnalysisFixtures.bundle).reagents.first { $0.id == scenario.acidID })
        let curve = try scenario.curve(conditions, reagent: reagent)
        let capacity = conditions.buretteCapacity.milliliters
        let start = Date(timeIntervalSince1970: 1_000)
        var flow = BuretteFlow()
        flow.setRate(1, at: start, limit: capacity)
        let endpoint = start.addingTimeInterval(curve.equivalenceML)
        flow.setRate(0, at: endpoint, limit: capacity)
        #expect(abs(flow.totalVolume(at: endpoint, capacity: capacity) - 24.48) < 0.01)
        let didRefill = flow.refill(at: endpoint, capacity: capacity)
        #expect(!didRefill)
        #expect(!flow.refilled)
    }

    @Test func refillStopsFlowResetsOnlyTheScaleAndSumsBothReadings() throws {
        let scenario = SimulationScenario.standardization
        var conditions = scenario.defaultConditions
        conditions.baseMolarity = 0.090
        let reagent = try #require(CatalogLoader.reagents(in: AnalysisFixtures.bundle).reagents.first { $0.id == scenario.acidID })
        let curve = try scenario.curve(conditions, reagent: reagent)
        let capacity = conditions.buretteCapacity.milliliters
        let start = Date(timeIntervalSince1970: 1_000)
        var flow = BuretteFlow()
        flow.setRate(4, at: start, limit: capacity)
        let empty = start.addingTimeInterval(10)
        #expect(flow.volume(at: empty, limit: capacity) == 25)
        flow.addDrop(0.05, at: empty, limit: capacity)
        #expect(flow.rate == 0)
        #expect(flow.totalVolume(at: empty, capacity: capacity) == 25)
        let didRefill = flow.refill(at: empty, capacity: capacity)
        #expect(didRefill)
        #expect(flow.volume(at: empty, limit: capacity) == 0)
        #expect(flow.totalVolume(at: empty, capacity: capacity) == 25)
        let didRefillAgain = flow.refill(at: empty, capacity: capacity)
        #expect(!didRefillAgain)
        flow.setRate(1, at: empty, limit: capacity)
        let stop = empty.addingTimeInterval(curve.equivalenceML - capacity)
        let total = flow.totalVolume(at: stop, capacity: capacity)
        #expect(abs(total - 27.20) < 0.01)
        #expect(abs(flow.volume(at: stop, limit: capacity) - 2.20) < 0.01)

        let container = try ModelContainer(for: ExperimentProgress.self, SimulationRun.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        #expect(throws: ChemCoreError.self) {
            try SimulationRun.finish(scenario: scenario, conditions: conditions, indicator: .phenolphthalein,
                                     errors: TitrationErrors(), dropML: 0.05, endpointML: total, userReadingML: 2.20,
                                     in: context)
        }
        try SimulationRun.finish(scenario: scenario, conditions: conditions, indicator: .phenolphthalein,
                                 errors: TitrationErrors(), dropML: 0.05, endpointML: total, userReadingML: 2.20,
                                 firstReadingML: 25, in: context)
        let run = try #require(context.fetch(FetchDescriptor<SimulationRun>()).first)
        #expect(run.endpointML == total)
        #expect(abs(run.userReadingML - 27.20) < 1e-12)
        let saved = try #require(JSONSerialization.jsonObject(with: run.conditionsData) as? [String: Any])
        #expect(saved["buretteCapacityML"] as? Int == 25)
        #expect(saved["firstReadingML"] as? Double == 25)
        #expect(saved["lastReadingML"] as? Double == 2.20)
    }

    @Test func pausedFlowPreservesDispensedVolumeUntilRestarted() {
        let start = Date(timeIntervalSince1970: 100)
        var flow = BuretteFlow()
        flow.setRate(2, at: start, limit: 25)
        flow.setRate(0, at: start.addingTimeInterval(3), limit: 25)
        #expect(flow.totalVolume(at: start.addingTimeInterval(60), capacity: 25) == 6)
        flow.setRate(1, at: start.addingTimeInterval(60), limit: 25)
        #expect(flow.totalVolume(at: start.addingTimeInterval(62), capacity: 25) == 8)
    }

    @Test func flowUsesElapsedTimeAndStopsAtCapacity() {
        var flow = BuretteFlow()
        let time = Date(timeIntervalSince1970: 1_000)
        flow.setRate(4, at: time, limit: 50)
        #expect(flow.volume(at: time.addingTimeInterval(3), limit: 50) == 12)
        flow.addDrop(0.05, at: time.addingTimeInterval(3), limit: 50)
        #expect(flow.restingML == 12.05)
        #expect(flow.rate == 0)
        #expect(flow.dropAge(at: time.addingTimeInterval(3.5), dropML: 0.05, limit: 50) == 0.5)
        flow.stir(at: time.addingTimeInterval(3.5), limit: 50)
        #expect(flow.dropAge(at: time.addingTimeInterval(3.5), dropML: 0.05, limit: 50) > 2)
        flow.setRate(4, at: time.addingTimeInterval(4), limit: 50)
        #expect(flow.volume(at: time.addingTimeInterval(100), limit: 50) == 50)
    }
}

struct LabBenchTests {
    @Test func liquidFractionClampsToUnitRange() {
        #expect(liquidFraction(volume: 0, capacity: 25) == 0)
        #expect(liquidFraction(volume: 25, capacity: 25) == 1)
        #expect(liquidFraction(volume: 12.5, capacity: 25) == 0.5)
        #expect(liquidFraction(volume: 30, capacity: 25) == 1)
        #expect(liquidFraction(volume: -1, capacity: 25) == 0)
    }
}
