import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// F3-1: 유형 미지정 프로젝트의 자유 실험대, 그리고 유형을 선택한 새 프로젝트가 빈 실험대에서 시작하는 경로.
@MainActor
struct LabBenchFreeTests {
    private static let weeks = [2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13]

    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func freeDefinitionHasAllEquipmentAndNoProcedure() {
        let free = LabBenchDefinition.free
        let catalog = EquipmentItem.catalog.flatMap(\.items)
        #expect(free.items.count == catalog.count && free.items.allSatisfy { $0.kind == .equipment && $0.modelName == $0.id })
        #expect(free.steps.isEmpty && !free.hasProcedure && free.items.filter { $0.kind == .reagent }.isEmpty)
        #expect(!Self.weeks.contains(free.week) && free.week != 4)
        #expect(LabBenchDefinition.definition(week: free.week) == nil)
    }

    @Test func freeBenchStartsEmptyPlacesSavesAndIsolatesProjects() throws {
        let container = try container()
        let a = UUID(), b = UUID()
        let model = LabBenchModel(definition: .free, container: container, projectID: a, title: "A")
        #expect(model.state.placed.isEmpty)
        model.toggle(LabBenchDefinition.free.items[0])
        let id = LabBenchDefinition.free.items[0].id
        model.drag(id, to: .init(x: 0.2, y: 0.1))
        model.drop(id)
        #expect(model.state.placed == [id] && model.point(of: id) == .init(x: 0.2, y: 0.1))
        let reopened = LabBenchModel(definition: .free, container: container, projectID: a, title: "A")
        #expect(reopened.state.placed == [id] && reopened.point(of: id) == .init(x: 0.2, y: 0.1))
        let other = LabBenchModel(definition: .free, container: container, projectID: b, title: "B")
        #expect(other.state.placed.isEmpty)
    }

    @Test func freeBenchMakesNoRunAndIsNotAnalysisOrSyncTarget() throws {
        let container = try container()
        let project = UUID()
        let model = LabBenchModel(definition: .free, container: container, projectID: project, title: "A")
        model.placeAll()
        #expect(model.state.placed.count == LabBenchDefinition.free.items.count)
        model.finish()
        #expect(!model.state.recorded)
        let context = ModelContext(container)
        #expect(try context.fetch(FetchDescriptor<SimulationRun>()).isEmpty)
        let sessions = try context.fetch(FetchDescriptor<MeasurementSession>())
        #expect(sessions.count == 1 && sessions[0].templateVersion == KHPBenchRecords.sessionVersion)
        #expect(sessions[0].projectID == project.uuidString && sessions[0].week == LabBenchDefinition.free.week)
        // 분석 목록은 주차 템플릿과 bench 세션 표지로 거르고, 동기화 가져오기는 프로젝트 세션을 보지 않습니다.
        let templates = try AnalysisTemplateCatalog.load().templates
        #expect(!templates.contains { $0.week == LabBenchDefinition.free.week })
        #expect(try context.fetch(RecordSyncStore.importableSessions).isEmpty)
    }

    @Test func assigningTypeLaterStartsSeparateWeekBench() throws {
        let container = try container()
        let project = UUID()
        let free = LabBenchModel(definition: .free, container: container, projectID: project, title: "P")
        free.toggle(LabBenchDefinition.free.items[0])
        let typed = LabBenchModel(definition: .equilibrium, container: container, projectID: project, title: "P")
        #expect(typed.state.placed.isEmpty && typed.state.done.isEmpty)
        typed.placeAll()
        let again = LabBenchModel(definition: .free, container: container, projectID: project, title: "P")
        #expect(again.state.placed.count == 1)
    }

    @Test func newProjectOfEachCommonWeekStartsEmptyBuiltInPreparedStoredRestored() throws {
        for week in Self.weeks {
            let definition = try #require(LabBenchDefinition.definition(week: week))
            let container = try container()
            let fresh = LabBenchModel(definition: definition, container: container, projectID: UUID(), title: "새")
            #expect(fresh.state.placed.isEmpty && fresh.state.done.isEmpty && !fresh.state.recorded, "\(week)주차 새 프로젝트")
            let builtIn = LabBenchModel(definition: definition, container: container, projectID: nil, title: "기본")
            #expect(builtIn.state.placed.count == definition.items.count && builtIn.state.done.isEmpty, "\(week)주차 기본 제공")
            // 저장본: 하나 놓고 다시 열면 그대로
            let project = UUID()
            let model = LabBenchModel(definition: definition, container: container, projectID: project, title: "저장")
            model.toggle(definition.items[0])
            let reopened = LabBenchModel(definition: definition, container: container, projectID: project, title: "저장")
            #expect(reopened.state.placed == [definition.items[0].id], "\(week)주차 저장본")
        }
    }
}
