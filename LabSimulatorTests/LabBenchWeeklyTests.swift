import ChemCore
import Foundation
import SwiftData
import Testing
@testable import LabSimulator

@MainActor
struct LabBenchWeeklyTests {
    private let all: [LabBenchDefinition] = (9...13).map { LabBenchDefinition.definition(week: $0)! }

    private func full(_ definition: LabBenchDefinition) -> LabBenchState {
        .start(definition, isProject: false, stored: nil)
    }

    /// 사용자가 단계를 순서대로 직접 수행한 것처럼 진행합니다. overrides로 수량·선택을 바꿉니다.
    private func advance(_ definition: LabBenchDefinition, through last: String? = nil, optional: Bool = false,
                         quantities: [String: Double] = [:], choices: [String: String] = [:]) throws -> LabBenchState {
        var state = full(definition)
        for step in definition.steps where optional || !step.optional {
            let input: LabBenchInput = switch step.control {
            case .perform, .dose: .none
            case .quantity(let q): .quantity(quantities[q.key] ?? q.testValue(in: state))
            case .choice(let c): .choice(choices[c.key] ?? c.options[0])
            }
            state = try definition.fillingDrops(step, in: state)
            state = try definition.perform(step.id, input: input, in: state).get()
            if step.id == last { break }
        }
        return state
    }

    private func text(_ definition: LabBenchDefinition, _ state: LabBenchState, _ id: String) -> String? {
        definition.observe(state).first { $0.id == id }?.text
    }

    // MARK: 공통

    @Test func registeredAndEstimated() throws {
        let experiments = try CatalogLoader.experiments(in: Bundle(for: CatalogBundleAnchor.self)).experiments
        let scenarios = [9: "kinetics-thiosulfate", 10: "calorimetry-neutralization", 11: "recrystallization",
                         12: "metal-reactivity", 13: "gas-law-hydrogen"]
        for definition in all {
            #expect(definition.estimated && definition.basis == .lecture)
            #expect(definition.basisDetail == "일반 화학 실험 원리에 따른 예시 구성")
            #expect(definition.scenarioRaw == scenarios[definition.week])
            #expect(try #require(experiments.first { $0.week == definition.week }).engineImplemented)
            #expect(try #require(experiments.first { $0.week == definition.week }).reagentIds.isEmpty)
            #expect(definition.items.allSatisfy { $0.source == .lecture || $0.source == .appDefault })
            // 조작 없이는 완료되지 않고, 한 단계만으로도 완료되지 않습니다.
            #expect(!definition.isComplete(full(definition)) && definition.observe(full(definition)).isEmpty)
            let state = try advance(definition, optional: true)
            #expect(definition.isComplete(state) && definition.current(state) == nil)
            #expect(definition.steps.filter { !$0.optional }.map(\.id) == state.done.filter { id in definition.steps.first { $0.id == id }?.optional == false })
            // 모든 관찰에 추정 표기가 붙습니다(문헌값만으로 정해지는 12주차 반응 여부 표 제외).
            #expect(definition.observe(state).filter { !$0.estimated }.map(\.id).allSatisfy { definition.week == 12 && $0 == "table" })
            #expect(definition.vessels(state).allSatisfy { $0.estimated })
        }
        #expect(LabBenchDefinition.definition(week: 1) == nil && LabBenchDefinition.definition(week: 14) == nil)
    }

    @Test func startPanelsOpenOnlyWhatIsNeeded() throws {
        // 모두 놓인 채 시작하면 절차 창만, 놓이지 않은 항목이 있으면 보관함도 엽니다.
        let container = try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self,
                                           SimulationRun.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let definition = all[0]
        #expect(LabBenchModel(definition: definition, container: container, projectID: nil, title: "실험대").openWindows == [.steps])
        let project = LabBenchModel(definition: definition, container: container, projectID: UUID(), title: "실험대")
        #expect(Set(project.openWindows) == [.steps, .cabinet])
    }

    // MARK: 9주차

