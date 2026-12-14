import Foundation
import SwiftData
import Testing
@testable import LabSimulator

private enum Phase3Store {
    @Model final class ExperimentProgress {
        var week: Int = 0
        var scheduledDate: Date?
        var rehearsalCompletedAt: Date?
        var memo: String = ""
        init(week: Int) { self.week = week }
    }

    @Model final class MeasurementSession {
        var week: Int = 0
        var createdAt: Date = Date.now
        var title: String = ""
        @Relationship(inverse: \Measurement.session) var measurements: [Measurement]? = []
        init(week: Int, title: String) { self.week = week; self.title = title }
    }

    @Model final class Measurement {
        var id: UUID = UUID()
        var quantityKey: String = ""
        var trial: Int = 1
        var value: Double = 0
        var unit: String = ""
        var kindRaw: String = "measured"
        var recordedAt: Date = Date.now
        var note: String = ""
        var derivedFrom: [UUID] = []
        var session: MeasurementSession?
        init(session: MeasurementSession) { self.session = session }
    }
}

struct AnalysisMigrationTests {
    @Test func phase3ScheduledDateAndMeasurementsSurviveStoreReopen() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let url = dir.appendingPathComponent("default.store")
        let date = Date(timeIntervalSince1970: 1_794_256_800)
        try createOldStore(at: url, date: date)

        let schema = Schema([ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self, SimulationRun.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: url)])
        let context = ModelContext(container)
        let progress = try #require(context.fetch(FetchDescriptor<ExperimentProgress>()).first)
        #expect(progress.week == 8)
        #expect(progress.scheduledDate == date)
        #expect(progress.memo == "기존 실험 메모")
        let session = try #require(context.fetch(FetchDescriptor<MeasurementSession>()).first)
        #expect(session.title == "이전 적정")
        #expect(session.templateVersion == nil)
        #expect(session.releaseID == nil)
        #expect(session.reagentData == nil)
        let record = try #require(session.measurements?.first)
        #expect(record.value == 22)
        #expect(record.rawText.isEmpty)
        #expect(record.groupKey == nil)
        let template = try AnalysisFixtures.template(4)
        let result = try AnalysisFixtures.result(template, [record])
        #expect(result.readings[.init(group: "main", key: "naohVolume", trial: 1)]?.raw == "22.0")
        #expect(record.valueType == "numeric")
        #expect(try context.fetchCount(FetchDescriptor<SimulationRun>()) == 0)
    }

    private func createOldStore(at url: URL, date: Date) throws {
        let schema = Schema([Phase3Store.ExperimentProgress.self, Phase3Store.MeasurementSession.self, Phase3Store.Measurement.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: url)])
        let context = ModelContext(container)
        let progress = Phase3Store.ExperimentProgress(week: 8)
        progress.scheduledDate = date
        progress.memo = "기존 실험 메모"
        context.insert(progress)
        let session = Phase3Store.MeasurementSession(week: 4, title: "이전 적정")
        context.insert(session)
        let record = Phase3Store.Measurement(session: session)
        record.quantityKey = "naohVolume"
        record.value = 22
        record.unit = "mL"
        context.insert(record)
        try context.save()
    }
}
