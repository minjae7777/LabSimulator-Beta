// LabBenchMetalReactivity.swift
// 12주차 금속 반응성. 근거는 일반 화학 실험 원리의 4단계 방법 요약과 자발 조건(ΔE° = E°cathode − E°anode > 0)입니다.
// 반응 여부는 문헌 표준환원전위로 ChemCore가 계산하고, 석출·색 변화 서술은 일반적인 정성 서술(추정)입니다.

import ChemCore
import Foundation

enum MetalReactivityModel {
    // ponytail: 일반 문헌값(확인 필요)과 정성 서술(추정). 실제 실험의 값을 확인하면 이 표만 교체.
    static let metalPotential: [String: Double] = ["Mg": -2.37, "Zn": -0.76, "Cu": 0.34]
    static let ions: [(id: String, name: String, ion: String, potential: Double)] = [
        ("znso4", "ZnSO₄", "Zn", -0.76), ("cuso4", "CuSO₄", "Cu", 0.34), ("agno3", "AgNO₃", "Ag", 0.80),
    ]
    static let potentialNote = "표준환원전위(문헌값, 확인 필요): Mg²⁺/Mg −2.37 V, Zn²⁺/Zn −0.76 V, Cu²⁺/Cu +0.34 V, Ag⁺/Ag +0.80 V"

    struct Combo {
        let id: String, metal: String, solution: String
        /// 반응할 때의 석출물과 용액 변화 서술.
        let deposit: String, solutionChange: String?
        var ionPotential: Double { ions.first { $0.id == solution }!.potential }
        var solutionName: String { ions.first { $0.id == solution }!.name }
        var title: String { "\(metal) – \(solutionName)" }
    }

    static let combos: [Combo] = [
        .init(id: "zn-cuso4", metal: "Zn", solution: "cuso4", deposit: "붉은 갈색 구리", solutionChange: "파란색이 옅어짐"),
        .init(id: "zn-agno3", metal: "Zn", solution: "agno3", deposit: "은회색 은", solutionChange: nil),
        .init(id: "cu-znso4", metal: "Cu", solution: "znso4", deposit: "", solutionChange: nil),
        .init(id: "cu-agno3", metal: "Cu", solution: "agno3", deposit: "은회색 은", solutionChange: "용액이 푸른빛을 띰"),
        .init(id: "mg-znso4", metal: "Mg", solution: "znso4", deposit: "회색 아연", solutionChange: nil),
        .init(id: "mg-cuso4", metal: "Mg", solution: "cuso4", deposit: "붉은 갈색 구리", solutionChange: "파란색이 옅어짐"),
        .init(id: "mg-agno3", metal: "Mg", solution: "agno3", deposit: "은회색 은", solutionChange: nil),
    ]

    static let judgeOptions = ["반응함", "반응 안 함"]
    static func judgeID(_ combo: Combo) -> String { "\(combo.id)-judge" }
    static func reference(_ combo: Combo) -> String { reacts(combo) ? judgeOptions[0] : judgeOptions[1] }

    static func reacts(_ combo: Combo) -> Bool {
        (try? displaces(metalPotential: metalPotential[combo.metal] ?? .nan, ionPotential: combo.ionPotential)) ?? false
    }

    static func text(_ combo: Combo) -> String {
        guard reacts(combo) else { return "반응 안 함 · 변화 없음" }
        return (["반응함 · 금속 표면에 \(combo.deposit) 석출"] + [combo.solutionChange].compactMap { $0 }).joined(separator: " · ")
    }

    /// 전위가 낮은 금속이 더 반응성이 큽니다.
    static var reference: String {
        let all = metalPotential.map { ($0.key, $0.value) } + [("Ag", 0.80)]
        return all.sorted { $0.1 < $1.1 }.map(\.0).joined(separator: " > ")
    }
}

