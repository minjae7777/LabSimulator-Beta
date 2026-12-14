import ChemCore
import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// F2b-1: 뷰렛 유량·재충전·상태 저장과 5·7주차 복원 기능(조건 조절, 오차 크기, 오차 비교)을 구형 엔진과 대조합니다.
@MainActor
struct LabBenchBuretteTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1000)

    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// 화면의 수행 버튼과 같은 경로(LabBenchModel.perform)로 last 단계까지(포함) 수행합니다. 적가 단계는 큰 단위로 doseDrops번 누릅니다.
    private func drive(_ model: LabBenchModel, through last: String, quantities: [String: Double] = [:], doseDrops: Int = 1) {
        for step in model.definition.steps where !step.optional {
            switch step.control {
            case .perform: break
            case .dose(let dose):
                if dose.burette == nil { model.fillDrops(step) } else { for _ in 0..<doseDrops { model.addDose(step, big: true) } }
            case .quantity(let q): model.draftQuantity[q.key] = quantities[q.key] ?? q.defaultValue
            case .choice(let c): model.draftChoice[c.key] = c.options[0]
            }
            model.perform(step)
            if step.id == last { return }
        }
    }

    /// 5주차 첫 적가 단계 직전까지 진행한 모델과 그 적가 단계.
    private func readyToDose(quantities: [String: Double] = [:]) throws -> (LabBenchModel, LabBenchStep, ModelContainer) {
        let container = try container()
        let d = LabBenchDefinition.indicatorTitration
        let model = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        drive(model, through: "p-initial", quantities: quantities)
        let step = try #require(d.steps.first { $0.id == "p-dose" })
        #expect(model.currentStep?.id == "p-dose")
        return (model, step, container)
    }

    // MARK: 유량

    @Test func flowMatchesBuretteFlow() throws {
        let (model, step, _) = try readyToDose()
        model.setRate(step, 2, at: t0)
        #expect(model.flowRunning && model.state.inputs["p-vol"] == nil)           // 흐르는 동안은 저장하지 않습니다
        #expect(model.liveState(at: t0.addingTimeInterval(1.5)).inputs["p-vol"] == 3)
        model.settle(at: t0.addingTimeInterval(3))
        var reference = BuretteFlow()
        reference.setRate(2, at: t0, limit: 25)
        reference.setRate(0, at: t0.addingTimeInterval(3), limit: 25)
        #expect(model.state.inputs["p-vol"] == reference.totalVolume(at: t0.addingTimeInterval(60), capacity: 25) && !model.flowRunning)
        #expect(model.state.inputs["p-vol"] == 6)
        // 다시 열면 이어서 흐르고, 유량 0일 때 시간은 누적에 영향이 없습니다.
        model.setRate(step, 1, at: t0.addingTimeInterval(60))
        model.settle(at: t0.addingTimeInterval(62))
        reference.setRate(1, at: t0.addingTimeInterval(60), limit: 25)
        #expect(model.state.inputs["p-vol"] == 8 && reference.totalVolume(at: t0.addingTimeInterval(62), capacity: 25) == 8)
        // 최대 유량은 설정(기본 4 mL/s)을 넘지 않습니다.
        model.setRate(step, 100, at: t0.addingTimeInterval(70))
        #expect(model.flowRate == model.maximumFlow)
        model.pauseFlow()
        #expect(!model.flowRunning)
    }

    @Test func autoStopsAtCapacityAndFlowIsNotCompletionByItself() throws {
        let (model, step, _) = try readyToDose()
        model.setRate(step, 4, at: t0)
        model.tick(at: t0.addingTimeInterval(3))
        #expect(model.flowRunning)                                                // 12 mL: 아직 흐름
        model.tick(at: t0.addingTimeInterval(10))                                 // 40 mL → 25 mL에서 자동 정지
        #expect(!model.flowRunning && model.state.inputs["p-vol"] == 25 && !model.state.done.contains("p-dose"))
        model.setRate(step, 1, at: t0.addingTimeInterval(11))
        #expect(!model.flowRunning && model.toast != nil)
        // 조작 없이는 종말점을 기록할 수 없습니다.
        let (fresh, freshStep, _) = try readyToDose()
        fresh.perform(freshStep)
        #expect(!fresh.state.done.contains("p-dose"))
    }

    // MARK: 재충전

    @Test func refillRules() throws {
        let (model, step, _) = try readyToDose()
        let d = model.definition
        // 용량에 닿기 전에는 재충전할 수 없습니다.
        model.refill(step, firstReading: 10)
        #expect(model.state.refills.isEmpty)
        model.setRate(step, 4, at: t0); model.tick(at: t0.addingTimeInterval(10))
        #expect(model.state.inputs["p-vol"] == 25)
        // 첫 구간 최종 눈금을 읽어 입력해야 합니다(없거나 범위를 벗어나면 거부).
        model.refill(step, firstReading: nil)
        model.refill(step, firstReading: 26)
        #expect(model.state.refills.isEmpty)
        model.refill(step, firstReading: 25.0)
        #expect(model.state.refills["p-vol"] == 25 && model.state.inputs["p-vol"] == 25)
        // 재충전 직후(두 번째 구간 0 mL)에는 종말점을 기록하지 않습니다. 1회 한정입니다.
        model.perform(step)
        #expect(!model.state.done.contains("p-dose"))
        model.refill(step, firstReading: 25)
        #expect(model.state.refills.count == 1)
        // 두 구간을 합산합니다: 25 + 7.5.
        model.addDose(step, big: true)
        for _ in 0..<6 { model.addDose(step, big: true) }
        model.setRate(step, 0.5, at: t0.addingTimeInterval(20)); model.settle(at: t0.addingTimeInterval(21))
        #expect(model.state.inputs["p-vol"] == 32.5)
        let burette = try #require(LabBenchBurette(step, in: model.state))
        #expect(burette.segment(model.state) == 7.5 && burette.flow(model.state).totalVolume(at: t0, capacity: 25) == 32.5)
        model.perform(step)
        #expect(model.state.done.contains("p-dose"))
        model.perform(try #require(d.steps.first { $0.id == "p-final" }))
        let final = try #require(d.observe(model.state).first { $0.id == "p-final" }?.text)
        #expect(final.contains("32.50 mL") && final.contains("첫 구간 25.00 mL + 두 번째 구간 7.50 mL"))
        // 7주차는 구형처럼 재충전이 없습니다.
        let redoxStep = try #require(LabBenchDefinition.redox.steps.first { $0.id == "s-dose" })
        let redox = try #require(LabBenchBurette(redoxStep, in: LabBenchState()))
        var full = LabBenchState()
        full.inputs["s-vol"] = 50
        if case .success = redox.refill(firstReading: 50, in: full) { Issue.record("7주차는 재충전하지 않습니다") }
        #expect(!redox.refillable)
    }

    @Test func flowAndRefillAreSavedAndRestored() throws {
        let (model, step, container) = try readyToDose()
        model.setRate(step, 4, at: t0); model.tick(at: t0.addingTimeInterval(10))
        model.refill(step, firstReading: 24.95)
        model.addDose(step)
        let drop = model.dropML
        let reopened = LabBenchModel(definition: model.definition, container: container, projectID: nil, title: "t")
        #expect(reopened.state.inputs["p-vol"] == 25 + drop && reopened.state.refills["p-vol"] == 24.95)
        #expect(reopened.state.inputs[LabBenchTitrationErrors.dropKey] == drop && !reopened.flowRunning)
        // 이전 형식 저장본(refills 필드 없음)은 그대로 열리고, 비어 있으면 새 필드를 쓰지 않습니다.
        let legacy = try JSONDecoder().decode(LabBenchState.self, from: Data(#"{"placed":["burette"],"done":["fill"],"inputs":{"p-vol":3}}"#.utf8))
        #expect(legacy.refills.isEmpty && legacy.inputs["p-vol"] == 3)
        #expect(!String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self).contains("refills"))
        let roundTrip = try JSONDecoder().decode(LabBenchState.self, from: JSONEncoder().encode(reopened.state))
        #expect(roundTrip == reopened.state)
        // 비우기는 재충전도 되돌립니다. 절차를 다시 시작하면 적가 상태가 사라집니다.
        reopened.clearDose(step)
        #expect(reopened.state.inputs["p-vol"] == nil && reopened.state.refills.isEmpty)
    }

    // MARK: 5주차 조건·오차

    @Test func conditionsDriveCurveAndEquivalence() throws {
        // 기본 조건은 기존 값(당량점 20 mL)을 유지합니다.
        let base = LabBenchState()
        #expect(IndicatorBench.conditions(base) == SimulationScenario.indicatorComparison.defaultConditions)
        let defaultCurve = try #require(IndicatorBench.defaultCurve)
        #expect(IndicatorBench.curve(base)?.equivalenceML == defaultCurve.equivalenceML && abs(defaultCurve.equivalenceML - 20) < 1e-9)
        // 조건을 바꾸면 TitrationCurve 직접 호출과 일치합니다(시료 15 mL, 0.10 M, NaOH 0.200 M, 50 mL 뷰렛).
        let (model, _, _) = try readyToDose(quantities: ["c-sample": 15, "c-acid": 0.10, "c-base": 0.200, "c-capacity": 50])
        let conditions = IndicatorBench.conditions(model.state)
        #expect(conditions.sampleML == 15 && conditions.acidMolarity == 0.10 && conditions.baseMolarity == 0.200 && conditions.buretteCapacity == .large)
        let acid = try #require(LabBenchDefinition.catalogReagent("acetic-acid"))
        let direct = try TitrationCurve(acidMoles: 0.10 * 15 / 1000, sampleML: 15, baseMolarity: 0.200, pKa: try #require(acid.pKa?.value), maximumML: 100)
        let curve = try #require(IndicatorBench.curve(model.state))
        #expect(curve.equivalenceML == direct.equivalenceML && abs(curve.equivalenceML - 7.5) < 1e-9 && curve.pH(at: 7.5) == direct.pH(at: 7.5))
        #expect(IndicatorBench.capacity(model.state) == 50)
        // 종말 부피와 변색: 7.5 mL 부근에서 페놀프탈레인 변색, 용기 표시도 같은 곡선을 씁니다.
        let vessel = try #require(model.displayVessels.first { $0.id == "flask" })
        #expect(vessel.label.contains(IndicatorBench.phText(curve.pH(at: 0))))
        // 조건은 수행 전에 범위 밖이면 거부됩니다.
        let fresh = LabBenchModel(definition: .indicatorTitration, container: try container(), projectID: nil, title: "t")
        let step = try #require(fresh.definition.steps.first { $0.id == "c-sample" })
        fresh.draftQuantity["c-sample"] = 25
        fresh.perform(step)
        #expect(!fresh.state.done.contains("c-sample"))
        // 적가를 시작한 뒤에는 조건 단계가 이미 수행되어 고칠 수 없습니다.
        #expect(model.definition.perform("c-sample", input: .quantity(12), in: model.state) == .failure(.alreadyDone))
    }

    @Test func errorSizesMatchComparison() throws {
        var e = TitrationErrors()
        e.extraDrops = 7
        e.parallaxML = -0.35
        e.bubbleML = 0.4
        let (model, step, _) = try readyToDose()
        model.setErrors(e)
        #expect(LabBenchTitrationErrors.errors(model.state) == e)
        #expect(model.state.inputs[LabBenchTitrationErrors.dropKey] == model.dropML)
        // 범위 밖 시차·초과는 구형 컨트롤처럼 클램프된 값만 읽힙니다(초과 20방울).
        var big = e
        big.extraDrops = 99
        model.setErrors(big)
        #expect(LabBenchTitrationErrors.errors(model.state).extraDrops == 20)
        model.setErrors(e)
        // 끝까지 진행해 비교 값이 SimulationComparison과 일치하는지 확인합니다.
        model.addDose(step, big: true)
        drive(model, through: "compare", doseDrops: 20)
        let conditions = IndicatorBench.conditions(model.state)
        let mass = try #require(LabBenchDefinition.catalogReagent("acetic-acid")?.molarMass?.value)
        let v = IndicatorBench.volume("p", model.state)
        let applied = try SimulationComparison(scenario: .indicatorComparison, conditions: conditions, molarMass: mass, errors: e,
                                               endpointML: v, dropML: model.dropML)
        let compare = try #require(model.definition.observe(model.state).first { $0.id == "compare" }?.text)
        #expect(compare.contains("\(LabBenchDefinition.fixed(applied.apparentMolarity, 4)) M") && compare.contains("\(LabBenchDefinition.fixed(applied.volumes.readML, 2))"))
        #expect(abs(applied.volumes.readML - (v + 7 * model.dropML + 0.4 - 0.35)) < 1e-9)
    }

    // MARK: 7주차

    @Test func redoxCompareMatchesEngine() throws {
        let d = LabBenchDefinition.redox
        let container = try container()
        let model = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        var e = TitrationErrors()
        e.extraDrops = 3
        e.parallaxML = 0.2
        e.bubbleML = 0.1
        drive(model, through: "s-fill", quantities: ["kmno4-actual": 0.0200, "s-mass": 0.166])
        // 적가 조작: 큰 단위 24번 + 한 방울 16번 = 24.80 mL (연습용 적가량)
        let dose = try #require(d.steps.first { $0.id == "s-dose" })
        for _ in 0..<24 { model.addDose(dose, big: true) }
        for _ in 0..<16 { model.addDose(dose) }
        #expect(abs((model.state.inputs["s-vol"] ?? 0) - (24 + 16 * model.dropML)) < 1e-9)
        model.setErrors(e)
        let ideal = try #require(RedoxBench.outcome(.standardization, model.state, readML: 24.80))
        #expect(LabBenchDefinition.fixed(ideal.molarity, 5) == "0.01998")
        let volumes = try e.volumes(at: 24.80, dropML: model.dropML)
        let applied = try #require(RedoxBench.outcome(.standardization, model.state, readML: volumes.readML))
        let direct = try AnalysisFormula.redoxStandardization.evaluate([0.166, 134.00, volumes.readML, 0.4])
        #expect(abs(applied.molarity - direct) < 1e-12 && applied.molarity < ideal.molarity)
        #expect(model.state.refills.isEmpty && !model.flowRunning)
    }
}
