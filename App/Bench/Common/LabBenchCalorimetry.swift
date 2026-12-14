// LabBenchCalorimetry.swift
// 10주차 열량계. 근거는 일반 화학 실험 원리의 4단계 방법 요약과 공식(q = mcΔT, q반응 = −(q용액 + q열량계), ΔH = q반응/n)이며
// 양·농도 수치는 없습니다. 모든 조건과 모의 온도는 교육용 추정값입니다.

import ChemCore
import Foundation

enum CalorimetryModel {
    // ponytail: 수치가 정해져 있지 않아 둔 추정 조건(질량·온도·농도·모의 열량계 상수). 실제 실험 조건을 확인하면 이 상수만 교체.
    static let coldML = 50.0, coldCelsius = 20.0, hotML = 50.0, hotCelsius = 60.0
    static let trueCalorimeterConstant = 20.0
    static let acidML = 50.0, baseML = 50.0, molarity = 1.0, startCelsius = 20.0
    static let resolution = 0.1
    /// 중화열 문헌값(확인 필요) (kJ/mol).
    static let lectureEnthalpy = -57.3
    // 확인되지 않은 일반 문헌값(확인 필요).
    static let specificHeat = 4.18, density = 1.00

    struct Result {
        let cold, hot, mix, ccal, start, peak, deltaT, solutionHeat, calorimeterHeat, reactionHeat, enthalpy, differencePercent: Double
    }

    /// 사용자가 온도계에서 읽어 기록한 다섯 온도(℃).
    struct Readings: Equatable { var cold, hot, mix, start, peak: Double }

    /// 모의 모델이 온도계에 보여 주는 값(0.1 ℃ 분해능). 사용자는 이 표시를 읽어 기록합니다.
    static func shown() throws -> Readings {
        let coldMass = coldML * density, hotMass = hotML * density, mc = specificHeat
        // 혼합 평형: 온수가 잃은 열 = 냉수와 열량계가 얻은 열.
        let mix = (hotMass * mc * hotCelsius + (coldMass * mc + trueCalorimeterConstant) * coldCelsius)
            / (hotMass * mc + coldMass * mc + trueCalorimeterConstant)
        // 중화 최고 온도: q반응 = ΔH·n 이 용액과 열량계를 데운 만큼.
        let moles = molarity * acidML / 1000, solutionMass = (acidML + baseML) * density
        let rise = -lectureEnthalpy * 1000 * moles / (solutionMass * mc + trueCalorimeterConstant)
        func r(_ v: Double) -> Double { LabBenchDefinition.reading(v, resolution: resolution) }
        return .init(cold: r(coldCelsius), hot: r(hotCelsius), mix: r(mix), start: r(startCelsius), peak: r(startCelsius + rise))
    }

    /// 냉수·온수·평형 온도로 구하는 열량계 상수 (J/℃).
    static func ccal(_ r: Readings) throws -> Double {
        try calorimeterConstant(hotMass: hotML * density, hotTemperature: r.hot, coldMass: coldML * density,
                                coldTemperature: r.cold, finalTemperature: r.mix, specificHeat: specificHeat)
    }

    /// 사용자가 기록한 온도로 계산한 결과.
    static func calc(_ r: Readings) throws -> Result {
        let ccal = try Self.ccal(r)
        let moles = molarity * acidML / 1000, solutionMass = (acidML + baseML) * density
        let deltaT = r.peak - r.start
        let qSolution = try heat(mass: solutionMass, specificHeat: specificHeat, deltaT: deltaT)
        let reaction = try reactionHeat(solutionMass: solutionMass, specificHeat: specificHeat, calorimeterConstant: ccal, deltaT: deltaT)
        let enthalpy = try molarEnthalpy(heatJoules: reaction, moles: moles)
        return .init(cold: r.cold, hot: r.hot, mix: r.mix, ccal: ccal, start: r.start, peak: r.peak, deltaT: deltaT,
                     solutionHeat: qSolution, calorimeterHeat: ccal * deltaT, reactionHeat: reaction, enthalpy: enthalpy,
                     differencePercent: abs(enthalpy - lectureEnthalpy) / abs(lectureEnthalpy) * 100)
    }

    /// 온도계가 정확히 읽힌 경우의 결과(테스트·참고용).
    static func run() throws -> Result { try calc(shown()) }

    /// 저장된 판독 키.
    static let keys = (cold: "cold-temp", hot: "hot-temp", mix: "mix-temp", start: "start-temp", peak: "peak-temp")

    /// 기록된 값만으로 만든 판독(아직 기록하지 않은 온도는 nil).
    static func recorded(_ state: LabBenchState) -> (cold: Double?, hot: Double?, mix: Double?, start: Double?, peak: Double?) {
        (state.inputs[keys.cold], state.inputs[keys.hot], state.inputs[keys.mix], state.inputs[keys.start], state.inputs[keys.peak])
    }

