// LabBenchEquilibrium.swift
// 8주차 화학평형과 르샤틀리에 원리. 근거는 앱 예시 절차이며,
// 관찰 문구는 일반적인 정성적 결과입니다. 방향 판정의 참고값은 ChemCore 규칙으로 계산합니다.

import ChemCore
import Foundation

/// 코발트 용액의 색 전이(분홍 → 보라 → 파랑)를 방울 수로 이어 보여 주는 추정 모델.
enum CobaltTransition {
    // ponytail: 방울 수 기준값이 없어 둔 추정 상수(선형 보간). 측정한 방울 수나 실험 조건을 확보하면 이 상수와 blueFraction만 교체.
    static let blueDrops = 20.0, pinkDrops = 20.0
    static let dropsRange = 1.0...40.0

    static let pink = LabBenchColor(236, 160, 182), violet = LabBenchColor(150, 108, 186), blue = LabBenchColor(58, 92, 204)

    /// 0은 분홍, 1은 파랑. 진한 HCl을 넣으면 파랑 쪽으로, 증류수를 넣으면 분홍 쪽으로 움직입니다.
    static func blueFraction(hclDrops: Double?, waterDrops: Double?) -> Double {
        let t = min(max((hclDrops ?? 0) / blueDrops, 0), 1)
        return waterDrops.map { max(t - $0 / pinkDrops, 0) } ?? t
    }

    static func color(_ t: Double) -> LabBenchColor {
        t <= 0.5 ? pink.mixed(with: violet, t * 2) : violet.mixed(with: blue, (t - 0.5) * 2)
    }

    static func colorName(_ t: Double) -> String { t < 0.25 ? "분홍" : t < 0.75 ? "보라색" : "파랑" }
}

extension LabBenchDefinition {
    private enum Tone {
        static let orange = LabBenchColor(244, 166, 92), deepRed = LabBenchColor(190, 52, 44)
        static let nearClear = LabBenchColor(236, 238, 236), milk = LabBenchColor(246, 245, 240)
        static let lightPink = LabBenchColor(244, 190, 212)
    }

    private static func reference(_ stress: EquilibriumStress, endothermic: Bool? = nil) -> String? {
        (try? equilibriumShift(stress, forwardIsEndothermic: endothermic))?.rawValue
    }

    private static let directions = ["정반응", "역반응"]

    private static func judge(_ id: String, _ title: String, reference: String?, options: [String] = directions) -> LabBenchStep {
        .init(id: id, title: title, detail: "관찰한 색·침전을 바탕으로 직접 판정합니다. 규칙 계산값은 기록 창에 나란히 표시됩니다.",
              control: .choice(.init(key: id, label: "판정", options: options)), reference: reference)
    }

    /// 한 방울씩 넣는 적가. 정해진 방울 수(범위)에서만 기록할 수 있습니다.
    private static func drops(_ key: String, _ label: String, _ count: ClosedRange<Int>) -> LabBenchStep.Control {
        .dose(.drops(key: key, label: label, count: count))
    }

    /// 코발트 색 전이를 방울마다 보며 정한 색이 될 때까지 넣는 적가(추정 모델). 40방울을 넘길 수 없습니다.
    private static func transition(_ key: String, _ label: String, reached: @escaping (LabBenchState) -> Bool, goal: String) -> LabBenchStep.Control {
        var dose = LabBenchStep.Dose(key: key, label: label, unit: "방울", amount: 1, maximum: CobaltTransition.dropsRange.upperBound)
        dose.ready = { state in
            reached(state) ? nil : "\(goal) 때까지 넣어야 기록할 수 있습니다 (지금 \(Int(state.inputs[key] ?? 0))방울)"
        }
        return .dose(dose)
    }

    /// 코발트 용액의 파랑 정도: 방울을 넣을 때마다(기록 전에도) inputs의 방울 수로 계산합니다.
    private static func cobalt(_ state: LabBenchState) -> Double {
        CobaltTransition.blueFraction(hclDrops: state.inputs["e2-hcl-drops"], waterDrops: state.inputs["e2-water-drops"])
    }

