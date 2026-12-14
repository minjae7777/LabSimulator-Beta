import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// 2b: 기록이 재현에 필요한 값(최대 유량·시약 값·syncID)을 스스로 담는지 확인합니다.
@MainActor
struct ReproducibilityTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func maximumFlowIsSnapshotted() throws {
        let key = "simulation.maximumFlow"
        let original = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(original, forKey: key) }
        UserDefaults.standard.set(2.0, forKey: key)
        let d = LabBenchDefinition.indicatorTitration
        let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        for step in d.steps where !step.optional {
            switch step.control {
            case .perform: break
            case .dose(let dose): if dose.burette == nil { model.fillDrops(step) } else { model.addDose(step, big: true) }
            case .quantity(let q): model.draftQuantity[q.key] = q.defaultValue
            case .choice(let c): model.draftChoice[c.key] = c.options[0]
            }
            model.perform(step)
            if step.id == "p-initial" { break }
        }
        let step = try #require(d.steps.first { $0.id == "p-dose" })
        model.addDose(step)
        #expect(model.state.inputs[LabBenchTitrationErrors.flowKey] == 2)
        UserDefaults.standard.set(6.0, forKey: key)
        #expect(model.maximumFlow == 2)
        // 새 키가 없는 옛 저장본은 디코딩되고 전역 설정을 씁니다.
        let legacy = try JSONDecoder().decode(LabBenchState.self, from: Data(#"{"placed":["burette"],"done":["fill"],"inputs":{"drop-ml":0.05}}"#.utf8))
        #expect(legacy.inputs[LabBenchTitrationErrors.flowKey] == nil)
        let fresh = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        #expect(fresh.maximumFlow == 6)
    }

    private func catalog(_ version: Int) -> ReagentCatalog { ReagentCatalog(schemaVersion: version, reagents: [], products: []) }

    @Test func analysisSessionSnapshotsReagents() throws {
        let template = try #require(try AnalysisTemplateCatalog.load().templates.first)
        let snapped = try MeasurementSession.capturing(title: "a", template: template, content: nil, reagents: catalog(1))
        #expect(snapped.reagentData != nil && snapped.releaseID == nil)
        #expect(snapped.analysisSnapshot(templates: [template], reagents: catalog(2))?.1.schemaVersion == 1)
        let plain = try MeasurementSession.capturing(title: "b", template: template, content: nil)
        #expect(plain.reagentData == nil)
        #expect(plain.analysisSnapshot(templates: [template], reagents: catalog(2))?.1.schemaVersion == 2)
    }

    @Test func backfillAssignsOnlyThisProjectsMissingIDs() throws {
        let context = ModelContext(try container())
        func session(_ project: String?) -> MeasurementSession {
            let s = MeasurementSession(week: 1, title: "s"); s.projectID = project; s.syncID = nil; context.insert(s); return s
        }
        func run(_ project: String?) -> SimulationRun {
            let r = SimulationRun(week: 5, scenarioRaw: "x", conditionsData: Data(), errorsData: Data(), endpointML: 0, userReadingML: 0, recordedAt: .now)
            r.projectID = project; r.syncID = nil; context.insert(r); return r
        }
        let mine = (session("P"), run("P")), other = (session("Q"), run("Q")), base = (session(nil), run(nil))
        #expect(try SyncIDBackfill.run(projectID: "P", in: context) == 2)
        #expect(mine.0.syncID != nil && mine.1.syncID != nil)
        #expect(other.0.syncID == nil && other.1.syncID == nil && base.0.syncID == nil && base.1.syncID == nil)
        #expect(try SyncIDBackfill.run(projectID: "P", in: context) == 0)
    }
}
