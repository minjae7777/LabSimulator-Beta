// LabBenchIndicatorTitration.swift
// 5주차 산-염기 적정(지시약 비교). 구형 화면(TitrationSimulator)의 SimulationScenario.indicatorComparison 조건·단계,
// TitrationCurve, SimulationIndicatorScale, SimulationComparison, TitrationErrors를 그대로 호출합니다.
// 근거는 일반적인 적정 절차 요약과 예시 농도(NaOH·아세트산)입니다.
// 시료 분취량 10 mL는 앱 기본값(SimulationScenario.sampleSource)이라 적가 모의 값에는 추정 표기가 붙습니다.

import ChemCore
import Foundation

enum IndicatorBench {
    static let scenario = SimulationScenario.indicatorComparison
    /// 한 방울 부피의 앱 기본값. 실제 적가는 설정(simulation.dropML)의 값을 상태(drop-ml)에 남겨 씁니다.
    static let dropML = 0.05

    /// 지시약 방울 수 저장 키(적정 구간마다).
    static func indicatorKey(_ prefix: String) -> String { "\(prefix)-indicator-drops" }

    /// (단계 id 머리, 지시약). 페놀프탈레인 적정 다음 메틸오렌지 적정.
    static let phases: [(prefix: String, indicator: SimulationIndicator)] = [("p", .phenolphthalein), ("m", .methylOrange)]

    /// 구형 조건 조절의 상태 키.
    static let sampleKey = "c-sample", acidKey = "c-acid", baseKey = "c-base", capacityKey = "c-capacity"

    /// 설정한 조건(구형 SimulationConditions). 설정하지 않은 값은 구형 기본값입니다.
    static func conditions(_ state: LabBenchState) -> SimulationConditions {
        var c = scenario.defaultConditions
        c.sampleML = state.inputs[sampleKey] ?? c.sampleML
        c.acidMolarity = state.inputs[acidKey] ?? c.acidMolarity
        c.baseMolarity = state.inputs[baseKey] ?? c.baseMolarity
        c.buretteCapacity = state.inputs[capacityKey] == 50 ? .large : .standard
        return c
    }

    static func capacity(_ state: LabBenchState) -> Double { conditions(state).buretteCapacity.milliliters }

    /// 기본 조건의 적정곡선. 판정 단계의 참고값(당량점 pH가 들어가는 변색 범위)에 씁니다.
    static let defaultCurve: TitrationCurve? = {
        guard let acid = LabBenchDefinition.catalogReagent(scenario.acidID) else { return nil }
        return try? scenario.curve(scenario.defaultConditions, reagent: acid)
    }()

    private static var curves: [String: TitrationCurve] = [:]

    /// 설정한 조건으로 TitrationCurve를 계산합니다. 같은 조건은 다시 계산하지 않습니다.
    static func curve(_ state: LabBenchState) -> TitrationCurve? {
        let c = conditions(state)
        let key = "\(c.sampleML)|\(c.acidMolarity)|\(c.baseMolarity)|\(c.buretteCapacity.rawValue)"
        if let hit = curves[key] { return hit }
        guard let acid = LabBenchDefinition.catalogReagent(scenario.acidID), let curve = try? scenario.curve(c, reagent: acid) else { return nil }
        if curves.count > 32 { curves = [:] }
        curves[key] = curve
        return curve
    }

    static func scale(_ indicator: SimulationIndicator) -> SimulationIndicatorScale? {
        SimulationIndicatorScale(LabBenchDefinition.catalogReagent(indicator.rawValue)?.indicator)
    }

    static func errors(_ state: LabBenchState) -> TitrationErrors { LabBenchTitrationErrors.errors(state) }

    /// 사용자가 적가를 수행한 뒤의 누적 부피(재충전 포함 총량). 수행 전이면 0.
    static func volume(_ prefix: String, _ state: LabBenchState) -> Double {
        state.done.contains("\(prefix)-dose") ? state.inputs["\(prefix)-vol"] ?? 0 : 0
    }

    /// 적가 중인 누적(수행 전 포함). 용기·계기 표시용.
    static func running(_ prefix: String, _ state: LabBenchState) -> Double { state.inputs["\(prefix)-vol"] ?? 0 }

    static func phText(_ pH: Double) -> String { "pH \(LabBenchDefinition.fixed(pH, 2))" }

    /// 뷰렛의 NaOH(무색)를 3D에서 알아볼 수 있게 옅은 청색으로 그립니다. 색 이름은 "무색"으로 글자로 전합니다.
    static let titrant = IndicatorColor(red: 0.0, green: 0.53, blue: 0.69, opacity: 0.5)