    /// 시험관 첨가 방울 수. 방울 수 키가 없던 이전 저장본은 단계 완료를 정해진 방울 수(full)로 읽습니다.
    private static func added(_ state: LabBenchState, step: String, key: String, full: Double) -> Double {
        state.inputs[key] ?? (state.done.contains(step) ? full : 0)
    }

    private static func reagent(_ id: String, _ name: String, _ detail: String? = nil, symbol: String = "droplet") -> LabBenchItem {
        .init(id: id, name: name, kind: .reagent, thumbnail: .symbol(symbol), source: .handout, detail: detail)
    }

    private static func tool(_ id: String, _ name: String, _ thumbnail: LabBenchItem.Thumbnail) -> LabBenchItem {
        .init(id: id, name: name, kind: .equipment, thumbnail: thumbnail)
    }

    static let equilibrium = LabBenchDefinition(
        week: 8, title: "화학평형과 르샤틀리에 원리", scenarioRaw: "equilibrium-bench",
        basis: .handout, basisDetail: "앱 예시 절차(정성 관찰)", estimated: false,
        items: [
            reagent("fe", "0.1 M Fe(NO₃)₃", "0.1 M HNO₃로 제조"),
            reagent("kscn", "0.1 M KSCN"),
            reagent("na2hpo4", "Na₂HPO₄ 고체", "약수저 끝 소량, 또는 0.1 M 용액 10방울"),
            reagent("agno3", "0.1 M AgNO₃"),
            reagent("cocl2", "0.1 M CoCl₂"),
            reagent("hcl", "진한 HCl", "후드에서 사용"),
            reagent("water", "증류수"),
            reagent("ice", "얼음", symbol: "snowflake"),
            reagent("hotwater", "온수 70~80 ℃", symbol: "thermometer-line"),
            tool("tube", "시험관", .asset("TestTube")),
            tool("rack", "시험관대", .asset("TestTubeRack")).at(0.0, 0.1),
            tool("dropper", "스포이드", .asset("Dropper")),
            tool("beaker100", "100 mL 비커", .asset("Beaker")).at(-0.3, 0.1),
            tool("pipette", "눈금 피펫", .asset("Pipette")),
            tool("rod", "유리막대", .symbol("slash")),
            tool("spatula", "약수저", .asset("LabSpatula")),
            tool("beaker1000", "1000 mL 비커 (얼음물조)", .asset("Beaker")).at(0.56, 0.1),
            tool("beaker300", "300 mL 비커 (온수조)", .asset("Beaker")).at(0.3, 0.1),
            tool("hotplate", "가열판", .asset("HotplateStirrer")),
        ],
        steps: [
            .init(id: "prep-mix", title: "공통 준비: 혼합 용액 만들기",
                  detail: "100 mL 비커에 증류수 약 50 mL를 담고 0.1 M Fe(NO₃)₃ 1 mL와 0.1 M KSCN 1 mL를 넣어 섞습니다.",
                  needs: ["beaker100", "water", "fe", "kscn", "pipette", "rod"], target: "beaker100"),
            .init(id: "prep-split", title: "시험관 5개에 약 5 mL씩 나누기",
                  detail: "1번은 대조군으로 둡니다.", needs: ["tube", "rack", "pipette"], target: "rack"),
            .init(id: "e1-fe", title: "실험 1 · 2번에 Fe(NO₃)₃ 5방울",
                  detail: "「한 방울」을 눌러 5방울을 넣으면 색이 진해집니다. Fe³⁺ 농도를 늘립니다.", needs: ["dropper", "fe"], target: "dropper",
                  control: drops("e1-fe-drops", "Fe(NO₃)₃", 5...5)),
            judge("e1-fe-judge", "2번 시험관 평형 이동 판정", reference: reference(.addReactant)),
            .init(id: "e1-kscn", title: "실험 1 · 3번에 KSCN 5방울",
                  detail: "「한 방울」을 눌러 5방울을 넣으면 색이 진해집니다. SCN⁻ 농도를 늘립니다.", needs: ["dropper", "kscn"], target: "dropper",
                  control: drops("e1-kscn-drops", "KSCN", 5...5)),
            judge("e1-kscn-judge", "3번 시험관 평형 이동 판정", reference: reference(.addReactant)),
            .init(id: "e1-hpo4", title: "실험 1 · 4번에 Na₂HPO₄ 고체 소량",
                  detail: "약수저 끝으로 소량 넣습니다.", needs: ["spatula", "na2hpo4"], target: "spatula"),
            judge("e1-hpo4-judge", "4번 시험관 평형 이동 판정", reference: reference(.removeReactant)),
            .init(id: "e1-ag", title: "실험 1 · 5번에 AgNO₃ 3~5방울",
                  detail: "한 방울씩 넣습니다. 3방울 이상 5방울 이하에서 기록할 수 있습니다.", needs: ["dropper", "agno3"], target: "dropper",
                  control: drops("e1-ag-drops", "AgNO₃", 3...5)),
            judge("e1-ag-judge", "5번 시험관 평형 이동 판정", reference: reference(.removeReactant)),
            .init(id: "e2-co", title: "실험 2 · 0.1 M CoCl₂ 약 3 mL 준비",
                  detail: "시험관에 담으면 분홍색입니다.", needs: ["tube", "rack", "cocl2", "pipette"], target: "rack"),
            .init(id: "e2-hcl", title: "실험 2 · 후드에서 진한 HCl 한 방울씩",
                  detail: "분홍에서 보라를 거쳐 파랑으로 바뀝니다. 방울 수에 따른 색 전이는 교육용 추정 모델이며, 넣은 방울 수는 측정 값이 아닙니다.",
                  needs: ["dropper", "hcl"], target: "dropper",
                  control: transition("e2-hcl-drops", "진한 HCl", reached: { CobaltTransition.colorName(cobalt($0)) == "파랑" }, goal: "파란색이 될")),
            judge("e2-hcl-judge", "진한 HCl 첨가 평형 이동 판정", reference: reference(.addReactant)),
            .init(id: "e2-water", title: "실험 2 · 증류수 한 방울씩",
                  detail: "파랑에서 보라를 거쳐 분홍으로 돌아옵니다. 방울 수에 따른 색 전이는 교육용 추정 모델입니다.",
                  needs: ["dropper", "water"], target: "dropper",
                  control: transition("e2-water-drops", "증류수", reached: { CobaltTransition.colorName(cobalt($0)) == "분홍" }, goal: "분홍으로 돌아올")),
            judge("e2-water-judge", "증류수 첨가 평형 이동 판정", reference: reference(.removeReactant)),
            .init(id: "e2-ag", title: "(선택) 실험 2 · 분홍~보라 용액에 AgNO₃ 몇 방울",
                  detail: "침전과 색을 직접 관찰해 기록합니다. 방향 판정은 이 선택 단계에서 생략합니다.",
                  needs: ["dropper", "agno3"], target: "dropper", optional: true),
            .init(id: "e3-make", title: "실험 3 · 보라색 용액 약 9 mL 제조",
                  detail: "실험 2의 조작으로 보라색 CoCl₂ 용액을 만듭니다.",
                  needs: ["tube", "pipette", "cocl2", "hcl", "water"], target: "tube"),
            .init(id: "e3-split", title: "실험 3 · 시험관 3개에 약 3 mL씩 나누기",
                  detail: "하나는 실온 기준으로 둡니다.", needs: ["tube", "rack", "pipette"], target: "rack"),
            .init(id: "e3-warm", title: "실험 3 · 70~80 ℃ 온수조에 3~5분",
                  detail: "한 시험관을 온수조에 담급니다.", needs: ["beaker300", "hotplate", "hotwater"], target: "beaker300"),
            .init(id: "e3-ice", title: "실험 3 · 얼음물조에 3~5분",
                  detail: "다른 시험관을 얼음물조에 담급니다.", needs: ["beaker1000", "ice", "water"], target: "beaker1000"),
            .init(id: "e3-compare", title: "실험 3 · 세 시험관의 색 비교",
                  detail: "실온 · 온수조 · 얼음물조의 색을 견줍니다."),
            judge("e3-heat-judge", "가열 평형 이동 판정", reference: reference(.heat, endothermic: true)),
            judge("e3-cool-judge", "냉각 평형 이동 판정", reference: reference(.cool, endothermic: true)),
            // 정반응이 흡열: 가열하면 파랑(정반응)으로 이동한다는 위 관찰에서 나오는 결론.
            judge("e3-enthalpy-judge", "정반응은 흡열인가 발열인가", reference: "흡열", options: ["흡열", "발열"]),
            .init(id: "e3-swap", title: "실험 3 · 가역성 확인: 서로 바꿔 담그기",
                  detail: "온수조의 시험관은 얼음물조로, 얼음물조의 시험관은 온수조로 옮깁니다.",
                  needs: ["beaker300", "beaker1000", "hotplate", "hotwater", "ice"], target: "beaker300"),
            .init(id: "e3-fescn", title: "(선택) FeSCN²⁺ 용액을 온수에서 가열",
                  detail: "색 변화를 직접 관찰해 기록합니다. 방향 판정은 이 선택 단계에서 생략합니다.",
                  needs: ["tube", "beaker300", "hotplate", "hotwater"], target: "beaker300", optional: true),
        ],
        observe: { state in
            let has = { (id: String) in state.done.contains(id) }
            var rows: [LabBenchObservation] = []
            func add(_ id: String, _ title: String, _ text: String, estimated: Bool = false) {
                rows.append(.init(id: id, title: title, text: text, estimated: estimated))
            }
            if has("prep-mix") { add("mix", "혼합 용액", "연한 주황~적갈색 · 침전 없음") }
            if has("prep-split") { add("t1", "1번 시험관 (대조군)", "주황색 · 침전 없음") }
            if has("e1-fe") { add("t2", "2번 시험관 (Fe(NO₃)₃ 5방울)", "1번보다 진한 적색 · 침전 없음") }
            if has("e1-kscn") { add("t3", "3번 시험관 (KSCN 5방울)", "1번보다 진한 적색 · 침전 없음") }
            if has("e1-hpo4") {
                add("t4", "4번 시험관 (Na₂HPO₄ 고체)", "주황색이 거의 사라짐(무색에 가깝고 약간 탁함) · 바닥에 흰색 고체")
            }
            if has("e1-ag") {
                let count = state.inputs["e1-ag-drops"].map { " \(Int($0))방울" } ?? ""
                add("t5", "5번 시험관 (AgNO₃\(count))", "주황색이 사라짐(우윳빛 흰색) · 흰색 침전(전체가 탁함)")
            }
            if has("e2-co") { add("co0", "CoCl₂ 용액", "연분홍") }
            if has("e2-hcl") {
                let hcl = state.inputs["e2-hcl-drops"]
                let t = CobaltTransition.blueFraction(hclDrops: hcl, waterDrops: nil)
                add("co1", "진한 HCl \(hcl.map { "\(Int($0))방울 후" } ?? "첨가 후")", CobaltTransition.colorName(t), estimated: true)
            }
            if has("e2-water") {
                let water = state.inputs["e2-water-drops"]
                let t = CobaltTransition.blueFraction(hclDrops: state.inputs["e2-hcl-drops"], waterDrops: water)
                add("co2", "증류수 \(water.map { "\(Int($0))방울 후" } ?? "첨가 후")", CobaltTransition.colorName(t), estimated: true)
            }
            if has("e2-ag") { add("co3", "AgNO₃ (선택)", "침전·색은 직접 관찰해 기록하세요. 이 단계는 예시 관찰값이 없어 모의 값을 제공하지 않습니다.") }
            if has("e3-make") { add("mix3", "보라색 용액 약 9 mL", "보라색") }
            if has("e3-split") { add("rt", "실온 기준 시험관", "보라빛이 약간 도는 연분홍") }
            if has("e3-warm") { add("hot", "온수조 (70~80 ℃)", "파랑") }
            if has("e3-ice") { add("cold", "얼음물조", "분홍") }
            if has("e3-compare") { add("cmp", "색 비교", "온수조 파랑 · 실온 보라빛이 약간 도는 연분홍 · 얼음물조 분홍") }
            if has("e3-swap") {
                add("swap-hot", "온수조 → 얼음물조로 옮김", "분홍")
                add("swap-cold", "얼음물조 → 온수조로 옮김", "파랑")
            }
            if has("e3-fescn") { add("fescn", "FeSCN²⁺ 용액 가열 (선택)", "색 변화는 직접 관찰해 기록하세요. 이 단계는 예시 관찰값이 없어 모의 값을 제공하지 않습니다.") }
            return rows
        },
        vessels: { state in
            let has = { (id: String) in state.done.contains(id) }
            func tube(_ id: String, _ label: String, _ color: LabBenchColor, _ name: String,
                      cloudy: Bool = false, precipitate: Bool = false, estimated: Bool = false) -> LabBenchVessel {
                .init(id: id, label: label, color: color, colorName: name, cloudy: cloudy,
                      precipitate: precipitate, estimated: estimated,
                      itemID: ["hot": "beaker300", "cold": "beaker1000", "mix": "beaker100"][id] ?? "rack")
            }
            if has("e3-split") {
                let swapped = has("e3-swap")
                let hot = swapped ? (Tone.lightPink, "분홍", "온수조 → 얼음물조")
                    : has("e3-warm") ? (CobaltTransition.blue, "파랑", "온수조 70~80 ℃")
                    : (CobaltTransition.violet, "보라색", "온수조 (담그기 전)")
                let cold = swapped ? (CobaltTransition.blue, "파랑", "얼음물조 → 온수조")
                    : has("e3-ice") ? (Tone.lightPink, "분홍", "얼음물조")
                    : (CobaltTransition.violet, "보라색", "얼음물조 (담그기 전)")
                return [tube("rt", "실온 기준", CobaltTransition.pink.mixed(with: CobaltTransition.violet, 0.2), "보라빛이 약간 도는 연분홍"),
                        tube("hot", hot.2, hot.0, hot.1), tube("cold", cold.2, cold.0, cold.1)]
            }
            if has("e3-make") { return [tube("mix3", "보라색 용액", CobaltTransition.violet, "보라색")] }
            if has("e2-co") {
                // 방울을 넣을 때마다(기록 전에도) 용액 색이 바뀝니다.
                let t = cobalt(state)
                let touched = (state.inputs["e2-hcl-drops"] ?? 0) > 0
                return [tube("co", "CoCl₂ 용액", touched ? CobaltTransition.color(t) : Tone.lightPink,
                             touched ? CobaltTransition.colorName(t) : "연분홍", estimated: touched)]
            }
            if has("prep-split") {
                let reddening = { (id: String, step: String, key: String, label: String) -> LabBenchVessel in
                    let n = added(state, step: step, key: key, full: 5)
                    guard n > 0 else { return tube(id, label, Tone.orange, "주황색") }
                    guard n < 5 else { return tube(id, label, Tone.deepRed, "진한 적색") }
                    return tube(id, label, Tone.orange.mixed(with: Tone.deepRed, n / 5), "주황색에서 적색으로 (\(Int(n))/5방울)")
                }
                let ag = added(state, step: "e1-ag", key: "e1-ag-drops", full: 3)
                return [
                    tube("t1", "1번 (대조군)", Tone.orange, "주황색"),
                    reddening("t2", "e1-fe", "e1-fe-drops", "2번"),
                    reddening("t3", "e1-kscn", "e1-kscn-drops", "3번"),
                    has("e1-hpo4") ? tube("t4", "4번", Tone.nearClear, "무색에 가까움", cloudy: true, precipitate: true)
                        : tube("t4", "4번", Tone.orange, "주황색"),
                    ag >= 3 ? tube("t5", "5번", Tone.milk, "우윳빛 흰색", cloudy: true, precipitate: true)
                        : ag > 0 ? tube("t5", "5번", Tone.orange.mixed(with: Tone.milk, ag / 3), "주황색이 옅어지는 중 (\(Int(ag))방울)", cloudy: true)
                        : tube("t5", "5번", Tone.orange, "주황색"),
                ]
            }
            if has("prep-mix") {
                return [.init(id: "mix", label: "100 mL 비커", shape: .beaker, color: Tone.orange, colorName: "연한 주황~적갈색", itemID: "beaker100")]
            }
            return []
        })
}
