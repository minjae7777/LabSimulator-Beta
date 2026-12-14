// LabBenchStoichiometry.swift
// 3주차 화학양론(CaCl₂ + Na₂CO₃ → CaCO₃↓ + 2NaCl). 구형 화면(PrecipitationSimulator)의 모델
// (PrecipitationConditions·PrecipitationErrors·PrecipitationResult.evaluate)을 그대로 호출합니다. 근거는 일반적인 침전·여과·건조 절차입니다.
// 오차 크기(10 %·20 %·건조 시정수)는 출처 없는 앱 기본값이라 오차를 적용한 값에는 추정 표기가 붙습니다.

import ChemCore
import Foundation

enum StoichiometryBench {
    static let errorsStep = "errors", mixStep = "mix"
    /// 오차 3종의 저장 키(켬 1/끔 0, 크기 %). 이전 저장본의 5지선다(choices["errors"])는 아래 legacy로 읽습니다.
    static let transferKey = "err-transfer", transferPercentKey = "err-transfer-pct"
    static let filtrateKey = "err-filtrate", filtratePercentKey = "err-filtrate-pct", dryKey = "err-dry"
    /// 화면용 탁도(0~1). 모델이 시계에 맞춰 liveState에만 넣고 저장하지 않으며, 없으면 완료 상태(1)입니다.
    static let turbidityKey = "turbidity-live"
    private static let legacyTransfer = "옮길 때 손실", legacyFiltrate = "거름종이 통과 손실"
    private static let legacyUnderDried = "건조 불충분", legacyAll = "세 가지 모두"

    static var masses: PrecipitationMolarMasses? {
        guard let a = LabBenchDefinition.catalogReagent("calcium-chloride")?.molarMass?.value,
              let b = LabBenchDefinition.catalogReagent("sodium-carbonate")?.molarMass?.value,
              let c = LabBenchDefinition.reagentCatalog?.products.first(where: { $0.id == "calcium-carbonate" })?.molarMass.value
        else { return nil }
        return PrecipitationMolarMasses(calciumChloride: a, sodiumCarbonate: b, calciumCarbonate: c)
    }

    /// 사용자가 수행한 입력으로 만든 조건. 아직 입력하지 않은 항목은 구형 화면의 기본 조건을 씁니다.
    static func conditions(_ state: LabBenchState) -> PrecipitationConditions {
        var c = PrecipitationConditions()
        c.calciumMassG = state.inputs["ca-mass"] ?? c.calciumMassG
        c.carbonateMassG = state.inputs["na-mass"] ?? c.carbonateMassG
        c.calciumUsedML = state.inputs["ca-used"] ?? c.calciumUsedML
        c.carbonateUsedML = state.inputs["na-used"] ?? c.carbonateUsedML
        c.dryHours = state.inputs["dry-hours"] ?? c.dryHours
        return c
    }

    /// 오차 설정 단계에서 정한 오차 3종. 구형 모델(PrecipitationErrors)을 그대로 씁니다.
    static func errors(_ state: LabBenchState) -> PrecipitationErrors {
        var e = PrecipitationErrors()
        if [transferKey, filtrateKey, dryKey].contains(where: { state.inputs[$0] != nil }) {
            e.transferLoss = (state.inputs[transferKey] ?? 0) > 0
            e.transferLossPercent = state.inputs[transferPercentKey] ?? e.transferLossPercent
            e.filtrateLoss = (state.inputs[filtrateKey] ?? 0) > 0
            e.filtrateLossPercent = state.inputs[filtratePercentKey] ?? e.filtrateLossPercent
            e.underDried = (state.inputs[dryKey] ?? 0) > 0
        } else if let choice = state.choices["errors"] {
            e.transferLoss = choice == legacyTransfer || choice == legacyAll
            e.filtrateLoss = choice == legacyFiltrate || choice == legacyAll
            e.underDried = choice == legacyUnderDried || choice == legacyAll
        }
        return e
    }

    static func setting(_ e: PrecipitationErrors, in state: LabBenchState) -> LabBenchState {
        var next = state
        next.inputs[transferKey] = e.transferLoss ? 1 : 0
        next.inputs[transferPercentKey] = e.transferLossPercent
        next.inputs[filtrateKey] = e.filtrateLoss ? 1 : 0
        next.inputs[filtratePercentKey] = e.filtrateLossPercent
        next.inputs[dryKey] = e.underDried ? 1 : 0
        return next
    }

