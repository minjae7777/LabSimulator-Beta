import Foundation
import SwiftData
import Testing
@testable import LabSimulator

struct KHPBenchTests {
    @Test func designFixtureAndUnroundedStatistics() throws {
        var first = KHPBenchTrial(number: 1, source: .measured)
        var second = KHPBenchTrial(number: 2, source: .measured)
        var third = KHPBenchTrial(number: 3, source: .measured)
        try first.edit([.mass: "0.5004", .initial: "0.50", .final: "25.30"])
        try second.edit([.mass: "0.4987", .initial: "0.35", .final: "25.00"])
        try third.edit([.mass: "0.5021", .initial: "0.20"])
        #expect(first.consumedML == 24.80)
        #expect(second.consumedML == 24.65)
        #expect(third.missing == [.final])
        #expect(third.concentration == nil)
        #expect(KHPBenchStatistics.concentrationText(first.concentration) == "0.09880")
        #expect(KHPBenchStatistics.concentrationText(second.concentration) == "0.09907")

        let stats = KHPBenchStatistics(trials: [first, second, third])
        #expect(abs(try #require(stats.mean) - 0.09893413151834766) < 1e-12)
        #expect(KHPBenchStatistics.concentrationText(stats.mean) == "0.09893")
        #expect(KHPBenchStatistics.deviationText(stats.standardDeviation) == "0.00019")
        #expect(KHPBenchStatistics.fixedText(stats.rsd) == "0.19")
        #expect(KHPBenchStatistics.fixedText(first.consumedML) == "24.80")

        try third.edit([.final: "25.05"])
        #expect(third.consumedML == 24.85)
        #expect(KHPBenchStatistics.concentrationText(third.concentration) == "0.09894")
    }

    @Test func reportIncludesOnlyCompleteNonExcludedMeasuredTrials() throws {
        let inputs: [KHPBenchTrial.Field: String] = [.mass: "0.5000", .initial: "0", .final: "25.00"]
        var measured = KHPBenchTrial(number: 1, source: .measured)
        var excluded = KHPBenchTrial(number: 2, source: .measured)
        var simulated = KHPBenchTrial(number: 3, source: .simulated)
        try measured.edit(inputs)
        try excluded.edit(inputs)
        excluded.excluded = true
        try simulated.edit(inputs)
        let incomplete = KHPBenchTrial(number: 3, source: .measured)
        let stats = KHPBenchStatistics(trials: [measured, excluded, simulated, incomplete])
        #expect(simulated.concentration != nil)
        #expect(stats.reportTrials == [measured])
        #expect(stats.mean == measured.concentration)
        #expect(stats.standardDeviation == nil)
        #expect(stats.rsd == nil)
        #expect(KHPBenchStatistics(trials: [excluded, simulated, incomplete]).mean == nil)
    }

    @Test func invalidEditsLeaveReadingsAndHistoryIntact() throws {
        var trial = KHPBenchTrial(number: 1, source: .measured)
        try trial.edit([.mass: "0.3999", .initial: "0.00", .final: "50.00"])
        #expect(trial.massOutsidePlan)
        let saved = trial
        #expect(throws: KHPBenchTrial.InputError.invalidNumber(.mass)) { try trial.edit([.mass: "0.5e0"]) }
        #expect(throws: KHPBenchTrial.InputError.precision(.mass)) { try trial.edit([.mass: "0.50000"]) }
        #expect(throws: KHPBenchTrial.InputError.precision(.final)) { try trial.edit([.final: "25.005"]) }
        #expect(throws: KHPBenchTrial.InputError.outsideBurette(.final)) { try trial.edit([.final: "50.01"]) }
        #expect(throws: KHPBenchTrial.InputError.readingsOutOfOrder) { try trial.edit([.final: "0.00"]) }
        #expect(trial == saved)
    }

