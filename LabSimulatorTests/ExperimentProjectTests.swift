import Foundation
import SwiftData
import Testing
@testable import LabSimulator

@MainActor
struct ExperimentProjectTests {
    @Test func renamedAndMovedDefaultsKeepTheirOriginalRecordIdentity() throws {
        let experiments = try CatalogLoader.experiments(in: Bundle(for: CatalogBundleAnchor.self)).experiments
        var library = ProjectLibrary()
        var original = try #require(library.projects(for: experiments, recordedWeeks: [4]).first { $0.catalogWeek == 4 })
        let folder = ProjectFolder(name: "표준화")
        library.save(folder)
        original.title = "원액 검증"
        original.folderID = folder.id
        library.save(original)
        let independent = ExperimentProject(title: original.title, templateWeek: 4, folderID: folder.id, memo: "조건 확인")
        library.save(independent)

        let restored = try JSONDecoder().decode(ProjectLibrary.self, from: JSONEncoder().encode(library))
        let projects = restored.projects(for: experiments, recordedWeeks: [4])
        #expect(projects.count == 2)
        let renamed = try #require(projects.first { $0.id == original.id })
        #expect(renamed.title == "원액 검증" && renamed.folderID == folder.id)
        #expect(renamed.templateWeek == 4 && renamed.recordID == nil)
        #expect(projects.first { $0.recordID == independent.id }?.memo == "조건 확인")
        #expect(restored.folders.first?.id == folder.id)
    }

    @Test func projectRunsAndBenchSessionsAreIsolatedFromLegacyRecords() throws {
        let container = try ModelContainer(for: SimulationRun.self, ExperimentProgress.self, MeasurementSession.self,
                                           Measurement.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let first = UUID()
        let second = UUID()
        let records = KHPBenchRecords(container: container)
        let legacy = try records.createSession(title: "기존 실험대")
        try records.update(1, source: .measured, in: legacy) { try $0.edit([.mass: "0.5004"]) }
        #expect(try records.projectSession(first, title: "시료 A") == first)
        try records.update(1, source: .measured, in: first) { try $0.edit([.mass: "0.5401"]) }
        #expect(try records.projectSession(first, title: "이름을 바꾼 시료 A") == first)
        #expect(try records.projectSession(second, title: "시료 B") == second)
        #expect(try records.trials(in: first, source: .measured)[0].readings[.mass] == "0.5401")
        #expect(try records.trials(in: second, source: .measured)[0].readings.isEmpty)
        #expect(try records.trials(in: legacy, source: .measured)[0].readings[.mass] == "0.5004")

        try SimulationRun.record(week: 2, scenarioRaw: "volumetric-pipette", conditionsData: Data(),
                                 endpointML: 25, userReadingML: 24.98, projectID: first.uuidString, in: context)
        #expect(try context.fetchCount(FetchDescriptor<ExperimentProgress>()) == 0)
        #expect(try context.fetchCount(RecordSyncStore.importableRuns) == 0)
        let id = first.uuidString
        let selected = FetchDescriptor<SimulationRun>(predicate: #Predicate { $0.week == 2 && $0.projectID == id })
        #expect(try context.fetch(selected).first?.userReadingML == 24.98)

        let local = MeasurementSession(week: 4, title: "프로젝트 분석")
        local.projectID = id
        context.insert(local)
        let existing = MeasurementSession(week: 4, title: "기존 분석")
        context.insert(existing)
        try context.save()
        #expect(try context.fetch(RecordSyncStore.importableSessions).map(\.title) == ["기존 분석"])
    }

    // MARK: 기록 있는 주차만 「이전 기록」

    private func catalogExperiments() throws -> [Experiment] {
        try CatalogLoader.experiments(in: Bundle(for: CatalogBundleAnchor.self)).experiments
    }

    @Test func emptyLibraryWithoutRecordsHasNoProjects() throws {
        #expect(try ProjectLibrary().projects(for: catalogExperiments(), recordedWeeks: []).isEmpty)
    }

    @Test func overridesFollowRecordsAndUserProjectsAlwaysStay() throws {
        let experiments = try catalogExperiments()
        var library = ProjectLibrary()
        let folder = ProjectFolder(name: "표준화")
        library.save(folder)
        var renamed = ExperimentProject.catalog(try #require(experiments.first { $0.week == 4 }))
        renamed.title = "원액 검증"
        renamed.folderID = folder.id
        library.save(renamed)
        let user = ExperimentProject(title: "내 프로젝트", templateWeek: 4)
        library.save(user)

        let hidden = library.projects(for: experiments, recordedWeeks: [])
        #expect(hidden.map(\.id) == [user.id])

        let shown = library.projects(for: experiments, recordedWeeks: [4])
        #expect(shown.map(\.id) == ["catalog-4", user.id])
        #expect(shown[0].title == "원액 검증" && shown[0].folderID == folder.id && shown[0].recordID == nil)
    }

    @Test func recordedWeeksFollowsDefaultWeekRecordsOnly() throws {
        let container = try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, LabSimulator.Measurement.self,
                                           SimulationRun.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        func session(_ week: Int, project: String? = nil, keys: [String]) {
            let value = MeasurementSession(week: week, title: "s")
            value.projectID = project
            context.insert(value)
            for key in keys {
                let measurement = LabSimulator.Measurement(quantityKey: key, trial: 1, value: 1, unit: "mL", kind: .measured)
                measurement.session = value
                context.insert(measurement)
            }
        }
        func run(_ week: Int, project: String? = nil) {
            let value = SimulationRun(week: week, scenarioRaw: "x", conditionsData: Data(), errorsData: Data(),
                                      endpointML: 0, userReadingML: 0, recordedAt: .now)
            value.projectID = project
            context.insert(value)
        }
        let progress = ExperimentProgress(week: 3)
        context.insert(progress)
        session(4, keys: ["khpBench.trial.v1", "khpBench.state.v1"])   // 판독값 있음
        session(5, keys: [])                                            // 빈 세션(실험대를 열기만 함)
        session(6, keys: ["khpBench.state.v1"])                         // KHP 상태만(조작 중)
        session(7, keys: ["labBench.state.v1"])                         // 공통 실험대 상태만(완료 전)
        session(8, project: "P", keys: ["khpBench.trial.v1"])           // 프로젝트 세션
        run(9, project: "P")                                            // 프로젝트 실행
        run(10)                                                         // 기본 실행
        try context.save()

        let weeks = ProjectLibrary.recordedWeeks(
            progress: [progress],
            sessions: try context.fetch(FetchDescriptor<MeasurementSession>()),
            runs: try context.fetch(FetchDescriptor<SimulationRun>()))
        #expect(weeks == [3, 4, 6, 7, 10])
    }
}