    /// 다섯 온도가 모두 기록됐을 때의 전체 판독.
    static func readings(_ state: LabBenchState) -> Readings? {
        let r = recorded(state)
        guard let cold = r.cold, let hot = r.hot, let mix = r.mix, let start = r.start, let peak = r.peak else { return nil }
        return .init(cold: cold, hot: hot, mix: mix, start: start, peak: peak)
    }
}

extension LabBenchDefinition {
    private static let literatureNote = "물의 비열 4.18 J/(g·℃)와 용액 밀도 1.00 g/mL 근사는 일반 문헌값이며 실제 실험에서 쓰는 값은 확인 필요입니다."

    static let calorimetry = LabBenchDefinition(
        week: 10, title: "열량계를 이용한 반응열(엔탈피) 측정", scenarioRaw: "calorimetry-neutralization",
        basis: .lecture, basisDetail: "일반 화학 실험 원리에 따른 예시 구성", estimated: true,
        items: [
            benchItem("hcl", "HCl", .reagent, .symbol("droplet"), .lecture),
            benchItem("naoh", "NaOH", .reagent, .symbol("droplet"), .lecture),
            benchItem("water", "물 (온수·냉수)", .reagent, .symbol("droplet"), .lecture),
            benchItem("calorimeter", "열량계", .equipment, .asset("Calorimeter"), .lecture).at(0.0, 0.1),
            benchItem("thermometer", "온도계", .equipment, .asset("Thermometer"), .appDefault).at(0.26, 0.1),
            benchItem("cylinder", "눈금실린더", .equipment, .asset("GraduatedCylinder"), .appDefault),
            benchItem("beaker", "비커", .equipment, .asset("Beaker"), .appDefault),
            benchItem("hotplate", "가열판", .equipment, .asset("HotplateStirrer"), .appDefault),
        ],
        steps: [
            .init(id: "cold-fill", title: "냉수 50.0 mL(추정)를 눈금실린더로 재어 비커에 담기",
                  detail: "눈금실린더의 눈금을 보고 재어 비커에 담습니다. \(literatureNote)",
                  needs: ["water", "cylinder", "beaker"], target: "cylinder", action: "담기"),
            .init(id: "cold-read", title: "냉수의 온도를 온도계에서 읽어 기록",
                  detail: "온도계 분해능은 0.1 ℃입니다. 표시를 읽어 그 값을 입력합니다.",
                  needs: ["water", "beaker", "thermometer"], target: "thermometer",
                  control: benchReading(CalorimetryModel.keys.cold, "냉수 온도", "℃", 0...100, start: 25.0) { _ in (try? CalorimetryModel.shown())?.cold }),
            .init(id: "hot-heat", title: "온수용 물 50.0 mL(추정)를 가열판에서 데우기",
                  detail: "가열판 위의 비커에서 물을 데웁니다.",
                  needs: ["water", "cylinder", "beaker", "hotplate"], target: "hotplate", action: "가열"),
            .init(id: "hot-read", title: "온수의 온도를 온도계에서 읽어 기록",
                  detail: "온도계 분해능은 0.1 ℃입니다. 표시를 읽어 그 값을 입력합니다.",
                  needs: ["water", "beaker", "thermometer"], target: "thermometer",
                  control: benchReading(CalorimetryModel.keys.hot, "온수 온도", "℃", 0...100, start: 50.0) { _ in (try? CalorimetryModel.shown())?.hot }),
            .init(id: "mix-pour", title: "온수를 냉수가 든 열량계에 붓고 섞기",
                  detail: "열량계의 참값 20 J/℃는 모의 추정값입니다.", needs: ["calorimeter"], target: "calorimeter", action: "붓기"),
            .init(id: "mix-read", title: "온도가 더 변하지 않을 때의 평형 온도를 읽어 기록",
                  detail: "온도계 분해능은 0.1 ℃입니다. 표시를 읽어 그 값을 입력합니다.",
                  needs: ["calorimeter", "thermometer"], target: "thermometer",
                  control: benchReading(CalorimetryModel.keys.mix, "평형 온도", "℃", 0...100, start: 30.0) { _ in (try? CalorimetryModel.shown())?.mix }),
            .init(id: "ccal", title: "열량계 상수 Ccal 계산 (ƒ)",
                  detail: "Ccal = [m_h·c·(T_h−T_f) − m_c·c·(T_f−T_c)] / (T_f−T_c). 기록한 판독값으로 계산합니다. \(literatureNote)"),
            .init(id: "start-fill", title: "1.0 M HCl 50.0 mL와 1.0 M NaOH 50.0 mL(추정)를 눈금실린더로 각각 재어 담기",
                  detail: "산과 염기 용액의 몰수는 같습니다.", needs: ["hcl", "naoh", "cylinder"], target: "cylinder", action: "담기"),
            .init(id: "start-read", title: "산·염기 용액의 초기 온도를 읽어 기록",
                  detail: "두 용액이 같은 온도인지 확인하고 표시를 읽어 입력합니다. 온도계 분해능은 0.1 ℃입니다.",
                  needs: ["hcl", "naoh", "thermometer"], target: "thermometer",
                  control: benchReading(CalorimetryModel.keys.start, "초기 온도", "℃", 0...100, start: 25.0) { _ in (try? CalorimetryModel.shown())?.start }),
            .init(id: "peak-mix", title: "열량계에서 산과 염기를 섞기",
                  detail: "두 용액을 열량계에서 섞습니다.", needs: ["calorimeter"], target: "calorimeter", action: "혼합"),
            .init(id: "peak-read", title: "가장 높은 온도를 읽어 기록",
                  detail: "온도계 분해능은 0.1 ℃입니다. 표시를 읽어 그 값을 입력합니다.",
                  needs: ["calorimeter", "thermometer"], target: "thermometer",
                  control: benchReading(CalorimetryModel.keys.peak, "최고 온도", "℃", 0...100, start: 30.0) { _ in (try? CalorimetryModel.shown())?.peak }),
            .init(id: "qdh", title: "방출 열량 q 와 몰당 중화열 ΔH 계산 (ƒ)",
                  detail: "q = mcΔT, q반응 = −(q용액 + q열량계), ΔH = q반응/n. \(literatureNote)"),
            .init(id: "compare", title: "문헌값 −57.3 kJ/mol과 비교 (ƒ)",
                  detail: "−57.3 kJ/mol은 일반 문헌의 중화열 값입니다. 차이를 백분율로 계산합니다."),
            benchJudge("judge", "중화반응은", options: ["발열", "흡열"], reference: CalorimetryModel.lectureEnthalpy < 0 ? "발열" : "흡열"),
        ],
        observe: { state in
            let has = { (id: String) in state.done.contains(id) }
            var out = LabBenchRows()
            let r = CalorimetryModel.recorded(state)
            if has("cold-fill") { out.add("cold-fill", "냉수", "눈금실린더로 50.0 mL(추정)를 재어 담았습니다") }
            if has("cold-read"), let v = r.cold { out.add("cold-read", "냉수 온도 (내가 읽은 값)", "\(fixed(v, 1)) ℃") }
            if has("hot-heat") { out.add("hot-heat", "온수", "가열판에서 데웠습니다") }
            if has("hot-read"), let v = r.hot { out.add("hot-read", "온수 온도 (내가 읽은 값)", "\(fixed(v, 1)) ℃") }
            if has("mix-pour") { out.add("mix-pour", "열량계", "온수를 냉수가 든 열량계에 부어 섞었습니다") }
            if has("mix-read"), let v = r.mix { out.add("mix-read", "혼합 평형 온도 (내가 읽은 값)", "\(fixed(v, 1)) ℃") }
            if has("ccal"), let cold = r.cold, let hot = r.hot, let mix = r.mix,
               let ccal = try? CalorimetryModel.ccal(.init(cold: cold, hot: hot, mix: mix, start: 0, peak: 0)) {
                out.add("ccal", "열량계 상수 Ccal", "\(fixed(ccal, 1)) J/℃", computed: true)
            }
            if has("start-fill") { out.add("start-fill", "산·염기", "1.0 M HCl과 1.0 M NaOH 각 50.0 mL(추정)를 재어 담았습니다") }
            if has("start-read"), let v = r.start { out.add("start-read", "산·염기 초기 온도 (내가 읽은 값)", "\(fixed(v, 1)) ℃") }
            if has("peak-mix") { out.add("peak-mix", "열량계", "산과 염기를 섞었습니다") }
            if has("peak-read"), let v = r.peak { out.add("peak-read", "혼합 후 최고 온도 (내가 읽은 값)", "\(fixed(v, 1)) ℃") }
            if has("qdh") || has("compare"), let readings = CalorimetryModel.readings(state), let result = try? CalorimetryModel.calc(readings) {
                if has("qdh") {
                    out.add("qdh", "q 와 ΔH",
                            "ΔT \(fixed(result.deltaT, 1)) ℃ · q용액 \(fixed(result.solutionHeat, 0)) J · q열량계 \(fixed(result.calorimeterHeat, 0)) J · q반응 \(fixed(result.reactionHeat, 0)) J\nΔH \(fixed(result.enthalpy, 1)) kJ/mol",
                            computed: true)
                }
                if has("compare") {
                    out.add("compare", "문헌값과 비교",
                            "문헌값(확인 필요) \(fixed(CalorimetryModel.lectureEnthalpy, 1)) kJ/mol · 계산값 \(fixed(result.enthalpy, 1)) kJ/mol · 차이 \(fixed(result.differencePercent, 1)) %",
                            computed: true)
                }
            }
            return out.rows
        },
        vessels: { _ in [] })
}