    @Test func kinetics() throws {
        let d = LabBenchDefinition.kinetics
        #expect(d.steps.count == 13 && d.items.filter { $0.source == .lecture }.map(\.id) == ["na2s2o3", "hcl"])
        let state = try advance(d, through: "judge-hcl")
        // 반응시간은 모델 값이고, 사용자가 멈춘 판독이 있으면 그 뒤에 나란히 붙습니다.
        #expect(text(d, state, "c1")?.hasPrefix("반응시간 40.0 s") == true && text(d, state, "c2")?.hasPrefix("반응시간 20.0 s") == true)
        #expect(text(d, state, "c3")?.hasPrefix("반응시간 80.0 s") == true && text(d, state, "c4")?.hasPrefix("반응시간 40.0 s") == true)
        #expect(d.steps.first { $0.id == "judge-s2o3" }?.reference == "1" && d.steps.first { $0.id == "judge-hcl" }?.reference == "0")
        let runs = KineticsModel.concentrationRuns
        #expect(abs(try KineticsModel.order(runs[0], runs[1], acid: false) - 1) < 1e-9)
        #expect(abs(try KineticsModel.order(runs[0], runs[4], acid: true)) < 1e-9)
        #expect(d.steps.first { $0.id == "judge-temp" }?.reference == "짧아진다")
        let fit = try advance(d, through: "k-fit")
        let result = try KineticsModel.arrhenius()
        #expect(abs(result.activationKJ - 50) < 1e-6 && abs(result.fit.rSquared - 1) < 1e-12)
        #expect(text(d, fit, "k-fit")?.contains("Ea = 50.0 kJ/mol") == true)
        #expect(text(d, fit, "t25")?.hasPrefix("반응시간 40.0 s") == true && text(d, fit, "k-table")?.components(separatedBy: "\n").count == 4)
        #expect(d.observe(fit).allSatisfy { $0.estimated } && d.observe(fit).filter(\.computed).map(\.id) == ["k-table", "k-fit"])
    }

    // MARK: 10주차