    static func isActive(_ e: PrecipitationErrors) -> Bool { e.transferLoss || e.filtrateLoss || e.underDried }

    static func errorText(_ e: PrecipitationErrors) -> String {
        var parts: [String] = []
        if e.transferLoss { parts.append("옮길 때 손실 \(LabBenchDefinition.fixed(e.transferLossPercent, 0)) %") }
        if e.filtrateLoss { parts.append("거름종이 통과 \(LabBenchDefinition.fixed(e.filtrateLossPercent, 0)) %") }
        if e.underDried { parts.append("건조 불충분") }
        return parts.isEmpty ? "오차 없음" : parts.joined(separator: " · ")
    }

    /// 혼합 후 탁도(0~1). 시계가 돌지 않을 때(다시 연 화면)는 완료 상태 1입니다.
    static func turbidity(_ state: LabBenchState) -> Double { state.inputs[turbidityKey] ?? 1 }

    /// 부동소수 오차(100.00000000000001 %)는 초과로 보지 않습니다.
    static func exceedsHundred(_ percent: Double) -> Bool { percent > 100 + 1e-9 }

    static let overHundred = "100 %를 넘으면 불완전 건조나 불순물 혼입을 의심합니다."

    static func result(_ state: LabBenchState, applied: Bool) -> PrecipitationResult? {
        masses.flatMap { try? .evaluate(conditions(state), applied ? errors(state) : PrecipitationErrors(), masses: $0) }
    }
}

extension LabBenchDefinition {
    private static let report = "예시 조건"

    private static func grams(_ key: String, _ label: String, _ range: ClosedRange<Double>, _ value: Double) -> LabBenchStep.Control {
        benchQuantity(key, label, "g", range, step: 0.1, value)
    }

    private static func milliliters(_ key: String, _ label: String, _ range: ClosedRange<Double>, _ value: Double) -> LabBenchStep.Control {
        benchQuantity(key, label, "mL", range, step: 5, value)
    }

