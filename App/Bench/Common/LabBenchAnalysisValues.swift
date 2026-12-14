// LabBenchAnalysisValues.swift
// 실험대 모의 결과를 분석 템플릿 입력으로 옮기는 대응표(F4-1). 값은 각 주차 정의의 계산 함수·상수에서 숫자 그대로 가져오며
// 관찰 문자열을 다시 해석하지 않습니다. 옮겨진 값은 분석 세션에 kind == simulated 로만 저장됩니다(실측 칸·계산·보고서에 들어가지 않음).

import ChemCore
import Foundation

struct LabBenchAnalysisValue: Equatable {
    /// 템플릿의 inputs.key · group · trials(1부터)와 정확히 같아야 합니다.
    let key: String
    let group: String
    let trial: Int
    var number: Double?
    var text: String?
    var unit = ""
    /// true이면 교육용 추정 모델(앱 기본값)로 만든 값입니다(8주차 코발트 색 전이 등).
    var estimated = false
}

enum EquilibriumAnalysis {
    /// 시험관 1~5의 첨가 물질·색·침전. 실험대의 관찰 문구(t1~t5)는 "색 · 침전"으로 같은 문구를 씁니다(테스트가 일치를 확인).
    static let tubes: [(id: String, step: String, addition: String, color: String, precipitate: String, judge: String?)] = [
        ("t1", "prep-split", "없음 (기준)", "주황색", "없음", nil),
        ("t2", "e1-fe", "Fe(NO₃)₃ 5방울", "1번보다 진한 적색", "없음", "e1-fe-judge"),
        ("t3", "e1-kscn", "KSCN 5방울", "1번보다 진한 적색", "없음", "e1-kscn-judge"),
        ("t4", "e1-hpo4", "Na₂HPO₄ (고체, 약수저 끝 소량)", "주황색이 거의 사라짐(무색에 가깝고 약간 탁함)", "바닥에 흰색 고체", "e1-hpo4-judge"),
        ("t5", "e1-ag", "AgNO₃", "주황색이 사라짐(우윳빛 흰색)", "흰색 침전(전체가 탁함)", "e1-ag-judge"),
    ]
}

extension LabBenchDefinition {
    /// 이 대응표가 전제하는 분석 템플릿의 최소 버전. 8주차는 version 2(표 2–4 구성)부터이며,
    /// 이전 버전(v1) 사본 세션은 구성이 달라 불러오지 않습니다(변환·덮어쓰기 없음).
    var analysisTemplateVersion: Int { week == 8 ? 2 : 1 }

    /// 분석 세션의 "실험대 모의 결과 불러오기" 대상 주차.
    var importsToAnalysis: Bool { (8...13).contains(week) }