    @Test func calorimetry() throws {
        let d = LabBenchDefinition.calorimetry
        #expect(d.steps.count == 14 && d.item("calorimeter")?.source == .lecture && d.item("thermometer")?.source == .appDefault)
        let r = try CalorimetryModel.run()
        #expect(r.cold == 20.0 && r.hot == 60.0 && r.mix == 39.1 && r.start == 20.0 && r.peak == 26.5)
        // 혼합 평형 온도의 0.1 ℃ 분해능(±0.05 ℃)이 Ccal 에 주는 오차는 약 ±1.2 J/℃ 입니다.
        #expect(abs(r.ccal - 20) <= 1.2)
        // 최고 온도 ±0.05 ℃ 는 ΔH 를 ±0.5 kJ/mol 정도, Ccal 오차까지 더하면 ±1 kJ/mol 안에서 흔듭니다.
        #expect(abs(r.enthalpy - (-57.3)) <= 1.0 && r.differencePercent < 2)
        let state = try advance(d)
        #expect(text(d, state, "mix-read") == "39.1 ℃" && text(d, state, "peak-read") == "26.5 ℃")
        // 온도는 사용자가 읽어 기록한 값이며, 계기가 보여 주는 값과 다르면 기록되지 않습니다.
        let cold = try #require(d.steps.first { $0.id == "cold-read" })
        guard case .quantity(let q) = cold.control else { Issue.record("판독 단계가 아님"); return }
        let before = try advance(d, through: "cold-fill")
        #expect(q.reading?(before) == 20.0 && q.defaultValue != 20.0)
        #expect(d.perform("cold-read", input: .quantity(q.defaultValue), in: before) == .failure(.notReady("계기가 보여 주는 값과 다릅니다. 표시를 다시 읽으세요")))
        #expect(d.perform("cold-read", input: .quantity(20.1), in: before) == .failure(.notReady("계기가 보여 주는 값과 다릅니다. 표시를 다시 읽으세요")))
        #expect(try d.perform("cold-read", input: .quantity(20.0), in: before).get().inputs["cold-temp"] == 20.0)
        // 기록한 온도로 계산합니다(0.1 ℃ 틀리게 읽었다면 막히므로 이 경로는 정확한 읽기만 통과).
        let calc = try CalorimetryModel.calc(try #require(CalorimetryModel.readings(state)))
        #expect(abs(calc.enthalpy - r.enthalpy) < 1e-9)
        #expect(text(d, state, "compare")?.contains("−57.3 kJ/mol") == true)
        #expect(d.steps.first { $0.id == "judge" }?.reference == "발열")
        #expect(d.observe(state).allSatisfy { $0.estimated })
    }

    // MARK: 개편 전 저장본

    /// 10주차의 옛 단계 id(cold)가 완료 목록에 있는 저장본은 값이 어느 새 단계에 해당하는지 알 수 없어, 값을 지어내지 않고 절차를 다시 시작합니다.
    @Test func savedStateWithRetiredStepRestartsProcedureButKeepsBench() throws {
        let d = LabBenchDefinition.calorimetry
        let container = try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        var old = full(d)
        old.done = ["cold", "hot"]          // 개편 전 id
        old.inputs = ["leftover": 1]
        try LabBenchRecords(container: container).save(JSONEncoder().encode(old), week: 10, projectID: nil, title: "t")
        let model = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        #expect(model.state.done.isEmpty && model.state.inputs.isEmpty && model.state.placed == old.placed && model.state.positions != nil)
        #expect(model.toast?.text.contains("다시 시작") == true)
        // 현재 정의의 id만 있는 저장본은 그대로 열립니다.
        var current = full(d)
        current.done = ["cold-fill"]
        try LabBenchRecords(container: container).save(JSONEncoder().encode(current), week: 10, projectID: nil, title: "t")
        #expect(LabBenchModel(definition: d, container: container, projectID: nil, title: "t").state.done == ["cold-fill"])
    }

    // MARK: 11주차

    @Test func recrystallization() throws {
        let d = LabBenchDefinition.recrystallization
        #expect(d.steps.count == 9 && abs(RecrystallizationModel.minimumML - 9.5) < 1e-12)
        let slow = try advance(d, optional: true, quantities: ["volume": 10], choices: ["cooling": RecrystallizationModel.slow])
        #expect(text(d, slow, "dissolve") == "완전히 녹음" && text(d, slow, "dry") == "1.70 g")
        #expect(text(d, slow, "yield") == "85.0 %" && text(d, slow, "melt") == "좁은 범위(1~2 ℃)에서 녹음")
        #expect(text(d, slow, "purity-ref") == "순도가 높다")
        #expect(text(d, slow, "notice")?.contains("가상의 용해도 값으로 경향만 보여 줍니다") == true)
        let fast = try advance(d, quantities: ["volume": 10], choices: ["cooling": RecrystallizationModel.fast])
        #expect(text(d, fast, "dry") == "1.80 g" && text(d, fast, "yield") == "90.0 %")
        #expect(text(d, fast, "melt") == "범위가 넓어지고 낮아짐" && text(d, fast, "purity-ref") == "불순물이 섞였다")
        let small = try advance(d, optional: true, quantities: ["volume": 5], choices: ["cooling": RecrystallizationModel.slow])
        #expect(text(d, small, "dissolve")?.hasPrefix("완전히 녹지 않음") == true && text(d, small, "dry") == "0.90 g")
        #expect(text(d, small, "yield") == "45.0 %" && text(d, small, "hotfilter")?.contains("손실") == true)
        #expect(d.items.filter { $0.source == .lecture }.map(\.id) == ["funnel", "filter", "vacuum", "icebath", "oilbath"])
        let cooling = try #require(d.steps.first { $0.id == "cool" })
        if case .choice(let choice) = cooling.control { #expect(!choice.judgment) } else { Issue.record("선택지가 아님") }
    }

    // MARK: 12주차

    @Test func metalReactivity() throws {
        let d = LabBenchDefinition.metalReactivity
        #expect(d.steps.count == 18)
        let reacts = Dictionary(uniqueKeysWithValues: MetalReactivityModel.combos.map { ($0.id, MetalReactivityModel.reacts($0)) })
        #expect(reacts == ["zn-cuso4": true, "zn-agno3": true, "cu-znso4": false, "cu-agno3": true,
                           "mg-znso4": true, "mg-cuso4": true, "mg-agno3": true])
        #expect(d.steps.first { $0.id == "judge-order" }?.reference == "Mg > Zn > Cu > Ag")
        let state = try advance(d, through: "mg-agno3", choices: ["cu-znso4-judge": "반응 안 함"])
        #expect(text(d, state, "zn-cuso4") == "반응함 · 금속 표면에 붉은 갈색 구리 석출 · 파란색이 옅어짐")
        #expect(text(d, state, "cu-agno3") == "반응함 · 금속 표면에 은회색 은 석출 · 용액이 푸른빛을 띰")
        #expect(text(d, state, "cu-znso4") == "반응 안 함 · 변화 없음")
        let table = try #require(text(d, state, "table"))
        #expect(table.contains("Cu – ZnSO₄ · 내 기록 반응 안 함 · 계산 반응 안 함") && table.contains("Zn – CuSO₄ · 내 기록 반응함 · 계산 반응함 (ΔE° +1.10 V)") && table.contains("확인 필요"))
        // 반응 여부는 사용자의 기록이며, 참고 방향은 표준환원전위 계산입니다.
        #expect(d.steps.first { $0.id == "cu-znso4-judge" }?.reference == "반응 안 함" && d.steps.first { $0.id == "zn-cuso4-judge" }?.reference == "반응함")
        #expect(d.steps.filter { $0.id.hasPrefix("prep-") }.count == 3)
        #expect(d.item("znso4")?.source == .lecture && d.items.count == 8)
    }