    static let stoichiometry = LabBenchDefinition(
        week: 3, title: "화학양론 실험", scenarioRaw: "caco3-precipitation",
        basis: .reportStated, basisDetail: "일반적인 침전·여과·건조 절차 · 예시 조건", estimated: false,
        items: [
            benchItem("cacl2", "염화칼슘 CaCl₂", .reagent, .symbol("box"), .reportStated, detail: "순도 95.0 % 이상, 계산에는 반영하지 않음"),
            benchItem("na2co3", "탄산나트륨 Na₂CO₃", .reagent, .symbol("box"), .reportStated, detail: "순도 99.0 % 이상, 계산에는 반영하지 않음"),
            benchItem("water", "증류수", .reagent, .symbol("droplet"), .reportStated),
            benchItem("balance", "전자저울 (0.1 g)", .equipment, .asset("ElectronicBalance"), .reportStated).at(-0.6, 0.18),
            benchItem("beaker", "비커", .equipment, .asset("Beaker"), .reportStated).at(-0.34, 0.18),
            benchItem("pipette", "피펫", .equipment, .asset("Pipette"), .reportStated).at(-0.34, -0.08),
            benchItem("funnel", "깔때기·흡인병 (감압여과)", .equipment, .asset("Funnel"), .reportStated).at(0.0, 0.18),
            benchItem("filter", "거름종이", .equipment, .asset("FilterPaper"), .reportStated, detail: "0.900 g (합성 예시값)").at(0.26, 0.18),
            benchItem("wash", "세척병", .equipment, .asset("WashBottle"), .reportStated).at(-0.08, -0.08),
            benchItem("oven", "건조오븐", .equipment, .asset("DryingOven"), .reportStated, detail: "약 21시간").at(0.3, -0.08),
            benchItem("gloves", "내열장갑", .equipment, .asset("HeatResistantGloves"), .reportStated).at(0.58, -0.08),
        ],
        steps: [
            // 오차 설정은 그 영향을 받는 여과·건조·칭량 관찰보다 앞에 둡니다(구형은 오차 토글을 언제든 고칠 수 있었으나, 관찰이 이미 수행한 시점의 설정만 반영하도록).
            .init(id: StoichiometryBench.errorsStep, title: "이번 실험에서 생길 오차 원인 정하기 (모의 조건)",
                  detail: "오차 크기(마른 침전 10 % 쏟음, 미세 입자 20 % 통과, 초기 수분 1.0 g·시정수 2 h)는 근거 없는 연습값(앱 기본값)입니다. 세 원인의 크기는 측정값이 없습니다. 각 원인을 켜고 끄고 크기를 조절한 뒤 수행하면 이후 단계에 반영되며, 수행한 뒤에는 바꿀 수 없습니다.",
                  target: "beaker", instruments: [.precipitationErrors]),
            .init(id: "ca-weigh", title: "CaCl₂를 칭량 (전자저울 0.1 g 단위)", needs: ["cacl2", "balance"], target: "balance",
                  control: grams("ca-mass", "CaCl₂ 질량", 20...25, 22.0)),
            .init(id: "na-weigh", title: "Na₂CO₃를 칭량 (전자저울 0.1 g 단위)", needs: ["na2co3", "balance"], target: "balance",
                  control: grams("na-mass", "Na₂CO₃ 질량", 20...25, 22.0)),
            .init(id: "dissolve", title: "각각 증류수에 녹여 200 mL 수용액 만들기 (ƒ 몰농도)",
                  detail: "두 시약을 각각 녹여 200 mL로 맞춥니다.", needs: ["water", "beaker"], target: "beaker",
                  instruments: [.molarMasses]),
            .init(id: "ca-use", title: "CaCl₂ 수용액을 피펫으로 덜어 내기", needs: ["pipette"], target: "pipette",
                  control: milliliters("ca-used", "CaCl₂ 수용액", 10...30, 20)),
            .init(id: "na-use", title: "Na₂CO₃ 수용액을 피펫으로 덜어 내기", needs: ["pipette"], target: "pipette",
                  control: milliliters("na-used", "Na₂CO₃ 수용액", 10...60, 40)),
            .init(id: "mix", title: "두 용액을 섞어 CaCO₃ 침전 만들기", detail: "흰 침전이 생기며 탁해집니다.", needs: ["beaker"], target: "beaker"),
            .init(id: "filter", title: "감압여과로 침전 거르기",
                  detail: "감압여과 시 유리 흡인병의 파손에 주의합니다.", needs: ["funnel", "filter"], target: "funnel"),
            .init(id: "wash", title: "증류수로 침전 씻기", needs: ["wash", "water"], target: "wash"),
            .init(id: "dry", title: "여과지와 함께 건조오븐에서 건조", detail: "꺼낼 때에는 내열장갑을 착용합니다.",
                  needs: ["oven", "gloves"], target: "oven",
                  control: benchQuantity("dry-hours", "건조 시간", "h", 1...24, step: 1, 21)),
            .init(id: "weigh", title: "여과지 + 침전물 질량을 저울로 재기", needs: ["balance"], target: "balance"),
            .init(id: "yield", title: "이론적 수득량과 수득률 계산 (ƒ)",
                  detail: "한계반응물 몰수 × CaCO₃ 몰질량. 중간 반올림 없이 계산하고 표시만 반올림합니다.",
                  target: "balance", instruments: [.precipitationCompare]),
        ],
        observe: { state in
            var out = LabBenchRows()
            let has = { (id: String) in state.done.contains(id) }
            let errors = StoichiometryBench.errors(state)
            let applied = StoichiometryBench.isActive(errors)
            let c = StoichiometryBench.conditions(state)
            if has(StoichiometryBench.errorsStep) {
                out.add(StoichiometryBench.errorsStep, "오차 원인 (모의 조건)", StoichiometryBench.errorText(errors), estimated: applied)
            }
            if has("ca-weigh") { out.add("ca-weigh", "CaCl₂ 질량", "\(fixed(c.calciumMassG, 1)) g", estimated: false) }
            if has("na-weigh") { out.add("na-weigh", "Na₂CO₃ 질량", "\(fixed(c.carbonateMassG, 1)) g", estimated: false) }
            let ideal = StoichiometryBench.result(state, applied: false), real = StoichiometryBench.result(state, applied: true)
            if has("dissolve"), let ideal {
                out.add("dissolve", "수용액 몰농도", "CaCl₂ \(fixed(ideal.calciumMolarity, 3)) M · Na₂CO₃ \(fixed(ideal.carbonateMolarity, 3)) M (각 200 mL)",
                        computed: true, estimated: false)
            }
            if has("ca-use") { out.add("ca-use", "CaCl₂ 수용액", "\(fixed(c.calciumUsedML, 0)) mL", estimated: false) }
            if has("na-use") { out.add("na-use", "Na₂CO₃ 수용액", "\(fixed(c.carbonateUsedML, 0)) mL", estimated: false) }
            if has("mix") { out.add("mix", "혼합", "흰색 침전이 생겨 탁해짐", estimated: false) }
            if has("filter") {
                out.add("filter", "여과액", errors.filtrateLoss ? "약간 뿌옇게 흐림 — 미세 입자가 통과함" : "맑음", estimated: errors.filtrateLoss)
            }
            if has("dry"), let real, errors.underDried {
                out.add("dry", "건조 후 남은 수분", "\(fixed(real.residualWaterG, 3)) g (건조 \(fixed(c.dryHours, 0)) h)")
            }
            if has("weigh"), let real {
                out.add("weigh", "여과지 + 침전물", "\(fixed(real.grossG, 3)) g − 여과지 \(fixed(c.filterPaperG, 3)) g = \(fixed(real.netG, 3)) g", estimated: applied)
            }
            if has("yield"), let ideal, let real {
                out.add("yield", "이론적 수득량·수득률 (오차 없음 | 오차 적용)",
                        "한계반응물 \(ideal.limiting.title) · 이론적 수득량 \(fixed(ideal.theoreticalG, 2)) g\n수득률 \(fixed(ideal.yieldPercent, 1)) % | \(fixed(real.yieldPercent, 1)) %\n실험적 수득량 \(fixed(ideal.netG, 3)) g | \(fixed(real.netG, 3)) g · 과잉 반응물 \(fixed(real.excessMoles, 4)) mol"
                        + (StoichiometryBench.exceedsHundred(real.yieldPercent) ? "\n\(StoichiometryBench.overHundred)" : ""),
                        computed: true, estimated: applied)
            }
            return out.rows
        },
        vessels: { state in
            let has = { (id: String) in state.done.contains(id) }
            let clear = LabBenchColor(236, 240, 240), milk = LabBenchColor(228, 228, 222)
            func vessel(_ id: String, _ label: String, _ color: LabBenchColor, _ name: String, cloudy: Bool = false,
                        precipitate: Bool = false) -> LabBenchVessel {
                .init(id: id, label: label, shape: .beaker, color: color, colorName: name, cloudy: cloudy, precipitate: precipitate,
                      itemID: id == "cake" ? "filter" : "beaker")
            }
            if has("dry") { return [vessel("cake", "건조한 CaCO₃ + 여과지", milk, "흰색 가루", precipitate: true)] }
            if has("filter") { return [vessel("cake", "여과지 위 CaCO₃ (젖음)", milk, "흰색", precipitate: true)] }
            if has("mix") {
                // 혼합 직후 맑은 용액에서 우윳빛으로 탁도가 올라갑니다(구형 precipitationTurbidity, 경과 시간은 화면에서만 흐름).
                let turbidity = StoichiometryBench.turbidity(state)
                var mix = vessel("mix", "혼합 용액", clear.mixed(with: milk, turbidity), turbidity >= 0.5 ? "우윳빛 흰색" : "옅은 흰색",
                                 cloudy: turbidity >= 0.5, precipitate: turbidity >= 0.5)
                mix.turbidity = turbidity
                return [mix]
            }
            if has("dissolve") { return [vessel("ca", "CaCl₂ 수용액 200 mL", clear, "무색"), vessel("na", "Na₂CO₃ 수용액 200 mL", clear, "무색")] }
            return []
        },
        record: { state in
            guard let real = StoichiometryBench.result(state, applied: true) else { return (0, 0) }
            return (real.theoreticalG, real.netG)
        })
}