    /// 총량을 구간으로 나눕니다(구형 BuretteFlow의 재충전: 첫 구간은 뷰렛 용량).
    static func segments(_ total: Double, refilled: Bool, capacity: Double) -> (first: Double, second: Double?) {
        refilled ? (capacity, max(0, total - capacity)) : (total, nil)
    }

    static func errorText(_ e: TitrationErrors) -> String {
        var parts: [String] = []
        if e.extraDrops > 0 { parts.append("종말점 초과 +\(e.extraDrops)방울") }
        if e.parallaxML != 0 { parts.append("메니스커스 시차 \(e.parallaxML > 0 ? "+" : "−")\(LabBenchDefinition.fixed(abs(e.parallaxML), 2)) mL (\(e.parallaxML < 0 ? "위에서" : "아래에서") 봄)") }
        if e.bubbleML > 0 { parts.append("뷰렛 기포 \(LabBenchDefinition.fixed(e.bubbleML, 2)) mL") }
        return parts.isEmpty ? "오차 없음" : parts.joined(separator: " · ")
    }
}

extension LabBenchDefinition {
    /// 구형 조건 조절(Stepper)과 같은 범위·간격. 기본값과 같을 때 구형의 출처 표기를 그대로 보여 줍니다.
    private static func condition(_ id: String, _ title: String, detail: String, needs: [String], target: String, key: String,
                                  label: String, unit: String, range: ClosedRange<Double>, step: Double, value: Double,
                                  source: SourcedValue) -> LabBenchStep {
        .init(id: id, title: title, detail: detail, needs: needs, target: target,
              control: .quantity(.init(key: key, label: label, unit: unit, range: range, step: step, defaultValue: value,
                                       source: source, tidy: true)))
    }

    private static func phase(_ prefix: String, _ indicator: SimulationIndicator) -> [LabBenchStep] {
        let name = indicator.title
        let dye = indicator.rawValue
        return [
            .init(id: "\(prefix)-sample", title: "\(name) 적정 · 아세트산 시료를 설정한 양으로 분취",
                  detail: "조건 설정의 시료량과 아세트산 농도로 삼각플라스크에 옮깁니다. 같은 조건에서 지시약만 바꿔 각각 적정합니다.", needs: ["acetic-acid", "pipette", "flask"], target: "pipette"),
            .init(id: "\(prefix)-indicator", title: "\(name) 2~3방울 넣기",
                  detail: "「한 방울」을 눌러 한 방울씩 넣습니다. 2~3방울에서 「기록」할 수 있습니다.",
                  needs: [dye, "dropper", "flask"], target: "dropper",
                  control: .dose(.drops(key: IndicatorBench.indicatorKey(prefix), label: name, count: 2...3))),
            .init(id: "\(prefix)-initial", title: "\(name) 적정 · 뷰렛 초기 눈금 읽기 (0.00 mL)", needs: ["burette"], target: "burette"),
            .init(id: "\(prefix)-dose", title: "\(name) 적정 · NaOH를 적가하며 변색을 보고 종말점에서 기록",
                  detail: "꼭지 유량 슬라이더, 한 방울, 큰 단위로 적가하고 저어 색을 섞습니다. 눈금이 뷰렛 용량에 닿으면 첫 구간 최종 눈금을 읽어 입력한 뒤 한 번 다시 채울 수 있습니다. 변색이 보이는 지점에서 기록을 눌러 그 누적 부피를 종말점으로 기록합니다. 색만으로 판단하지 말고 pH 수치도 함께 확인합니다.",
                  needs: ["naoh", "burette", "flask", dye], target: "burette",
                  control: .dose(.init(key: "\(prefix)-vol", label: "NaOH", unit: "mL", amount: IndicatorBench.dropML, bigAmount: 1, maximum: 100,
                                       burette: .init(capacity: IndicatorBench.capacity))),
                  instruments: [.titrationPlot(indicator: dye)]),
            .init(id: "\(prefix)-final", title: "\(name) 적정 · 종말 눈금 읽기", detail: "메니스커스의 가장 낮은 부분을 읽습니다. 재충전했다면 두 구간의 눈금을 합산합니다.",
                  needs: ["burette"], target: "burette"),
        ]
    }