    @Test func splitTitrationAndOriginalReadings() throws {
        var trial = KHPBenchTrial(number: 1, source: .measured)
        try trial.edit([.mass: "0.5021", .initial: "26.10"])
        #expect(throws: KHPBenchTrial.InputError.incompleteRefill) {
            try trial.edit([.intermediate: "49.98"])
        }
        try trial.edit([.intermediate: "49.98", .refill: "0.10"])
        #expect(throws: KHPBenchTrial.InputError.readingsOutOfOrder) { try trial.edit([.final: "0.09"]) }
        try trial.edit([.final: "1.07"])
        #expect(trial.consumedML == 24.85)

        try trial.edit([.final: "1.08"])
        try trial.edit([.final: ""])
        #expect(trial.consumedML == nil)
        try trial.edit([.final: "1.09"])
        #expect(trial.originals[.final] == "1.07")
        #expect(trial.edits.suffix(3).map(\.previous) == ["1.07", "1.08", ""])
    }

    @MainActor
    @Test func reopensBothSourcesAndPreservesLegacyExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent("records.store")
        let (benchID, previousReport) = try writeSessions(at: url)
        let container = try makeContainer(at: url)
        let store = KHPBenchRecords(container: container)
        let measured = try #require(store.trials(in: benchID, source: .measured).first)
        let simulated = try #require(store.trials(in: benchID, source: .simulated).first)
        #expect(measured.readings[.final] == "25.31")
        #expect(measured.originals[.final] == "25.30")
        #expect(measured.edits.last?.previous == "25.30")
        #expect(measured.excluded)
        #expect(simulated.readings[.final] == "25.05")
        #expect(KHPBenchStatistics(trials: [measured, simulated]).reportTrials.isEmpty)
        #expect(throws: KHPBenchRecords.StoreError.invalidSession) {
            try store.trials(in: UUID(), source: .measured)
        }

        let context = ModelContext(container)
        let legacySessions = try context.fetch(FetchDescriptor<MeasurementSession>())
        let legacy = try #require(legacySessions.first { $0.title == "기존 KHP 표준화" })
        #expect(legacy.templateVersion == nil)
        #expect(try phase5Report(records: legacy.measurements ?? []) == previousReport)
    }

    @MainActor
    @Test func failedDiskSaveLeavesPreviousReadingIntact() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent("records.store")
        let (benchID, _) = try writeSessions(at: url)
        let readOnly = KHPBenchRecords(container: try makeContainer(at: url, allowsSave: false))
        let before = try readOnly.trials(in: benchID, source: .measured)
        #expect(throws: (any Error).self) {
            try readOnly.update(1, source: .measured, in: benchID) { try $0.edit([.final: "25.40"]) }
        }
        let reopened = KHPBenchRecords(container: try makeContainer(at: url))
        #expect(try reopened.trials(in: benchID, source: .measured) == before)
    }

    @MainActor
    private func makeContainer(at url: URL, allowsSave: Bool = true) throws -> ModelContainer {
        let schema = Schema([ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(url: url, allowsSave: allowsSave, cloudKitDatabase: .none)
        ])
    }

    @MainActor
    private func writeSessions(at url: URL) throws -> (UUID, String) {
        let container = try makeContainer(at: url)
        let context = ModelContext(container)
        let (_, records) = try AnalysisFixtures.week4()
        let legacy = MeasurementSession(week: 4, title: "기존 KHP 표준화")
        context.insert(legacy)
        for record in records {
            record.session = legacy
            context.insert(record)
        }
        try context.save()
        let store = KHPBenchRecords(container: container)
        let benchID = try store.createSession(title: "실험대 KHP 표준화")
        try store.update(1, source: .measured, in: benchID) {
            try $0.edit([.mass: "0.5004", .initial: "0.50", .final: "25.30"])
        }
        try store.update(1, source: .measured, in: benchID) {
            try $0.edit([.final: "25.31"])
            $0.excluded = true
        }
        try store.update(1, source: .simulated, in: benchID) {
            try $0.edit([.mass: "0.5021", .initial: "0.20", .final: "25.05"])
        }
        return (benchID, try phase5Report(records: records))
    }

    private func phase5Report(records: [LabSimulator.Measurement]) throws -> String {
        let template = try AnalysisFixtures.template(4)
        let result = try AnalysisFixtures.result(template, records)
        return result.reportTable(template.tables[0], number: 1, combinedStats: false).html
    }
}
