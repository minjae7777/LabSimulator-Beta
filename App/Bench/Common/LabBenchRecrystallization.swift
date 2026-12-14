// LabBenchRecrystallization.swift
// 11주차 재결정. 근거는 일반 화학 실험 원리의 4단계 방법 요약과 공식(회수율 = 재결정 후 질량 / 초기 질량 × 100)이며,
// 시료·용매의 종류와 수치는 없습니다. 실제 물질명을 쓰지 않고 가상의 용해도로 경향만 보여 줍니다.

import ChemCore
import Foundation

enum RecrystallizationModel {
    // ponytail: 가상 시료·용매의 추정 파라미터. 실제 실험 조건을 확인하면 이 상수와 모델식만 교체.
    static let crudeGrams = 2.00, pureGrams = 1.90, impurityGrams = 0.10
    static let hotSolubility = 0.20, coldSolubility = 0.02
    static let volumes = 5.0...30.0
    static let slow = "서서히 실온까지 식힌 뒤 얼음중탕", fast = "곧바로 얼음중탕"

    static var minimumML: Double { pureGrams / hotSolubility }

    static func dissolved(_ volume: Double) -> Double { min(pureGrams, hotSolubility * volume) }

    static func recovered(volume: Double, cooling: String) -> Double {
        max(dissolved(volume) - coldSolubility * volume, 0) + (cooling == fast ? impurityGrams : 0)
    }
}

extension LabBenchDefinition {
    static let recrystallization = LabBenchDefinition(
        week: 11, title: "재결정을 이용한 고체 물질의 분리·정제", scenarioRaw: "recrystallization",
        basis: .lecture, basisDetail: "일반 화학 실험 원리에 따른 예시 구성", estimated: true,
        items: [
            benchItem("crude", "조 시료 (가상)", .reagent, .symbol("grid-3x3"), .appDefault),
            benchItem("solvent", "용매 (가상)", .reagent, .symbol("droplet"), .appDefault),
            benchItem("flask", "삼각플라스크", .equipment, .asset("Erlenmeyer250mL"), .appDefault),
            benchItem("hotplate", "가열판", .equipment, .asset("HotplateStirrer"), .appDefault),
            benchItem("funnel", "깔때기 (중력여과)", .equipment, .asset("Funnel"), .lecture),
            benchItem("filter", "거름종이", .equipment, .asset("FilterPaper"), .lecture),
            benchItem("vacuum", "감압플라스크 (감압여과)", .equipment, .asset("VacuumFlask"), .lecture),
            benchItem("icebath", "얼음중탕", .equipment, .asset("IceBath"), .lecture),
            benchItem("oilbath", "오일중탕", .equipment, .asset("OilBath"), .lecture),
            benchItem("thermometer", "온도계", .equipment, .asset("Thermometer"), .appDefault),
            benchItem("balance", "전자저울", .equipment, .asset("ElectronicBalance"), .appDefault),
        ],
        steps: [
            .init(id: "weigh", title: "조 시료 칭량",
                  detail: "시료·용매가 정해져 있지 않아 가상의 용해도 값으로 경향만 보여 줍니다. 조 시료 2.00 g(추정).",
                  needs: ["crude", "balance"], target: "balance"),
            .init(id: "dissolve", title: "뜨거운 용매에 완전히 용해 (용매 부피 입력)",
                  detail: "최소량의 뜨거운 용매에 녹입니다. 용매 부피는 5~30 mL(추정 조건)에서 고릅니다. 가상의 용해도 값으로 경향만 보여 줍니다.",
                  needs: ["solvent", "flask", "hotplate"], target: "flask",
                  control: benchQuantity("volume", "용매 부피", "mL", RecrystallizationModel.volumes, step: 1, 10)),
            .init(id: "hotfilter", title: "(선택) 뜨거운 상태에서 불용성 불순물 중력여과",
                  detail: "필요할 때만 합니다. 녹지 않은 순물질은 여과지에 남아 손실됩니다(추정).",
                  needs: ["funnel", "filter", "flask"], target: "funnel", optional: true),
            .init(id: "cool", title: "여액 냉각 방법 선택",
                  detail: "너무 빨리 냉각하면 불순물이 함께 포집되어 순도가 낮아집니다.",
                  needs: ["icebath"], target: "icebath",
                  control: .choice(.init(key: "cooling", label: "냉각 방법",
                                         options: [RecrystallizationModel.slow, RecrystallizationModel.fast], judgment: false))),
            .init(id: "vacuum", title: "감압여과로 결정 분리, 소량의 찬 용매로 세척",
                  detail: "결정을 거르고 찬 용매를 조금만 씁니다.", needs: ["vacuum", "filter", "solvent"], target: "vacuum"),
            .init(id: "dry", title: "건조 후 칭량", detail: "회수한 결정의 질량을 잽니다.", needs: ["balance"], target: "balance"),
            .init(id: "yield", title: "회수율 계산 (ƒ)",
                  detail: "회수율(%) = 재결정 후 질량 / 초기 질량 × 100"),
            .init(id: "melt", title: "녹는점 측정 (오일중탕, 분당 1~2 ℃ 가열)",
                  detail: "순물질은 좁은 범위(1~2 ℃)에서 녹지만 불순물이 있으면 범위가 넓어지고 낮아집니다. 절대 온도는 표시하지 않습니다.",
                  needs: ["oilbath", "thermometer"], target: "oilbath"),
            benchJudge("judge-purity", "순도 평가", options: ["순도가 높다", "불순물이 섞였다"]),
        ],
        observe: { state in
            let has = { (id: String) in state.done.contains(id) }
            var out = LabBenchRows()
            let volume = state.inputs["volume"] ?? 0, cooling = state.choices["cooling"] ?? ""
            let model = RecrystallizationModel.self
            if has("weigh") {
                out.add("weigh", "조 시료 (가상)", "2.00 g")
                out.add("notice", "가상 시료·용매", "시료·용매가 정해져 있지 않아 가상의 용해도 값으로 경향만 보여 줍니다")
            }
            if has("dissolve") {
                let left = model.pureGrams - model.dissolved(volume)
                out.add("dissolve", "뜨거운 용매 \(Int(volume)) mL",
                        left > 1e-9 ? "완전히 녹지 않음 · 녹지 않은 순물질 \(fixed(left, 2)) g" : "완전히 녹음")
            }
            if has("hotfilter") {
                let left = model.pureGrams - model.dissolved(volume)
                out.add("hotfilter", "열 중력여과 (선택)",
                        left > 1e-9 ? "녹지 않은 순물질 \(fixed(left, 2)) g이 여과지에 남아 손실" : "여과지에 남은 순물질 없음")
            }
            if has("cool") { out.add("cool", "냉각", cooling) }
            if has("vacuum") { out.add("vacuum", "감압여과·세척", "결정을 분리했습니다") }
            let mass = model.recovered(volume: volume, cooling: cooling)
            if has("dry") { out.add("dry", "회수 질량", "\(fixed(mass, 2)) g") }
            if has("yield"), let percent = try? percentYield(actualGrams: mass, theoreticalGrams: model.crudeGrams) {
                out.add("yield", "회수율", "\(fixed(percent, 1)) %", computed: true)
            }
            if has("melt") {
                let pure = cooling != model.fast
                out.add("melt", "녹는점 범위", pure ? "좁은 범위(1~2 ℃)에서 녹음" : "범위가 넓어지고 낮아짐")
                out.add("purity-ref", "순도 참고", pure ? "순도가 높다" : "불순물이 섞였다", computed: true)
            }
            return out.rows
        },
        vessels: { _ in [] })
}