    /// 완료한 모의 상태에서 분석 템플릿으로 보낼 값. 대응이 분명하지 않은 주차(2·3·5·6·7)는 빈 목록입니다.
    func analysisValues(_ state: LabBenchState) -> [LabBenchAnalysisValue] {
        let has = { (id: String) in state.done.contains(id) }
        var out: [LabBenchAnalysisValue] = []
        func text(_ group: String, _ key: String, _ trial: Int, _ value: String, estimated: Bool = false) {
            out.append(.init(key: key, group: group, trial: trial, text: value, estimated: estimated))
        }
        func number(_ group: String, _ key: String, _ trial: Int, _ value: Double, _ unit: String) {
            out.append(.init(key: key, group: group, trial: trial, number: value, unit: unit))
        }
        switch week {
        case 8:
            for (index, tube) in EquilibriumAnalysis.tubes.enumerated() where has(tube.step) {
                let trial = index + 1
                let drops = state.inputs["e1-ag-drops"].map { "\(Int($0))방울" }
                text("concentration", "addition", trial, tube.id == "t5" ? "AgNO₃ " + (drops ?? "") : tube.addition)
                text("concentration", "color", trial, tube.color)
                text("concentration", "precipitate", trial, tube.precipitate)
                if let judge = tube.judge, let shift = state.choices[judge] { text("concentration", "shift", trial, shift) }
            }
            if has("e2-co") {
                text("cobaltConcentration", "operation", 1, "CoCl₂ 수용액 (초기)")
                text("cobaltConcentration", "cobaltColor", 1, "연분홍")
            }
            let hcl = state.inputs["e2-hcl-drops"], water = state.inputs["e2-water-drops"]
            if has("e2-hcl") {
                text("cobaltConcentration", "operation", 2, "진한 HCl 적가")
                text("cobaltConcentration", "amount", 2, hcl.map { "\(Int($0))방울 (모의 입력)" } ?? "—")
                let fraction = CobaltTransition.blueFraction(hclDrops: hcl, waterDrops: nil)
                text("cobaltConcentration", "cobaltColor", 2, CobaltTransition.colorName(fraction), estimated: true)
                if let shift = state.choices["e2-hcl-judge"] { text("cobaltConcentration", "cobaltShift", 2, shift) }
            }
            if has("e2-water") {
                text("cobaltConcentration", "operation", 3, "증류수 적가")
                text("cobaltConcentration", "amount", 3, water.map { "\(Int($0))방울 (모의 입력)" } ?? "—")
                let fraction = CobaltTransition.blueFraction(hclDrops: hcl, waterDrops: water)
                text("cobaltConcentration", "cobaltColor", 3, CobaltTransition.colorName(fraction), estimated: true)
                if let shift = state.choices["e2-water-judge"] { text("cobaltConcentration", "cobaltShift", 3, shift) }
            }
            // 선택 단계(e2-ag, e3-fescn)는 보고서에 관찰 기록이 없어 모의 값을 만들지 않습니다.
            let temperature: [(trial: Int, step: String, condition: String, color: String, judge: String?)] = [
                (1, "e3-split", "실온 기준", "보라빛이 약간 도는 연분홍", nil),
                (2, "e3-warm", "온수조", "파랑", "e3-heat-judge"),
                (3, "e3-ice", "얼음물조", "분홍", "e3-cool-judge"),
                (4, "e3-swap", "온수→얼음물", "분홍", nil),
                (5, "e3-swap", "얼음물→온수", "파랑", nil),
            ]
            for row in temperature where has(row.step) {
                text("temperature", "condition", row.trial, row.condition)
                text("temperature", "temperatureColor", row.trial, row.color)
                if let judge = row.judge, let shift = state.choices[judge] { text("temperature", "temperatureShift", row.trial, shift) }
            }
        case 9:
            for (index, run) in KineticsModel.concentrationRuns.enumerated() where has(run.id) {
                guard let time = try? KineticsModel.time(run) else { continue }
                number("concentration", "thiosulfate", index + 1, run.thiosulfate, "M")
                number("concentration", "hcl", index + 1, run.acid, "M")
                number("concentration", "temperature", index + 1, KineticsModel.baseCelsius, "℃")
                number("concentration", "time", index + 1, time, "s")
            }
            for (index, celsius) in KineticsModel.temperatures.enumerated() where has("t\(Int(celsius))") {
                guard let time = try? KineticsModel.time(celsius: celsius) else { continue }
                number("temperature", "thiosulfate", index + 1, KineticsModel.baseThiosulfate, "M")
                number("temperature", "hcl", index + 1, KineticsModel.baseAcid, "M")
                number("temperature", "temperature", index + 1, celsius, "℃")
                number("temperature", "time", index + 1, time, "s")
            }
        case 10:
            // 온도는 사용자가 온도계에서 읽어 기록한 값입니다.
            let r = CalorimetryModel.recorded(state)
            if has("cold-read"), let v = r.cold {
                number("calibration", "coldMass", 1, CalorimetryModel.coldML * CalorimetryModel.density, "g")
                number("calibration", "coldTemp", 1, v, "℃")
            }
            if has("hot-read"), let v = r.hot {
                number("calibration", "hotMass", 1, CalorimetryModel.hotML * CalorimetryModel.density, "g")
                number("calibration", "hotTemp", 1, v, "℃")
            }
            if has("mix-read"), let v = r.mix { number("calibration", "finalTemp", 1, v, "℃") }
            if has("start-read"), let v = r.start {
                number("neutralization", "acidVolume", 1, CalorimetryModel.acidML, "mL")
                number("neutralization", "acidConc", 1, CalorimetryModel.molarity, "M")
                number("neutralization", "baseVolume", 1, CalorimetryModel.baseML, "mL")
                number("neutralization", "baseConc", 1, CalorimetryModel.molarity, "M")
                number("neutralization", "initialTemp", 1, v, "℃")
            }
            if has("peak-read"), let v = r.peak { number("neutralization", "maxTemp", 1, v, "℃") }
        case 11:
            let model = RecrystallizationModel.self
            if has("weigh") { number("main", "crudeMass", 1, model.crudeGrams, "g") }
            if has("dry"), let volume = state.inputs["volume"], let cooling = state.choices["cooling"] {
                number("main", "recrystallizedMass", 1, model.recovered(volume: volume, cooling: cooling), "g")
            }
            // 녹는점 범위는 실험대가 절대 온도를 표시하지 않으므로 옮기지 않습니다.
        case 12:
            for (index, combo) in MetalReactivityModel.combos.enumerated() where has(combo.id) {
                let trial = index + 1
                text("combination", "metal", trial, combo.metal)
                text("combination", "solution", trial, combo.solutionName)
                text("combination", "surface", trial, MetalReactivityModel.text(combo), estimated: true)
                // 반응 여부는 사용자가 관찰해 기록한 값입니다(기록 전이면 비워 둡니다).
                if let mine = state.choices[MetalReactivityModel.judgeID(combo)] { text("combination", "reaction", trial, mine) }
            }
        case 13:
            guard let mass = state.inputs["mass"] else { break }
            if has("weigh") { number("main", "mgMass", 1, mass, "g") }
            let celsius = state.inputs["celsius"], mmHg = state.inputs["mmHg"]
            if has("temp"), let celsius { number("main", "labTemp", 1, celsius, "℃") }
            if has("pressure"), let mmHg { number("main", "pressure", 1, mmHg, "mmHg") }
            if has("read-volume"), let reading = state.inputs[GasLawModel.volumeKey] { number("main", "gasVolume", 1, reading, "mL") }
        default: break
        }
        return out
    }
}
