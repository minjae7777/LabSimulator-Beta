import ChemCore
import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// F4-1: 실험대 모의 결과를 분석 세션으로 불러오기. 모의값은 simulated 로만 저장되고 실측·계산·보고서와 섞이지 않습니다.
@MainActor
struct SimulatedAnalysisImportTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// 사용자가 필수 단계를 모두 수행하고 완료를 기록한 것처럼 진행합니다(수량 기본값, 첫 선택지).
    @discardableResult
    private func complete(_ definition: LabBenchDefinition, container: ModelContainer, projectID: UUID?) -> LabBenchModel {
        let model = LabBenchModel(definition: definition, container: container, projectID: projectID, title: "t")
        model.placeAll()
        for step in definition.steps where !step.optional {
            switch step.control {
            case .quantity(let q): model.draftQuantity[q.key] = q.testValue(in: model.state)
            case .choice(let c): model.draftChoice[c.key] = c.options[0]
            case .dose: model.fillDrops(step)
            default: break
            }
            model.perform(step)
        }
        model.finish()
        return model
    }

    private func session(_ template: AnalysisTemplate, project: UUID?, in context: ModelContext) -> MeasurementSession {
        let session = MeasurementSession(week: template.week, title: "세션")
        session.projectID = project?.uuidString
        context.insert(session)
        return session
    }

    @Test func correspondenceMatchesTemplateKeysAndTypes() throws {
        for week in 8...13 {
            let definition = try #require(LabBenchDefinition.definition(week: week))
            let template = try AnalysisFixtures.template(week)
            let model = complete(definition, container: try container(), projectID: nil)
            #expect(model.state.recorded, "\(week)주차 완료")
            let values = definition.analysisValues(model.state)
            #expect(!values.isEmpty, "\(week)주차")
            for value in values {
                let input = try #require(template.inputs.first { $0.group == value.group && $0.key == value.key }, "\(week) \(value.group).\(value.key)")
                #expect((1...template.trialCount(in: value.group)).contains(value.trial), "\(week) \(value.key) 회차")
                #expect((input.valueType == .numeric) == (value.number != nil), "\(week) \(value.key) 유형")
                #expect(value.number != nil || value.text != nil)
                #expect(input.valueType == .numeric ? input.unit == value.unit : true)
                if input.valueType == .choice { #expect(input.choices?.contains(value.text ?? "") == true, "\(week) \(value.key) 선택지") }
            }
            // 같은 (그룹, 키, 회차)가 겹치지 않습니다.
            #expect(Set(values.map { "\($0.group).\($0.key).\($0.trial)" }).count == values.count)
        }
        for week in [2, 3, 5, 6, 7] {
            #expect(LabBenchDefinition.definition(week: week)?.analysisValues(.init()).isEmpty == true)
            #expect(LabBenchDefinition.definition(week: week)?.importsToAnalysis == false)
        }
    }

    @Test func valuesComeFromDefinitionCalculations() throws {
        let c = try container()
        let nine = complete(.kinetics, container: c, projectID: nil)
        let values9 = LabBenchDefinition.kinetics.analysisValues(nine.state)
        for (index, run) in KineticsModel.concentrationRuns.enumerated() {
            let time = try #require(values9.first { $0.group == "concentration" && $0.key == "time" && $0.trial == index + 1 })
            #expect(time.number == (try KineticsModel.time(run)))
        }
        for (index, celsius) in KineticsModel.temperatures.enumerated() {
            let time = try #require(values9.first { $0.group == "temperature" && $0.key == "time" && $0.trial == index + 1 })
            #expect(time.number == (try KineticsModel.time(celsius: celsius)))
        }
        let ten = LabBenchDefinition.calorimetry.analysisValues(complete(.calorimetry, container: try container(), projectID: nil).state)
        let r = try CalorimetryModel.run()
        #expect(ten.first { $0.key == "maxTemp" }?.number == r.peak && ten.first { $0.key == "finalTemp" }?.number == r.mix)
        let thirteen = complete(.gasLaw, container: try container(), projectID: nil)
        let reading = try GasLawModel.readingML(massGrams: 0.040, celsius: 22, mmHg: 760, late: false)
        #expect(LabBenchDefinition.gasLaw.analysisValues(thirteen.state).first { $0.key == "gasVolume" }?.number == reading)
        let twelve = LabBenchDefinition.metalReactivity.analysisValues(complete(.metalReactivity, container: try container(), projectID: nil).state)
        #expect(twelve.filter { $0.key == "reaction" }.count == 7)
        #expect(twelve.first { $0.key == "reaction" && $0.trial == 3 }?.text == "반응함") // 반응 여부는 사용자가 기록한 값(여기서는 첫 선택지)이며 모델 계산(Cu – ZnSO₄는 반응 안 함)이 아닙니다
    }

    @Test func weekEightTubeTextMatchesBenchObservations() throws {
        let model = complete(.equilibrium, container: try container(), projectID: nil)
        let rows = LabBenchDefinition.equilibrium.observe(model.state)
        // 분석으로 보내는 색·침전은 실험대의 관찰 문구(예시 기록 표)와 같은 문구입니다. 표에는 침전 없음이 "없음"으로 적힙니다.
        for tube in EquilibriumAnalysis.tubes {
            let precipitate = tube.precipitate == "없음" ? "침전 없음" : tube.precipitate
            #expect(rows.first { $0.id == tube.id }?.text == "\(tube.color) · \(precipitate)", "\(tube.id)")
        }
        // 추정 색 모델(코발트 방울 수 보간)은 추정으로 표시됩니다.
        let values = LabBenchDefinition.equilibrium.analysisValues(model.state)
        #expect(values.filter { $0.key == "cobaltColor" && $0.trial >= 2 }.allSatisfy { $0.estimated })
        #expect(values.filter { $0.key == "color" || $0.key == "temperatureColor" }.allSatisfy { !$0.estimated })
    }

    @Test func importIsSimulatedOnlyAndLeavesMeasuredResultsAndReportsAlone() throws {
        let container = try container()
        let context = ModelContext(container)
        let project = UUID()
        complete(.kinetics, container: container, projectID: project)
        let template = try AnalysisFixtures.template(9)
        let session = session(template, project: project, in: context)
        let measured = try AnalysisFixtures.records([("concentration", "time", ["20", "40"]), ("concentration", "thiosulfate", ["0.1", "0.05"])], for: template)
        for record in measured { record.session = session; context.insert(record) }
        try context.save()
        let before = try AnalysisFixtures.result(template, session.measurements ?? [])

        let count = try SimulatedAnalysisImport.load(into: session, template: template, in: context)
        #expect(count > 0)
        let all = session.measurements ?? []
        let simulated = all.filter { $0.kind == .simulated }
        #expect(simulated.count == count && all.filter { $0.kind == .measured }.count == measured.count)
        #expect(simulated.allSatisfy { $0.note == SimulatedAnalysisImport.note && $0.kindRaw == "simulated" })
        // 실측 값 불변
        #expect(Set(all.filter { $0.kind == .measured }.map(\.id)) == Set(measured.map(\.id)))
        #expect(all.filter { $0.kind == .measured }.allSatisfy { $0.rawText == "20" || $0.rawText == "40" || $0.rawText == "0.1" || $0.rawText == "0.05" })
        // 계산·통계·보고서에는 나타나지 않음
        let after = try AnalysisFixtures.result(template, all)
        #expect(Set(after.calculated.keys) == Set(before.calculated.keys) && Set(after.readings.keys) == Set(before.readings.keys))
        #expect(ReportBuilder.values(from: all).count == measured.count)
        for spec in template.tables {
            #expect(after.reportTable(spec, number: 1, combinedStats: false).plainText
                    == before.reportTable(spec, number: 1, combinedStats: false).plainText)
        }
        #expect(after.calculationText == before.calculationText)
        #expect(after.regressions.first?.reason != nil)
        // 표시 구획에는 모의 값이 나옴
        #expect(!SimulatedAnalysisImport.rows(in: session, template: template).isEmpty)
        #expect(SimulatedAnalysisImport.rows(in: session, template: template).contains { $0.heading.hasPrefix("반응시간") })
    }

    @Test func reloadReplacesOnlySimulatedAndClearRemovesThem() throws {
        let container = try container()
        let context = ModelContext(container)
        complete(.calorimetry, container: container, projectID: nil)
        let template = try AnalysisFixtures.template(10)
        let session = session(template, project: nil, in: context)
        let measured = try AnalysisFixtures.records([("calibration", "coldMass", ["50"])], for: template)
        for record in measured { record.session = session; context.insert(record) }
        let first = try SimulatedAnalysisImport.load(into: session, template: template, in: context)
        let second = try SimulatedAnalysisImport.load(into: session, template: template, in: context)
        #expect(first == second && (session.measurements ?? []).count == first + 1)
        try SimulatedAnalysisImport.clear(session: session, in: context)
        #expect((session.measurements ?? []).map(\.id) == measured.map(\.id) && measured[0].rawText == "50")
    }

    @Test func projectAndWeekMustMatchExactly() throws {
        let container = try container()
        let context = ModelContext(container)
        let owner = UUID(), other = UUID()
        complete(.gasLaw, container: container, projectID: owner)
        let template = try AnalysisFixtures.template(13)
        // 다른 프로젝트·기본 제공 세션은 불러오지 않습니다.
        for project in [other, nil] as [UUID?] {
            let session = session(template, project: project, in: context)
            #expect(throws: SimulatedAnalysisImport.Failure.noRun) { try SimulatedAnalysisImport.load(into: session, template: template, in: context) }
            #expect((session.measurements ?? []).isEmpty)
        }
        // 다른 주차의 템플릿으로는 불러오지 않습니다.
        let wrongWeek = MeasurementSession(week: 12, title: "x")
        wrongWeek.projectID = owner.uuidString
        context.insert(wrongWeek)
        #expect(throws: SimulatedAnalysisImport.Failure.unsupported) { try SimulatedAnalysisImport.load(into: wrongWeek, template: template, in: context) }
        // 완료 기록이 없는 주차는 안내만.
        let tenTemplate = try AnalysisFixtures.template(10)
        let noRun = session(tenTemplate, project: owner, in: context)
        #expect(throws: SimulatedAnalysisImport.Failure.noRun) { try SimulatedAnalysisImport.load(into: noRun, template: tenTemplate, in: context) }
        // 같은 프로젝트·주차면 불러옵니다. 기본 제공 실험은 projectID nil 끼리.
        #expect(try SimulatedAnalysisImport.load(into: session(template, project: owner, in: context), template: template, in: context) > 0)
        complete(.gasLaw, container: container, projectID: nil)
        #expect(try SimulatedAnalysisImport.load(into: session(template, project: nil, in: context), template: template, in: context) > 0)
    }

    @Test func weekEightVersionOneSessionIsNotConvertedOrOverwritten() throws {
        let container = try container()
        let context = ModelContext(container)
        complete(.equilibrium, container: container, projectID: nil)
        let current = try AnalysisFixtures.template(8)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
        json["version"] = 1
        let old = try JSONDecoder().decode(AnalysisTemplate.self, from: JSONSerialization.data(withJSONObject: json))
        let session = session(old, project: nil, in: context)
        #expect(throws: SimulatedAnalysisImport.Failure.unsupported) { try SimulatedAnalysisImport.load(into: session, template: old, in: context) }
        #expect((session.measurements ?? []).isEmpty)
        // 최신 템플릿이면 불러옵니다.
        #expect(try SimulatedAnalysisImport.load(into: self.session(current, project: nil, in: context), template: current, in: context) > 0)
    }

    @Test func simulatedMeasurementKeepsSyncPayloadShape() throws {
        let container = try container()
        let context = ModelContext(container)
        complete(.kinetics, container: container, projectID: nil)
        let template = try AnalysisFixtures.template(9)
        let session = session(template, project: nil, in: context)
        let measured = try AnalysisFixtures.records([("concentration", "time", ["20"])], for: template)[0]
        measured.session = session
        context.insert(measured)
        try SimulatedAnalysisImport.load(into: session, template: template, in: context)
        let simulated = try #require((session.measurements ?? []).first { $0.kind == .simulated })
        func body(_ m: LabSimulator.Measurement) throws -> [String: Any] {
            let data = try #require(try SyncRecord.measurement(m).body)
            let object = try JSONSerialization.jsonObject(with: data)
            return try #require(object as? [String: Any])
        }
        let a = try body(measured), b = try body(simulated)
        #expect(Set(a.keys) == Set(b.keys) && b["kind"] as? String == "simulated" && a["kind"] as? String == "measured")
    }

    /// F3-3: 8주차 예시 절차와 실험대 정의의 일치. 예시 기록에서 나온 값(HCl 약 5~6 mL 등)은 절차에 섞지 않습니다.
    @Test func weekEightFollowsHandoutProcedure() throws {
        let definition = LabBenchDefinition.equilibrium
        func step(_ id: String) throws -> LabBenchStep { try #require(definition.steps.first { $0.id == id }) }
        #expect(try step("e1-fe").title.contains("5방울") && step("e1-kscn").title.contains("5방울"))
        #expect(try step("e1-ag").title.contains("3~5방울"))
        // 방울 단위 적가로 바뀐 뒤에도 3 이상 5 이하의 방울 수만 기록할 수 있습니다(같은 key e1-ag-drops).
        if case .dose(let d) = try step("e1-ag").control {
            #expect(d.key == "e1-ag-drops" && d.maximum == 5 && d.amount == 1)
            var s = LabBenchState.start(definition, isProject: false, stored: nil)
            s.done = definition.steps.prefix { $0.id != "e1-ag" }.map(\.id)
            for n in 1...2 { s = try definition.addDose("e1-ag", in: s).get(); #expect(n < 3 && d.ready?(s) != nil) }
            s = try definition.addDose("e1-ag", in: s).get()
            #expect(d.ready?(s) == nil)
        } else { Issue.record("AgNO₃ 방울 적가") }
        #expect(try step("prep-mix").detail.contains("50 mL") && step("prep-split").title.contains("5개") && step("prep-split").title.contains("5 mL"))
        #expect(try step("e2-co").title.contains("3 mL") && step("e3-make").title.contains("9 mL") && step("e3-split").title.contains("3 mL"))
        #expect(try step("e3-warm").title.contains("70~80") && step("e3-warm").title.contains("3~5분") && step("e3-ice").title.contains("3~5분"))
        #expect(try step("e2-ag").optional && step("e3-fescn").optional)
        #expect(definition.steps.contains { $0.id == "e3-swap" } && definition.basis == .handout && !definition.estimated)
        // 실제 수행(HCl 약 5~6 mL, 증류수 약 50방울, 온수조 약 1분)은 절차 문구에 들어가지 않습니다.
        #expect(!definition.steps.contains { $0.title.contains("5~6 mL") || $0.title.contains("50방울") || $0.title.contains("약 1분") })
        let template = try AnalysisFixtures.template(8)
        #expect(template.status == .draft && template.groups.map { $0.trials } == [5, 4, 6])
    }
}
