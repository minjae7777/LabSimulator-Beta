import ChemCore
import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// 2·3·5·6·7주차를 공통 실험대로 옮긴 정의. 구형 화면의 엔진을 그대로 호출하므로 같은 값이 나와야 합니다.
@MainActor
struct LabBenchTitrationWeeksTests {
    private let weeks = [2, 3, 5, 6, 7]

    private func definition(_ week: Int) throws -> LabBenchDefinition { try #require(LabBenchDefinition.definition(week: week)) }

    private func full(_ definition: LabBenchDefinition) -> LabBenchState { .start(definition, isProject: false, stored: nil) }

    /// 사용자가 단계를 순서대로 직접 수행한 것처럼 진행합니다. quantities·choices로 입력을 바꿉니다.
    private func advance(_ definition: LabBenchDefinition, through last: String? = nil, optional: Bool = false,
                         quantities: [String: Double] = [:], choices: [String: String] = [:],
                         level: Double? = nil, inputs: [String: Double] = [:]) throws -> LabBenchState {
        var state = full(definition)
        state.inputs.merge(inputs) { $1 }
        for step in definition.steps where optional || !step.optional {
            if case .dose(let dose) = step.control {
                if dose.burette != nil {
                    state = try titrate(definition, step.id, to: quantities[dose.key] ?? 1, in: state)
                } else {
                    // 6주차 적가: 사용자가 +1·+5 방울을 누른 것처럼 쌓습니다. 선택 단계는 말하지 않으면 건너뜁니다.
                    let want = quantities[dose.key] ?? (step.optional ? 0 : dose.bigAmount ?? dose.amount)
                    if want == 0 { if step.id == last { break }; continue }
                    while (state.inputs[dose.key] ?? 0) + 1e-9 < want {
                        let big = want - (state.inputs[dose.key] ?? 0) >= (dose.bigAmount ?? .infinity)
                        state = try definition.addDose(step.id, big: big, in: state).get()
                    }
                    state = try definition.fillingDrops(step, in: state)
                }
            }
            let input: LabBenchInput = switch step.control {
            case .perform, .dose: .none
            case .quantity(let q): .quantity(quantities[q.key] ?? (q.key.hasPrefix("level-") ? level : nil) ?? q.testValue(in: state))
            case .choice(let c): .choice(choices[c.key] ?? c.options[0])
            }
            state = try definition.perform(step.id, input: input, in: state).get()
            if step.id == last { break }
        }
        return state
    }

    /// 사용자가 한 방울·큰 단위로 누르고 필요하면 재충전해 누적을 target(mL)까지 올린 것처럼 만듭니다(적가 조작 그대로).
    private func titrate(_ definition: LabBenchDefinition, _ id: String, to target: Double, in start: LabBenchState) throws -> LabBenchState {
        var state = start
        let step = try #require(definition.steps.first { $0.id == id })
        let burette = try #require(LabBenchBurette(step, in: state))
        while burette.total(state) + 1e-9 < target {
            if burette.empty(state) {
                state = try burette.refill(firstReading: burette.capacity, in: state).get()
            } else {
                let big = target - burette.total(state) >= 1 - 1e-9 && burette.capacity - burette.segment(state) >= 1 - 1e-9
                state = try definition.addDose(id, big: big, in: state).get()
            }
        }
        return state
    }

    private func text(_ definition: LabBenchDefinition, _ state: LabBenchState, _ id: String) -> String? {
        definition.observe(state).first { $0.id == id }?.text
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(for: ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// 화면의 수행 버튼과 같은 경로(LabBenchModel.perform)로 모든 필수 단계를 수행합니다.
    private func drive(_ model: LabBenchModel, quantities: [String: Double] = [:], through last: String? = nil) {
        for step in model.definition.steps where !step.optional {
            switch step.control {
            case .perform: break
            case .dose(let dose):
                if dose.burette == nil { model.fillDrops(step) } else { for _ in 0..<Int(quantities[dose.key] ?? 1) { model.addDose(step, big: true) } }
            case .quantity(let q): model.draftQuantity[q.key] = quantities[q.key] ?? q.defaultValue
            case .choice(let c): model.draftChoice[c.key] = c.options[0]
            }
            model.perform(step)
            if step.id == last { break }
        }
    }

    // MARK: 공통

    @Test func registeredAndBasis() throws {
        let scenarios = [2: "volumetric-pipette", 3: "caco3-precipitation", 5: "acetic-naoh", 6: "acetate-buffer", 7: "kmno4-standardization"]
        let bases: [Int: SourceKind] = [2: .reportStated, 3: .reportStated, 5: .lecture, 6: .lecture, 7: .handout]
        let experiments = try CatalogLoader.experiments(in: Bundle(for: CatalogBundleAnchor.self)).experiments
        for week in weeks {
            let d = try definition(week)
            #expect(d.week == week && !d.estimated && d.scenarioRaw == scenarios[week] && d.basis == bases[week])
            #expect(!d.basisDetail.isEmpty)
            #expect(try #require(experiments.first { $0.week == week }).engineImplemented)
            // 조작 없이는 어떤 단계도 완료되지 않고, 한 단계만 수행해도 다른 단계는 완료되지 않습니다.
            let start = full(d)
            // 2주차는 처음부터 저울 표시(빈 비커 60.0 g)가 용기 상태 줄에 있습니다.
            #expect(start.done.isEmpty && !d.isComplete(start) && d.observe(start).isEmpty)
            #expect(week == 2 ? d.vessels(start).map(\.id) == ["balance"] : d.vessels(start).isEmpty)
            let first = try #require(d.steps.first)
            let input: LabBenchInput = switch first.control {
            case .perform, .dose: .none
            case .quantity(let q): .quantity(q.testValue(in: start))
            case .choice(let c): .choice(c.options[0])
            }
            #expect(try d.perform(first.id, input: input, in: start).get().done == [first.id])
            #expect(d.perform(d.steps[1].id, in: start) == .failure(.blocked([.earlierStep(first.title)])))
            // 순서대로 수행하면 완료됩니다. 구형 화면 식별자 요건: 모든 단계 id는 고유합니다.
            let state = try advance(d, optional: true)
            #expect(d.isComplete(state) && d.current(state) == nil)
            #expect(Set(d.steps.map(\.id)).count == d.steps.count && d.steps.allSatisfy { !$0.title.isEmpty })
        }
    }

    @Test func benchItemsComeFromAssetsAndSources() throws {
        for week in weeks {
            let d = try definition(week)
            #expect(Set(d.items.map(\.id)).count == d.items.count)
            for step in d.steps { #expect(step.needs.allSatisfy { id in d.item(id) != nil }) }
        }
    }

    // MARK: 2주차

    @Test func volumetricMatchesEngineAtMark() throws {
        let d = LabBenchDefinition.volumetric
        #expect(d.steps.count == 1 + 13 * 3 + 3)
        let state = try advance(d, level: 0)
        let density = try #require(VolumetricBench.density)
        for tool in VolumetricTool.allCases {
            var masses: [Double] = []
            for n in 1...tool.trialCount {
                let direct = VolumetricPhysics.balanceReading(massG: VolumetricPhysics.trueVolumeML(tool, trial: n - 1, levelMM: 0) * density)
                masses.append(direct)
                #expect(text(d, state, "\(tool.rawValue)-\(n)")?.contains("저울 \(LabBenchDefinition.fixed(direct, 1)) g") == true)
            }
            let direct = try VolumetricSummary(massesG: masses, densityGramsPerML: density)
            let summary = try #require(VolumetricBench.summary(tool, in: state))
            #expect(summary == direct)
            let row = try #require(text(d, state, "summary-\(tool.rawValue)"))
            #expect(row.contains("평균 \(LabBenchDefinition.fixed(direct.meanML, 2)) mL · SD \(LabBenchDefinition.fixed(direct.sdML, 2)) mL"))
            #expect(row.contains("예시 기록값 평균 \(LabBenchDefinition.fixed(tool.report.mean, 2)) mL"))
        }
        #expect(d.observe(state).filter { $0.id.hasPrefix("summary") }.allSatisfy { $0.computed })
        #expect(d.observe(state).filter { $0.id.contains("-") && !$0.id.hasPrefix("summary") }.allSatisfy { $0.estimated })
        let container = try container()
        let model = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        drive(model, quantities: Dictionary(uniqueKeysWithValues: VolumetricBench.trials.map { (VolumetricBench.levelKey($0), 0.0) }))
        model.finish()
        let run = try #require(try container.mainContext.fetch(FetchDescriptor<SimulationRun>()).first)
        let pipette = try #require(VolumetricBench.summary(.pipette, in: model.state))
        #expect(run.week == 2 && run.scenarioRaw == "volumetric-pipette" && run.endpointML == 10 && run.userReadingML == pipette.meanML)
    }

    @Test func volumetricPreviewShowsApparentGapOnly() throws {
        let d = LabBenchDefinition.volumetric
        let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        model.perform(d.steps[0])
        model.perform(try #require(model.currentStep))
        #expect(model.currentStep?.id == "adjust-pipette-1")
        model.draftQuantity["level-pipette-1"] = 0.5
        model.draftQuantity["eye-pipette-1"] = 0.8
        let preview = try #require(model.displayVessels.first)
        let trial = VolumetricBench.trials[0]
        #expect(preview.preview && preview.colorName.contains(VolumetricBench.gapText(VolumetricPhysics.apparentGapMM(levelMM: 0.5, eye: 0.8))))
        #expect(model.state.inputs["level-pipette-1"] == nil && model.state.inputs["eye-pipette-1"] == nil && !model.state.done.contains("adjust-pipette-1"))
        #expect(!d.vessels(model.state).contains { $0.preview } && d.observe(model.state).allSatisfy { $0.id == "tare" })
        _ = trial
    }

    /// 4단계 흐름: 영점 전에는 옮겨 읽을 수 없고, 시선은 겉보기 간격만 바꾸며, 저울 표시가 단계마다 바뀝니다.
    @Test func volumetricFlowEyeAndBalance() throws {
        let d = LabBenchDefinition.volumetric
        let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        let trial = VolumetricBench.trials[0]
        let read = try #require(d.steps.first { $0.id == trial.id })
        // 영점 전에는 채우기도 옮기기도 할 수 없습니다(순서 규칙).
        #expect(d.perform(trial.id, in: model.state) == .failure(.blocked([.earlierStep(d.steps[0].title)])))
        #expect(VolumetricBench.balanceG(model.state) == VolumetricPhysics.containerG)
        model.perform(d.steps[0])
        #expect(VolumetricBench.balanceG(model.state) == 0)
        model.perform(try #require(model.currentStep))
        // 시작 시선은 구형 기본(시드) 값, 액면은 −2.0 mm.
        let adjust = try #require(model.currentStep)
        guard case .quantity(let quantity) = adjust.control else { Issue.record("수량 단계가 아닙니다"); return }
        #expect(quantity.defaultValue == VolumetricPhysics.startLevelMM && quantity.range == VolumetricPhysics.levelRangeMM && quantity.step == 0.05)
        #expect(quantity.companions.first?.defaultValue == VolumetricPhysics.draw(trial.tool, trial: 0).eye)
        // 시선만 다른 두 상태: 실제 부피(저울 질량)는 같고 겉보기 간격은 apparentGapMM과 일치합니다.
        var gaps: [Double] = []
        var masses: [Double] = []
        for eye in [-1.0, 0.0, 1.0] {
            let next = try d.perform(adjust.id, input: .quantity(-0.4), companions: [quantity.companions[0].key: eye], in: model.state).get()
            gaps.append(VolumetricBench.gapMM(trial, levelMM: -0.4, eye: VolumetricBench.eye(trial, in: next)))
            #expect(gaps.last == VolumetricPhysics.apparentGapMM(levelMM: -0.4, eye: eye))
            masses.append(try #require(VolumetricBench.massG(trial, levelMM: next.inputs[VolumetricBench.levelKey(trial)] ?? .nan)))
        }
        #expect(Set(masses).count == 1 && Set(gaps).count == 3)
        // 모델 경로: 조절 → 수행 → 옮겨 읽기. 저울 표시와 회차 기록(액면·시선·질량)이 상태에 남습니다.
        model.draftQuantity[quantity.key] = 0
        model.draftQuantity[quantity.companions[0].key] = 0.6
        model.perform(adjust)
        let expectedMass = try #require(VolumetricBench.massG(trial, levelMM: 0))
        #expect(model.state.inputs[quantity.companions[0].key] == 0.6 && VolumetricBench.balanceG(model.state) == 0)
        model.perform(read)
        #expect(VolumetricBench.balanceG(model.state) == expectedMass && model.state.inputs[VolumetricBench.massKey(trial)] == expectedMass)
        #expect(d.vessels(model.state).first { $0.id == "balance" }?.label.contains("\(LabBenchDefinition.fixed(expectedMass, 1)) g") == true)
        // 다음 회차를 채우면 비운 비커로 돌아갑니다.
        model.perform(try #require(model.currentStep))
        #expect(VolumetricBench.balanceG(model.state) == 0)
        // 완료 기록의 conditionsData에 회차 전체(액면·시선·질량)가 들어갑니다.
        let container = try container()
        let full = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        drive(full, quantities: Dictionary(uniqueKeysWithValues: VolumetricBench.trials.map { (VolumetricBench.levelKey($0), 0.0) }))
        full.finish()
        let run = try #require(try container.mainContext.fetch(FetchDescriptor<SimulationRun>()).first)
        let stored = try JSONDecoder().decode(LabBenchState.self, from: run.conditionsData)
        for t in VolumetricBench.trials {
            #expect(stored.inputs[VolumetricBench.levelKey(t)] == 0 && stored.inputs[VolumetricBench.eyeKey(t)] == VolumetricBench.defaultEye(t))
            #expect(stored.inputs[VolumetricBench.massKey(t)] == VolumetricBench.massG(t, levelMM: 0))
        }
    }

    // MARK: 3주차

    private func errorInputs(_ errors: PrecipitationErrors) -> [String: Double] {
        StoichiometryBench.setting(errors, in: LabBenchState()).inputs
    }

    @Test func stoichiometryMatchesPrecipitationResult() throws {
        let d = LabBenchDefinition.stoichiometry
        let state = try advance(d)
        let masses = try #require(StoichiometryBench.masses)
        let direct = try PrecipitationResult.evaluate(PrecipitationConditions(), PrecipitationErrors(), masses: masses)
        #expect(simNumber(direct.theoreticalG) == "1.98" && abs(direct.theoreticalG - 1.9839) < 1e-3)
        let row = try #require(text(d, state, "yield"))
        #expect(row.contains("이론적 수득량 \(LabBenchDefinition.fixed(direct.theoreticalG, 2)) g"))
        #expect(row.contains("수득률 \(LabBenchDefinition.fixed(direct.yieldPercent, 1)) % | \(LabBenchDefinition.fixed(direct.yieldPercent, 1)) %"))
        // 예시 기록 수득량 1.200 g 기준 60.5 %는 이론값을 반올림하지 않았을 때입니다(구형 테스트와 같은 기준).
        #expect(simNumber(try percentYield(actualGrams: 1.200, theoreticalGrams: direct.theoreticalG), 1) == "60.5")
        #expect(text(d, state, "dissolve")?.contains("CaCl₂ \(LabBenchDefinition.fixed(direct.calciumMolarity, 3)) M") == true)
        #expect(d.observe(state).allSatisfy { !$0.estimated } && !row.contains("100 %를 넘으면"))
        // 오차 3종을 모두 켜면 오차 없음과 나란히, 추정 표기와 함께 보입니다.
        var every = PrecipitationErrors()
        every.transferLoss = true
        every.filtrateLoss = true
        every.underDried = true
        let lossy = try advance(d, inputs: errorInputs(every))
        let applied = try PrecipitationResult.evaluate(PrecipitationConditions(), StoichiometryBench.errors(lossy), masses: masses)
        #expect(applied.netG < direct.netG && StoichiometryBench.errors(lossy) == every)
        #expect(d.observe(lossy).first { $0.id == "yield" }?.estimated == true && d.observe(lossy).first { $0.id == "weigh" }?.estimated == true)
        #expect(text(d, lossy, "yield")?.contains("| \(LabBenchDefinition.fixed(applied.yieldPercent, 1)) %") == true)
        #expect(d.record(lossy).endpointML == applied.theoreticalG && d.record(lossy).userReadingML == applied.netG)
        #expect(d.record(state).endpointML == direct.theoreticalG && d.record(state).userReadingML == direct.netG)
    }

    /// 오차 3종은 서로 독립이고 퍼센트도 조절됩니다. 임의의 조합이 PrecipitationErrors/evaluate 직접 호출과 일치합니다.
    @Test func stoichiometryErrorCombinationsMatchEngine() throws {
        let d = LabBenchDefinition.stoichiometry
        let masses = try #require(StoichiometryBench.masses)
        for mask in 0..<8 {
            var e = PrecipitationErrors()
            e.transferLoss = mask & 1 != 0
            e.transferLossPercent = 37
            e.filtrateLoss = mask & 2 != 0
            e.filtrateLossPercent = 5
            e.underDried = mask & 4 != 0
            let state = try advance(d, quantities: ["dry-hours": 3], inputs: errorInputs(e))
            var c = PrecipitationConditions()
            c.dryHours = 3
            let direct = try PrecipitationResult.evaluate(c, e, masses: masses)
            let mine = try #require(StoichiometryBench.result(state, applied: true))
            #expect(mine.netG == direct.netG && mine.yieldPercent == direct.yieldPercent && mine.residualWaterG == direct.residualWaterG)
            #expect(d.record(state).userReadingML == direct.netG)
            #expect(text(d, state, "yield")?.contains("| \(LabBenchDefinition.fixed(direct.yieldPercent, 1)) %") == true)
        }
    }

    /// 앞 단계(여과·건조)의 관찰은 그 단계 이전에 정한 오차 설정만 반영하고, 뒤 단계의 입력이나 이후의 설정 변경에 의존하지 않습니다.
    @Test func stoichiometryEarlierObservationsIgnoreLaterInputs() throws {
        let d = LabBenchDefinition.stoichiometry
        var e = PrecipitationErrors()
        e.filtrateLoss = true
        let state = try advance(d, through: "filter", inputs: errorInputs(e))
        let before = d.observe(state)
        #expect(text(d, state, "filter")?.contains("뿌옇게") == true)
        // 뒤 단계의 입력(건조 시간·여과지 양 등)이나 쓰이지 않은 오차 키가 달라져도 앞 단계 관찰은 같습니다.
        var later = state
        later.inputs["dry-hours"] = 1
        later.inputs["na-used"] = 10
        later.inputs[StoichiometryBench.dryKey] = 0
        #expect(d.observe(later).filter { ["filter", "ca-weigh", "mix", "errors"].contains($0.id) } == before.filter { ["filter", "ca-weigh", "mix", "errors"].contains($0.id) })
        // 오차 설정 단계를 수행한 뒤에는 모델이 변경을 거부합니다(수행하지 않은 시점에는 바꿀 수 있음).
        let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        model.setPrecipitationErrors(e)
        #expect(StoichiometryBench.errors(model.state) == e)
        model.perform(d.steps[0])
        model.setPrecipitationErrors(PrecipitationErrors())
        #expect(StoichiometryBench.errors(model.state) == e)
        // 오차 설정은 첫 단계이므로 이 단계 전에는 여과를 수행할 수 없습니다.
        #expect(d.steps[0].id == StoichiometryBench.errorsStep)
        // 이전 저장본(5지선다)은 그대로 열립니다.
        var legacy = LabBenchState()
        legacy.choices["errors"] = "세 가지 모두"
        #expect(StoichiometryBench.errors(legacy).transferLoss && StoichiometryBench.errors(legacy).filtrateLoss && StoichiometryBench.errors(legacy).underDried)
    }

    @Test func stoichiometryInputsChangeResult() throws {
        let d = LabBenchDefinition.stoichiometry
        var e = PrecipitationErrors()
        e.underDried = true
        let state = try advance(d, quantities: ["ca-mass": 22.0, "na-used": 20, "dry-hours": 1], inputs: errorInputs(e))
        var c = PrecipitationConditions()
        c.carbonateUsedML = 20
        c.dryHours = 1
        let direct = try PrecipitationResult.evaluate(c, e, masses: try #require(StoichiometryBench.masses))
        #expect(direct.yieldPercent > 100 && text(d, state, "yield")?.contains("| \(LabBenchDefinition.fixed(direct.yieldPercent, 1)) %") == true)
        // 100 %를 넘는 조건에서는 구형 경고 문구가 나옵니다.
        #expect(text(d, state, "yield")?.contains(StoichiometryBench.overHundred) == true)
        #expect(text(d, state, "dry")?.contains("\(LabBenchDefinition.fixed(direct.residualWaterG, 3)) g") == true)
    }

    /// 탁도는 구형 precipitationTurbidity(1 − exp(−t/3 s))를 30단계로 양자화한 값이며, 저장하지 않고 다시 열면 완료(100 %)입니다.
    @Test func stoichiometryTurbidityRisesAfterMix() throws {
        let d = LabBenchDefinition.stoichiometry
        let container = try container()
        let model = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        drive(model, through: "mix")
        let start = try #require(model.mixedAt)
        for seconds in [0.0, 1.0, 3.0, 6.0, 20.0] {
            let at = start.addingTimeInterval(seconds)
            let expected = (precipitationTurbidity(elapsed: seconds) * 30).rounded() / 30
            let vessel = try #require(model.vessels(at: at).first)
            #expect(vessel.turbidity == expected && vessel.turbidityText.hasPrefix("탁도 \(LabBenchDefinition.fixed(expected * 100, 0)) %"))
        }
        #expect(model.animating)
        model.tick(at: start.addingTimeInterval(LabBenchModel.turbiditySeconds + 1))
        #expect(model.mixedAt == nil && !model.animating)
        #expect(model.state.inputs[StoichiometryBench.turbidityKey] == nil)
        let reopened = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        #expect(reopened.mixedAt == nil && reopened.vessels(at: .now).first?.turbidity == 1)
    }

    // MARK: 5주차

    @Test func indicatorTitrationEndpointsFollowCurveAndRange() throws {
        let d = LabBenchDefinition.indicatorTitration
        let curve = try #require(IndicatorBench.defaultCurve)
        let dye = try #require(IndicatorBench.scale(.phenolphthalein))
        #expect(abs(curve.equivalenceML - 20) < 1e-9 && dye.range == 8.2...10)
        // 당량점 전에는 변색 전 색(무색), 변색 범위를 지나면 자홍색입니다. pH 수치도 함께 표시합니다.
        let early = try advance(d, through: "p-dose", quantities: ["p-vol": 10])
        let earlyVessel = try #require(d.vessels(early).first)
        #expect(curve.pH(at: 10) < dye.range.lowerBound && earlyVessel.colorName == "무색")
        #expect(earlyVessel.label.contains("pH \(LabBenchDefinition.fixed(curve.pH(at: 10), 2))") && earlyVessel.estimated)
        let late = try advance(d, through: "p-dose", quantities: ["p-vol": 25])
        #expect(curve.pH(at: 25) > dye.range.upperBound && d.vessels(late).first?.colorName == "자홍색")
        #expect(text(d, early, "p-dose")?.contains("당량점(20.00 mL) 전") == true && text(d, late, "p-dose")?.contains("후") == true)
        // 메틸오렌지는 당량점보다 훨씬 이른 부피에서 변색합니다.
        let methyl = try #require(IndicatorBench.scale(.methylOrange))
        let m = try advance(d, through: "m-dose", quantities: ["p-vol": 20, "m-vol": 12])
        #expect(curve.pH(at: 12) > methyl.range.upperBound && d.vessels(m).first?.colorName == "황색")
        #expect(d.vessels(m).first?.label.hasPrefix("메틸오렌지") == true)
        // 완주: 비교는 SimulationComparison과 일치하고 오차 없음과 오차 적용이 나란히 나옵니다.
        // 오차 원인은 구형 TitrationErrorControls의 값(초과 1방울, 시차 +0.10 mL, 기포 0.15 mL)을 상태에 둡니다.
        var every = TitrationErrors()
        every.extraDrops = 1
        every.parallaxML = 0.10
        every.bubbleML = 0.15
        let errorInputs = LabBenchTitrationErrors.setting(every, in: LabBenchState()).inputs
        let done = try advance(d, quantities: ["p-vol": 20.05, "m-vol": 6], inputs: errorInputs)
        let mass = try #require(LabBenchDefinition.catalogReagent("acetic-acid")?.molarMass?.value)
        let applied = try SimulationComparison(scenario: .indicatorComparison, conditions: SimulationScenario.indicatorComparison.defaultConditions,
                                               molarMass: mass, errors: IndicatorBench.errors(done), endpointML: 20.05, dropML: 0.05)
        #expect(abs(applied.volumes.readML - (20.05 + 0.05 + 0.15 + 0.10)) < 1e-9)
        let compare = try #require(text(d, done, "compare"))
        #expect(compare.contains("\(LabBenchDefinition.fixed(applied.apparentMolarity, 4)) M") && compare.contains("오차 없음 | 오차 적용"))
        #expect(d.record(done).endpointML == 20.05 && d.record(done).userReadingML == 20.05)
        #expect(d.steps.first { $0.id == "judge-closer" }?.reference == "페놀프탈레인")
    }

    /// 수량 미리보기·큰 단위 조절 장치는 2주차(액면 조절)가 씁니다. 미리보기는 저장 상태와 기록에 들어가지 않습니다.
    @Test func previewStaysOutOfStateAndRecords() throws {
        let d = LabBenchDefinition.volumetric
        let container = try container()
        let model = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        drive(model, through: "fill-pipette-1")
        let adjust = try #require(d.steps.first { $0.id == "adjust-pipette-1" })
        guard case .quantity(let quantity) = adjust.control else { Issue.record("수량 단계가 아닙니다"); return }
        #expect(quantity.coarseStep == 0.5 && quantity.previews)
        #expect(model.currentStep?.id == adjust.id && model.previewState != nil)
        let before = model.state
        model.draftQuantity["level-pipette-1"] = 1.5
        let preview = try #require(model.displayVessels.first)
        #expect(preview.preview)
        #expect(model.state == before && model.state.inputs["level-pipette-1"] == nil && !model.state.done.contains(adjust.id))
        #expect(!d.vessels(model.state).contains { $0.preview })
        let reopened = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
        #expect(reopened.state.inputs["level-pipette-1"] == nil && reopened.previewState != nil)
        model.perform(try #require(model.currentStep))
        #expect(model.state.inputs["level-pipette-1"] == 1.5 && model.state.done.contains(adjust.id) && !d.vessels(model.state).contains { $0.preview })
    }

    @Test func coarseStepAndPreviewLeaveExistingDefinitionsAlone() throws {
        let existing = [LabBenchDefinition.equilibrium, .kinetics, .calorimetry, .recrystallization, .metalReactivity, .gasLaw]
        for d in existing {
            for step in d.steps {
                if case .quantity(let q) = step.control { #expect((q.coarseStep == nil || q.reading != nil) && !q.previews) }  // 큰 단위 조절은 계기 판독 단계(10·13주차)에만 있습니다
            }
            let state = try advance(d, optional: true, quantities: [:], choices: [:])
            #expect(d.record(state).endpointML == 0 && d.record(state).userReadingML == 0)
            let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
            #expect(model.previewState == nil && model.displayVessels == d.vessels(model.state))
        }
    }

    // MARK: 6주차

    @Test func bufferPHMatchesConditions() throws {
        let d = LabBenchDefinition.buffer
        let pKa = try #require(BufferBench.pKa)
        let state = try advance(d, quantities: ["acid-parts": 4, "base-parts": 1, "hcl-drops": 10, "naoh-drops": 0])
        var c = BufferConditions()
        c.acidParts = 4
        c.hclDrops = 10
        let buffer = try c.pH(.buffer, pKa: pKa), water = try c.pH(.water, pKa: pKa)
        let compare = try #require(text(d, state, "compare"))
        #expect(compare.contains("현재 \(LabBenchDefinition.fixed(buffer, 2))") && compare.contains("현재 \(LabBenchDefinition.fixed(water, 2))"))
        #expect(compare.contains("헨더슨-하셀바흐 \(LabBenchDefinition.fixed(try #require(c.hendersonPH(.buffer, pKa: pKa)), 2))"))
        #expect(BufferBench.pH(.buffer, BufferBench.conditions(state)) == buffer)
        #expect(d.record(state).endpointML == buffer && d.record(state).userReadingML == water)
        // 색은 pH와 함께 글자로 전해집니다.
        let vessels = d.vessels(state)
        #expect(vessels.count == 2 && vessels[0].label.contains("pH \(LabBenchDefinition.fixed(buffer, 2))"))
        #expect(vessels[0].colorName == UniversalIndicatorColor.name(at: buffer) && vessels[1].colorName == UniversalIndicatorColor.name(at: water))
        // 지시약을 넣기 전에는 무색입니다.
        let mixed = try advance(d, through: "mix")
        #expect(d.vessels(mixed).allSatisfy { $0.colorName.hasPrefix("무색") })
        // 6 M 적가는 가정값(확인 필요)이며 같은 방울 수에서 pH가 더 크게 움직입니다.
        let strong = try advance(d, quantities: ["hcl-drops": 1], choices: ["titrant": BufferBench.concentrated])
        #expect(BufferBench.conditions(strong).titrantMolarity == 6)
        let weak = try advance(d, quantities: ["hcl-drops": 1])
        #expect(d.record(strong).endpointML < d.record(weak).endpointML)
    }

    /// +1·+5 방울 반복 적가의 누적은 BufferConditions 직접 호출과 일치하고, 누를 때마다 두 비커의 pH가 바로 바뀝니다(수행 전에도).
    @Test func bufferRepeatedDosesMatchConditions() throws {
        let d = LabBenchDefinition.buffer
        let pKa = try #require(BufferBench.pKa)
        let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        drive(model, through: "titrant")
        let hcl = try #require(d.steps.first { $0.id == "dose-hcl" })
        let naoh = try #require(d.steps.first { $0.id == "dose-naoh" })
        var c = BufferConditions()
        func check() throws {
            let vessels = model.displayVessels
            #expect(vessels.count == 2)
            #expect(vessels[0].label.contains("pH \(LabBenchDefinition.fixed(try c.pH(.buffer, pKa: pKa), 2))"))
            #expect(vessels[1].label.contains("pH \(LabBenchDefinition.fixed(try c.pH(.water, pKa: pKa), 2))"))
            #expect(vessels[0].level == BufferBench.level(c) && !vessels[0].preview)
        }
        try check()
        for (step, big, add) in [(hcl, false, 1), (hcl, true, 5), (hcl, true, 5), (hcl, false, 1)] {
            model.addDose(step, big: big)
            c.hclDrops += add
            try check()
        }
        #expect(model.state.inputs["hcl-drops"] == 12 && !model.state.done.contains("dose-hcl") && c.hclDrops == 12)
        model.perform(hcl)
        // NaOH는 선택 단계입니다. 이어서 쌓이고, 비우기는 0으로 되돌립니다.
        model.addDose(naoh, big: true)
        c.naohDrops = 5
        try check()
        model.clearDose(naoh)
        c.naohDrops = 0
        try check()
        #expect(model.state.inputs["naoh-drops"] == nil)
        // 최대 100방울을 넘는 추가는 거부합니다.
        for _ in 0..<30 { model.addDose(naoh, big: true) }
        #expect(model.state.inputs["naoh-drops"] == 100)
        #expect(d.addDose("dose-naoh", in: model.state) == .failure(.overLimit(maximum: 100, unit: "방울")))
        #expect(BufferBench.level(BufferConditions()) == 0.45 && BufferBench.level(c) > 0.45)
    }

    /// 프리셋 1 : 1·4 : 1, 적가로 돌아가기(되돌리기): 입력은 그대로 두고 적가 단계 이후만 다시 수행할 수 있게 합니다.
    @Test func bufferRewindAndPresets() throws {
        let d = LabBenchDefinition.buffer
        let model = LabBenchModel(definition: d, container: try container(), projectID: nil, title: "t")
        // 프리셋은 두 비율 초안을 한 번에 정하며, 4 : 1 완충용액의 pH는 직접 호출과 같습니다.
        model.draftQuantity["acid-parts"] = 4
        model.draftQuantity["base-parts"] = 1
        drive(model, quantities: ["acid-parts": 4, "base-parts": 1])
        #expect(model.complete && BufferBench.conditions(model.state).acidParts == 4 && BufferBench.conditions(model.state).baseParts == 1)
        let drops = model.state.inputs["hcl-drops"]
        model.rewind(to: "dose-hcl")
        #expect(!model.state.done.contains("dose-hcl") && !model.state.done.contains("compare") && model.state.done.contains("titrant"))
        #expect(model.state.inputs["hcl-drops"] == drops && !model.complete)
        model.addDose(try #require(d.steps.first { $0.id == "dose-hcl" }), big: true)
        #expect(model.state.inputs["hcl-drops"] == (drops ?? 0) + 5)
        // 완료를 기록한 뒤에는 되돌릴 수 없습니다.
        drive(model)
        model.finish()
        #expect(d.rewind(to: "dose-hcl", in: model.state) == .failure(.alreadyRecorded))
    }

    // MARK: 7주차

    @Test func redoxEquivalenceAndHandoutExample() throws {
        let d = LabBenchDefinition.redox
        let standard = try #require(RedoxBench.model(.standardization, full(d)))
        let reagents = try #require(LabBenchDefinition.reagentCatalog)
        let ratio = try #require(reagents.reagents.first { $0.id == "kmno4" }?.properties["permanganateToReductantRatio"]?.value)
        let direct = RedoxModel(part: .standardization, conditions: RedoxConditions(), ratio: ratio,
                                oxalateMolarMass: try #require(reagents.reagents.first { $0.id == "sodium-oxalate" }?.molarMass?.value),
                                peroxideMolarMass: try #require(reagents.reagents.first { $0.id == "hydrogen-peroxide" }?.molarMass?.value))
        #expect(standard.equivalenceML == direct.equivalenceML && abs(direct.equivalenceML - 24.776) < 0.01)
        // 당량점 전에는 색이 없고, 지나면 연분홍이 유지됩니다.
        let before = try advance(d, through: "s-dose", quantities: ["s-vol": 24.50])
        let after = try advance(d, through: "s-dose", quantities: ["s-vol": 24.85])
        #expect(d.vessels(before).first?.colorName.hasPrefix("무색") == true && d.vessels(before).first?.colorName.contains("탈색") == true)
        #expect(d.vessels(after).first?.colorName.contains("연분홍") == true && d.vessels(after).first?.colorName.contains("색 유지") == true)
        #expect(d.vessels(before).first?.estimated == true)
        // 예시 기록값을 재현합니다.
        let done = try advance(d, quantities: ["s-vol": 24.80, "s-mass": 0.166])
        let row = try #require(text(d, done, "s-calc"))
        #expect(row.contains("예시 기록값: Na₂C₂O₄ 0.1660 g, 24.80 mL 소비 → 0.01998 M"))
        let example = try #require(RedoxBench.standardizedMolarity(massG: 0.1660, volumeML: 24.80, direct))
        #expect(simNumber(example, 5) == "0.01998")
        let mine = try AnalysisFormula.redoxStandardization.evaluate([0.166, direct.oxalateMolarMass, 24.80, ratio])
        #expect(row.contains("\(LabBenchDefinition.fixed(mine, 5)) M"))
        // H₂O₂ 정량은 표준화 결과를 씁니다.
        let h = try advance(d, quantities: ["s-vol": 24.80, "s-mass": 0.166, "h-vol": 17.5])
        let peroxide = try #require(RedoxBench.peroxide(h))
        #expect(abs(peroxide.titrant - mine) < 1e-12 && peroxide.percent > 2 && peroxide.percent < 4)
        #expect(text(d, h, "h-calc")?.contains("(표준화 결과)") == true)
        #expect(d.record(done).endpointML == 24.80 && d.record(done).userReadingML == 24.80)
    }

    @Test func redoxHeatChoiceChangesFade() throws {
        let d = LabBenchDefinition.redox
        let hot = try advance(d, through: "s-dose", quantities: ["s-vol": 5])
        let cold = try advance(d, through: "s-dose", quantities: ["s-vol": 5], choices: ["heat": RedoxBench.unheated])
        let a = try #require(RedoxBench.model(.standardization, hot)?.fadeSeconds(at: 5))
        let b = try #require(RedoxBench.model(.standardization, cold)?.fadeSeconds(at: 5))
        #expect(b == 4 * a && text(d, cold, "s-heat")?.contains("가열하지 않음") == true)
    }

    // MARK: 완료 기록

    @Test func finishStoresRepresentativeValues() throws {
        for (week, expected) in [(3, "caco3-precipitation"), (5, "acetic-naoh"), (6, "acetate-buffer"), (7, "kmno4-standardization")] {
            let d = try definition(week)
            let container = try container()
            let model = LabBenchModel(definition: d, container: container, projectID: nil, title: "t")
            drive(model)
            #expect(model.complete)
            model.finish()
            let run = try #require(try container.mainContext.fetch(FetchDescriptor<SimulationRun>()).first)
            let representative = d.record(model.state)
            #expect(run.week == week && run.scenarioRaw == expected && model.state.recorded)
            #expect(run.endpointML == representative.endpointML && run.userReadingML == representative.userReadingML)
        }
    }
}