    // MARK: 13주차

    @Test func gasLaw() throws {
        let d = LabBenchDefinition.gasLaw
        #expect(d.steps.count == 13)
        let state = try advance(d)
        let n = try GasLawModel.theoreticalMoles(massGrams: 0.040)
        #expect(abs(n * 1000 - 1.646) < 1e-3 && text(d, state, "theory") == "1.646 mmol")
        let volume = try GasLawModel.readingML(massGrams: 0.040, celsius: 22, mmHg: 760, late: false)
        let late = try GasLawModel.readingML(massGrams: 0.040, celsius: 22, mmHg: 760, late: true)
        #expect(abs(volume - 40.9) < 1e-9 && abs(late - 38.9) < 1e-9 && text(d, state, "read-volume") == "40.9 mL")
        // 늦게 닫으면 이론 부피의 95 %(분해능 0.1 mL 이내).
        #expect(abs(late - volume * 0.95) <= 0.1)
        let c = try GasLawModel.corrected(massGrams: 0.040, celsius: 22, mmHg: 760, readingML: volume)
        #expect(abs(c.experiment / c.theory - 1) < 0.01 && abs(c.molarVolume - 22.414) < 0.1)
        #expect(text(d, state, "n-ref") == "실험 몰수는 이론값보다 같다")
        let leaked = try advance(d, choices: ["stopper": GasLawModel.late])
        #expect(text(d, leaked, "read-volume") == "38.9 mL" && text(d, leaked, "n-ref") == "실험 몰수는 이론값보다 작다")
        // 온도·기압을 기록하기 전에는 계기 표시가 없어 부피를 기록할 수 없고, 기록한 뒤에는 표시와 같은 값만 받습니다.
        let early = try advance(d, through: "collect")
        guard case .quantity(let q) = try #require(d.steps.first { $0.id == "read-volume" }).control else { Issue.record("판독 단계가 아님"); return }
        #expect(q.reading?(early) == volume && q.defaultValue != volume)
        let leveled = try advance(d, through: "level")
        #expect(d.perform("read-volume", input: .quantity(q.defaultValue), in: leveled) == .failure(.notReady("계기가 보여 주는 값과 다릅니다. 표시를 다시 읽으세요")))
        #expect(d.perform("read-volume", input: .quantity(volume + 0.2), in: leveled) == .failure(.notReady("계기가 보여 주는 값과 다릅니다. 표시를 다시 읽으세요")))
        #expect(try d.perform("read-volume", input: .quantity(volume), in: leveled).get().inputs[GasLawModel.volumeKey] == volume)
        // 마개를 늦게 닫으면 같은 질량·온도·기압에서도 표시가 달라지고, 그 표시를 읽어야 합니다.
        #expect(GasLawModel.shownML(try advance(d, through: "collect", choices: ["stopper": GasLawModel.late])) == late)
        // 절차 순서: 온도·기압 기록이 부피 판독보다 앞에 옵니다.
        let order = d.steps.map(\.id)
        #expect(order.firstIndex(of: "temp")! < order.firstIndex(of: "read-volume")! && order.firstIndex(of: "pressure")! < order.firstIndex(of: "read-volume")!)
        #expect(["setup-hcl", "setup-cylinder", "setup-tubing", "level"].allSatisfy(order.contains) && !order.contains("setup") && !order.contains("read"))
        #expect(d.perform("weigh", input: .quantity(0.1), in: full(d)) == .failure(.invalidInput))
        #expect(d.item("barometer")?.source == .appDefault && d.item("mg")?.source == .lecture)
        #expect(GasLawModel.vaporMmHg.count == 16 && GasLawModel.vaporMmHg[22] == 19.8)
    }
}
