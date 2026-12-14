import Foundation
import SwiftData
import Testing
@testable import LabSimulator

@Suite("실험일과 홈 상태")
struct ExperimentScheduleTests {
    private let bundle = Bundle(for: CatalogBundleAnchor.self)

    private func date(_ day: Int, hour: Int = 0) throws -> Date {
        try #require(ExperimentSchedule.calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)))
    }

    private func experiments() throws -> [Experiment] {
        try CatalogLoader.experiments(in: bundle).experiments
    }

    @Test func catalogDatesAndNextUndatedExperiment() throws {
        let now = try date(7)
        let schedules = try experiments().map { ExperimentSchedule($0, now: now) }
        #expect(schedules.allSatisfy { $0.dateLabel == "실험일 미정" })
        #expect(schedules.allSatisfy { $0.status == .planned })
        let next = try #require(ExperimentSchedule.next(in: schedules))
        #expect(next.id == 2)
        #expect(next.dateLabel == "실험일 미정")
        #expect(next.countdown == nil)
    }

    @Test func countdownAndStatusFollowSeoulDay() throws {
        let experiment = try #require(try experiments().first { $0.week == 8 })
        let scheduled = try date(10, hour: 21)
        let threeDays = ExperimentSchedule(experiment, scheduledDate: scheduled, now: try date(7, hour: 23))
        let sameDay = ExperimentSchedule(experiment, scheduledDate: scheduled, now: try date(10))
        #expect(threeDays.countdown == "D-3")
        #expect(sameDay.countdown == "D-day")
        #expect(sameDay.status == .today)
    }

    @Test func overrideAndRehearsalAndNextDatedExperiment() throws {
        let entries = try experiments()
        let week4 = try #require(entries.first { $0.week == 4 })
        let week8 = try #require(entries.first { $0.week == 8 })
        let week9 = try #require(entries.first { $0.week == 9 })
        let now = try date(7)
        let scheduled = try date(10)
        let overridden = ExperimentSchedule(week4, scheduledDate: scheduled, rehearsalCompletedAt: now, now: now)
        #expect(overridden.dateLabel == "2026. 11. 10.(화)")
        #expect(overridden.status == .rehearsed)
        let undated = ExperimentSchedule(week8, rehearsalCompletedAt: now, now: now)
        #expect(undated.status == .rehearsed)
        let earliest = ExperimentSchedule(week9, scheduledDate: try date(9), now: now)
        #expect(ExperimentSchedule.next(in: [undated, overridden, earliest])?.id == 9)
    }

    @Test func scheduledDateSurvivesSave() throws {
        let container = try ModelContainer(for: ExperimentProgress.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let record = ExperimentProgress(week: 8)
        let scheduled = try date(10)
        record.scheduledDate = scheduled
        context.insert(record)
        try context.save()

        let records = try ModelContext(container).fetch(FetchDescriptor<ExperimentProgress>())
        #expect(records.first?.scheduledDate == scheduled)
    }
}