extension LabBenchDefinition {
    private static func combo(_ combo: MetalReactivityModel.Combo) -> [LabBenchStep] {
        [.init(id: combo.id, title: "\(combo.title) · 금속 조각을 시험관에 담그기",
               detail: "시험관의 \(combo.solutionName) 용액에 \(combo.metal) 조각을 담급니다. 담근 뒤 표면과 용액의 변화를 관찰 기록 창에서 봅니다.",
               needs: ["tube", "rack", combo.solution, combo.metal.lowercased()], target: combo.metal.lowercased(), action: "담그기"),
         .init(id: MetalReactivityModel.judgeID(combo), title: "\(combo.title) · 관찰한 변화로 반응 여부 기록",
               detail: "석출물이나 색 변화가 보이면 반응함, 변화가 없으면 반응 안 함으로 직접 기록합니다. 참고 방향은 표준환원전위로 계산한 값이며 기록 창에 나란히 표시됩니다.",
               control: .choice(.init(key: MetalReactivityModel.judgeID(combo), label: "반응 여부", options: MetalReactivityModel.judgeOptions)),
               reference: MetalReactivityModel.reference(combo))]
    }

    private static func prep(_ ion: (id: String, name: String, ion: String, potential: Double)) -> LabBenchStep {
        .init(id: "prep-\(ion.id)", title: "\(ion.name) 용액을 시험관에 준비",
              detail: "용액 농도는 정해져 있지 않아 표기하지 않습니다. \(MetalReactivityModel.potentialNote)",
              needs: ["tube", "rack", ion.id], target: "rack", action: "담기")
    }

    static let metalReactivity = LabBenchDefinition(
        week: 12, title: "금속의 반응성 서열 결정", scenarioRaw: "metal-reactivity",
        basis: .lecture, basisDetail: "일반 화학 실험 원리에 따른 예시 구성", estimated: true,
        items: [
            benchItem("znso4", "ZnSO₄ 용액", .reagent, .symbol("droplet"), .lecture),
            benchItem("cuso4", "CuSO₄ 용액", .reagent, .symbol("droplet"), .lecture),
            benchItem("agno3", "AgNO₃ 용액", .reagent, .symbol("droplet"), .lecture),
            benchItem("zn", "Zn 조각", .reagent, .symbol("square"), .lecture),
            benchItem("cu", "Cu 조각", .reagent, .symbol("square"), .lecture),
            benchItem("mg", "Mg 조각", .reagent, .symbol("square"), .lecture),
            benchItem("tube", "시험관", .equipment, .asset("TestTube"), .lecture).at(0.26, 0.1),
            benchItem("rack", "시험관대", .equipment, .asset("TestTubeRack"), .lecture).at(0.0, 0.1),
        ],
        steps: MetalReactivityModel.ions.map { prep($0) } + MetalReactivityModel.combos.flatMap { combo($0) } + [
            benchJudge("judge-order", "금속 반응성 서열 판정",
                       options: ["Mg > Zn > Cu > Ag", "Zn > Mg > Cu > Ag", "Ag > Cu > Zn > Mg", "Mg > Cu > Zn > Ag"],
                       reference: MetalReactivityModel.reference),
        ],
        observe: { state in
            let has = { (id: String) in state.done.contains(id) }
            var out = LabBenchRows()
            let done = MetalReactivityModel.combos.filter { has($0.id) }
            for item in done { out.add(item.id, item.title, MetalReactivityModel.text(item)) }
            if !done.isEmpty {
                let lines = done.map { item -> String in
                    let delta = item.ionPotential - (MetalReactivityModel.metalPotential[item.metal] ?? 0)
                    let mine = state.choices[MetalReactivityModel.judgeID(item)].map { "내 기록 \($0) · " } ?? ""
                    return "\(item.title) · \(mine)계산 \(MetalReactivityModel.reacts(item) ? "반응함" : "반응 안 함") (ΔE° \(delta > 0 ? "+" : "")\(fixed(delta, 2)) V)"
                }
                out.add("table", "반응 여부 표", lines.joined(separator: "\n") + "\n" + MetalReactivityModel.potentialNote,
                        computed: true, estimated: false)
            }
            return out.rows
        },
        vessels: { state in
            func tube(_ id: String, _ label: String, _ color: LabBenchColor, _ name: String) -> LabBenchVessel? {
                state.done.contains("prep-\(id)") ? .init(id: id, label: label, color: color, colorName: name, estimated: true, itemID: "rack") : nil
            }
            return [tube("znso4", "ZnSO₄", LabBenchColor(236, 238, 236), "무색"),
                    tube("cuso4", "CuSO₄", LabBenchColor(70, 130, 200), "파랑"),
                    tube("agno3", "AgNO₃", LabBenchColor(236, 238, 236), "무색")].compactMap { $0 }
        })
}
