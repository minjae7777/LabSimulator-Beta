// LabBenchActions.swift
// 컨트롤이 없는 한 번짜리 단계(Control.perform)의 동작 이름. 단계의 제목·설명에 이미 있는 동사에서 가져오며 새 절차를 만들지 않습니다.
// 조작 창의 버튼과 접근성 라벨이 이 이름을 씁니다. 단계의 action 값이 있으면 그것이 우선합니다.

import Foundation

extension LabBenchDefinition {
    /// id가 같아도 주차마다 뜻이 다른 단계가 있어 주차별로 둡니다. 2·5·7주차의 반복 id는 접두어·접미어 규칙으로 처리합니다.
    private static let actionNames: [Int: [String: String]] = [
        2: ["tare": "영점 맞추기"],
        3: [StoichiometryBench.errorsStep: "오차 정하기", "dissolve": "용해", "mix": "혼합", "filter": "여과", "wash": "세척",
            "weigh": "칭량", "yield": "계산"],
        5: ["fill": "채우기", "errors": "오차 정하기", "compare": "계산"],
        6: ["mix": "혼합", "compare": "계산"],
        7: ["s-dissolve": "용해", "s-fill": "채우기", "s-read": "눈금 읽기", "s-calc": "계산", "h-aliquot": "혼합",
            "h-read": "눈금 읽기", "h-calc": "계산", "errors": "오차 정하기", "compare": "비교"],
        8: ["prep-mix": "혼합", "prep-split": "나누어 담기", "e1-hpo4": "넣기", "e2-co": "담기", "e2-ag": "넣기", "e3-make": "혼합",
            "e3-split": "나누어 담기", "e3-warm": "담그기", "e3-ice": "담그기", "e3-compare": "색 비교", "e3-swap": "옮기기",
            "e3-fescn": "가열"],
        9: ["k-fit": "계산"],
        10: ["ccal": "계산", "qdh": "계산", "compare": "비교"],
        11: ["weigh": "칭량", "hotfilter": "여과", "vacuum": "여과", "dry": "건조", "yield": "계산", "melt": "가열"],
        13: ["theory": "계산", "collect": "포집", "correct": "계산"],
    ]

    /// 조작 버튼의 이름. 판정·계산처럼 실험대 조작이 아닌 단계(target 없음)도 같은 표에서 "계산"·"비교" 등으로 붙습니다.
    func actionName(_ step: LabBenchStep) -> String {
        if let action = step.action { return action }
        let id = step.id
        if let name = Self.actionNames[week]?[id] { return name }
        switch week {
        case 2: return id.hasPrefix("fill-") ? "채우기" : id.hasPrefix("summary-") ? "계산" : "저울 읽기"
        case 5: return id.hasSuffix("-sample") ? "분취" : "눈금 읽기"
        case 12: return "담그기"
        default: return "수행"
        }
    }
}