    static let indicatorTitration = LabBenchDefinition(
        week: 5, title: "산-염기 적정을 이용한 미지 시료의 농도 결정", scenarioRaw: "acetic-naoh",
        basis: .lecture,
        basisDetail: "\(SimulationScenario.indicatorComparison.procedureSource) · NaOH 0.100 M, 아세트산 0.20 M은 예시 조건, 시료 10 mL는 앱 기본값 (기본 조건)",
        estimated: false,
        items: {
            var acetic = benchItem("acetic-acid", "아세트산 시료", .reagent, .asset("CabinetBottleAceticAcid"), .reportStated,
                                   detail: "pKa 4.76")
            acetic.needsConfirmation = catalogReagent("acetic-acid")?.pKa?.needsConfirmation ?? false
            return [
                acetic,
                benchItem("naoh", "NaOH 용액", .reagent, .asset("CabinetBottleSodiumHydroxide"), .reportStated),
                benchItem("phenolphthalein", "페놀프탈레인", .reagent, .asset("CabinetBottlePhenolphthalein"), .lecture, detail: "변색 pH 8.2~10"),
                benchItem("methyl-orange", "메틸오렌지", .reagent, .asset("CabinetBottleMethylOrange"), .lecture, detail: "변색 pH 3.1~4.4"),
                benchItem("water", "증류수", .reagent, .symbol("droplet"), .reportStated),
                benchItem("burette", "뷰렛", .equipment, .asset("Burette"), .reportStated, detail: "25 / 50 mL (조건 설정)").at(-0.1, 0),
                // 구형 5주차 실험대(LabBenchScene.load)도 뷰렛 스탠드(BuretteStand)와 클램프를 그렸습니다.
                benchItem("stand", "뷰렛 스탠드", .equipment, .asset("BuretteStand"), .appDefault).at(-0.16, 0),
                benchItem("flask", "삼각플라스크", .equipment, .asset("Erlenmeyer250mL"), .appDefault).at(-0.1, 0),
                benchItem("pipette", "홀피펫", .equipment, .asset("VolumetricPipette10mL"), .appDefault).at(0.3, 0.14),
                benchItem("dropper", "스포이드", .equipment, .asset("Dropper"), .appDefault).at(0.56, 0.14),
            ]
        }(),
        steps: [
            condition("c-sample", "조건 설정 · 아세트산 시료량", detail: "구형 조건 조절과 같은 범위입니다(5~20 mL). 적가를 시작하기 전까지만 정할 수 있고, 수행한 뒤에는 고정됩니다.",
                      needs: ["acetic-acid", "pipette", "flask"], target: "pipette", key: IndicatorBench.sampleKey, label: "시료량", unit: "mL",
                      range: 5...20, step: 1, value: IndicatorBench.scenario.defaultConditions.sampleML, source: IndicatorBench.scenario.sampleSource),
            condition("c-acid", "조건 설정 · 아세트산 농도", detail: "0.05~0.20 M. 적가를 시작하기 전까지만 정할 수 있습니다.",
                      needs: ["acetic-acid"], target: "acetic-acid", key: IndicatorBench.acidKey, label: "아세트산 농도", unit: "M",
                      range: 0.05...0.20, step: 0.01, value: IndicatorBench.scenario.defaultConditions.acidMolarity, source: IndicatorBench.scenario.acidSource),
            condition("c-base", "조건 설정 · NaOH 농도", detail: "0.100~0.300 M. 적가를 시작하기 전까지만 정할 수 있습니다.",
                      needs: ["naoh"], target: "naoh", key: IndicatorBench.baseKey, label: "NaOH 농도", unit: "M",
                      range: 0.100...0.300, step: 0.001, value: IndicatorBench.scenario.defaultConditions.baseMolarity, source: IndicatorBench.scenario.baseSource),
            condition("c-capacity", "조건 설정 · 뷰렛 용량", detail: "25 mL 또는 50 mL. 용량보다 많이 적가하려면 한 번 다시 채웁니다.",
                      needs: ["burette"], target: "burette", key: IndicatorBench.capacityKey, label: "뷰렛 용량", unit: "mL",
                      range: 25...50, step: 25, value: Double(BuretteCapacity.standard.rawValue), source: SimulationScenario.buretteSource),
            .init(id: "fill", title: "뷰렛에 NaOH를 채우고 기포 제거", needs: ["burette", "naoh"], target: "burette"),
        ] + IndicatorBench.phases.flatMap { phase($0.prefix, $0.indicator) } + [
            .init(id: "errors", title: "이번 적정에서 생긴 오차 원인 조절 (모의 조건)",
                  detail: "종말점 초과(1~20방울), 메니스커스 시차(0.01~1 mL, 위·아래에서 봄), 뷰렛 기포(0.01~1 mL)를 구형 오차 조절과 같은 범위로 정합니다. 저울 분해능은 표준용액 제조 실험의 시료 칭량에만 해당합니다.",
                  instruments: [.errors]),
            .init(id: "compare", title: "두 지시약의 종말 부피와 당량점 비교 (ƒ)",
                  detail: "오차 없음과 오차 적용 값을 나란히 봅니다(앱 예시 절차)."),
            benchJudge("judge-closer", "당량점 pH를 변색 범위에 포함하는 지시약은", options: IndicatorBench.phases.map { $0.indicator.title },
                       reference: {
                           guard let curve = IndicatorBench.defaultCurve else { return nil }
                           return IndicatorBench.phases.first { IndicatorBench.scale($0.indicator)?.range.contains(curve.equivalencePH) == true }?
                               .indicator.title
                       }()),
        ],
        observe: { state in
            var out = LabBenchRows()
            let has = { (id: String) in state.done.contains(id) }
            let conditions = IndicatorBench.conditions(state)
            let capacity = conditions.buretteCapacity.milliliters
            let curve = IndicatorBench.curve(state)
            if has("c-sample") { out.add("c-sample", "조건 · 시료량", "아세트산 시료 \(fixed(conditions.sampleML, 0)) mL" + (conditions.sampleML == IndicatorBench.scenario.sampleSource.value ? " (앱 기본값)" : "")) }
            if has("c-acid") { out.add("c-acid", "조건 · 아세트산 농도", "\(fixed(conditions.acidMolarity, 2)) M" + (conditions.acidMolarity == IndicatorBench.scenario.acidSource.value ? " (예시 조건)" : ""), estimated: false) }
            if has("c-base") { out.add("c-base", "조건 · NaOH 농도", "\(fixed(conditions.baseMolarity, 3)) M" + (conditions.baseMolarity == IndicatorBench.scenario.baseSource.value ? " (예시 조건)" : ""), estimated: false) }
            if has("c-capacity") { out.add("c-capacity", "조건 · 뷰렛 용량", "\(fixed(capacity, 0)) mL" + (capacity == SimulationScenario.buretteSource.value ? " (예시 조건)" : ""), estimated: false) }
            if has("fill") { out.add("fill", "뷰렛", "\(fixed(conditions.baseMolarity, 3)) M NaOH 채움 · 기포 없음", estimated: false) }
            for (prefix, indicator) in IndicatorBench.phases {
                guard let curve, let dye = IndicatorBench.scale(indicator) else { continue }
                let name = indicator.title
                if has("\(prefix)-sample") {
                    out.add("\(prefix)-sample", "\(name) 적정 · 시료", "아세트산 \(fixed(conditions.acidMolarity, 2)) M \(fixed(conditions.sampleML, 0)) mL · \(IndicatorBench.phText(curve.pH(at: 0)))")
                }
                if has("\(prefix)-indicator") {
                    out.add("\(prefix)-indicator", "\(name) 첨가", "\(dye.label(at: curve.pH(at: 0))) · \(IndicatorBench.phText(curve.pH(at: 0))) · 변색 pH \(fixed(dye.range.lowerBound, 1))~\(fixed(dye.range.upperBound, 1))")
                }
                if has("\(prefix)-initial") { out.add("\(prefix)-initial", "\(name) 적정 · 초기 눈금", "0.00 mL", estimated: false) }
                if has("\(prefix)-dose") {
                    let v = IndicatorBench.volume(prefix, state), pH = curve.pH(at: v)
                    out.add("\(prefix)-dose", "\(name) 적정 · 종말점 판정",
                            "NaOH \(fixed(v, 2)) mL · \(IndicatorBench.phText(pH)) · \(dye.label(at: pH)) · 당량점(\(fixed(curve.equivalenceML, 2)) mL) \(v < curve.equivalenceML ? "전" : "후")")
                }
                if has("\(prefix)-final") {
                    let v = IndicatorBench.volume(prefix, state)
                    let split = IndicatorBench.segments(v, refilled: state.refills["\(prefix)-vol"] != nil, capacity: capacity)
                    let detail = split.second.map { " (첫 구간 \(fixed(split.first, 2)) mL + 두 번째 구간 \(fixed($0, 2)) mL, 재충전 1회)" } ?? ""
                    out.add("\(prefix)-final", "\(name) 적정 · 종말 눈금", "\(fixed(v, 2)) mL · 소비 부피 \(fixed(v, 2)) mL\(detail)")
                }
            }
            if has("errors") { out.add("errors", "오차 원인 (모의 조건)", IndicatorBench.errorText(IndicatorBench.errors(state))) }
            if has("compare"), let curve {
                let molarMass = catalogReagent(IndicatorBench.scenario.acidID)?.molarMass?.value ?? 0
                let errors = IndicatorBench.errors(state)
                let drop = LabBenchTitrationErrors.dropML(state)
                var lines = ["이론 당량점 \(fixed(curve.equivalenceML, 2)) mL · pH \(fixed(curve.equivalencePH, 2))"]
                for (prefix, indicator) in IndicatorBench.phases {
                    let v = IndicatorBench.volume(prefix, state)
                    guard let ideal = try? SimulationComparison(scenario: IndicatorBench.scenario, conditions: conditions, molarMass: molarMass,
                                                                errors: TitrationErrors(), endpointML: v, dropML: drop),
                          let applied = try? SimulationComparison(scenario: IndicatorBench.scenario, conditions: conditions, molarMass: molarMass,
                                                                  errors: errors, endpointML: v, dropML: drop)
                    else { lines.append("\(indicator.title): 오차를 적용한 판독 부피가 0 mL 이하입니다"); continue }
                    lines.append("\(indicator.title) · 종말 \(fixed(v, 2)) mL (당량점과 \(fixed(v - curve.equivalenceML, 2)) mL 차이)\n  판독 부피 \(fixed(ideal.volumes.readML, 2)) | \(fixed(applied.volumes.readML, 2)) mL · 아세트산 농도 \(fixed(ideal.apparentMolarity, 4)) | \(fixed(applied.apparentMolarity, 4)) M (\(fixed(abs(applied.molarityChange), 2)) % \(applied.molarityChange < 0 ? "낮음" : applied.molarityChange > 0 ? "높음" : "변화 없음"), 오차 없음 | 오차 적용)")
                }
                out.add("compare", "지시약 비교", lines.joined(separator: "\n"), computed: true)
            }
            return out.rows
        },
        vessels: { state in
            guard let curve = IndicatorBench.curve(state) else { return [] }
            let conditions = IndicatorBench.conditions(state)
            let capacity = conditions.buretteCapacity.milliliters
            var out: [LabBenchVessel] = []
            if let phase = IndicatorBench.phases.last(where: { state.done.contains("\($0.prefix)-sample") }),
               let dye = IndicatorBench.scale(phase.indicator) {
                let v = IndicatorBench.running(phase.prefix, state), pH = curve.pH(at: v)
                // 이전 저장본은 방울 수 키가 없고 단계만 완료이므로 완료도 넣은 것으로 읽습니다.
                let colored = state.done.contains("\(phase.prefix)-indicator") || (state.inputs[IndicatorBench.indicatorKey(phase.prefix)] ?? 0) > 0
                let color = colored ? dye.color(at: pH) : IndicatorColor(red: 1, green: 1, blue: 1, opacity: 0)
                // 액면은 구형 실험대의 근사식(시료량과 적가량에 비례)을 그대로 씁니다.
                let level = min(0.95, 0.35 * conditions.sampleML / 50 + 0.22 * min(v, 50) / 50)
                out.append(.init(id: "flask", label: "\(phase.indicator.title) 적정 · NaOH \(fixed(v, 2)) mL · \(IndicatorBench.phText(pH))",
                                 shape: .beaker, color: vesselColor(visibleLiquid(color)), colorName: colored ? dye.label(at: pH) : "무색 (지시약 넣기 전)",
                                 estimated: true, itemID: "flask", level: level))
            }
            if state.done.contains("fill") {
                let phase = IndicatorBench.phases.last(where: { state.done.contains("\($0.prefix)-initial") }) ?? IndicatorBench.phases[0]
                let key = "\(phase.prefix)-vol"
                let split = IndicatorBench.segments(state.inputs[key] ?? 0, refilled: state.refills[key] != nil, capacity: capacity)
                let reading = split.second ?? split.first
                out.append(.init(id: "burette", label: "뷰렛 NaOH 눈금 \(fixed(reading, 2)) mL / \(fixed(capacity, 0)) mL", shape: .burette,
                                 color: vesselColor(IndicatorBench.titrant), colorName: "무색", itemID: "burette", level: reading / capacity))
            }
            return out
        },
        record: { state in
            let v = IndicatorBench.volume("p", state)
            return (v, v)
        })
}
