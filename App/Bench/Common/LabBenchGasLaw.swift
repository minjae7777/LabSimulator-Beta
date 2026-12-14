// LabBenchGasLaw.swift
// 13주차 기체 법칙. 근거는 일반 화학 실험 원리의 4단계 방법 요약과 공식(PV = nRT, P전체 = P기체 + P수증기)입니다.
// Mg 몰질량과 수증기압표는 일반 문헌값(확인 필요), 시료 양·실험실 조건·누출 비율은 교육용 추정값입니다.

import ChemCore
import Foundation

enum GasLawModel {
    // ponytail: 문헌값(확인 필요)과 추정 조건. 실제 실험에서 쓰는 값을 확인하면 이 상수만 교체.
    static let magnesiumMolarMass = 24.305
    static let mmHgPerAtm = 760.0
    static let vaporMmHg: [Int: Double] = [
        15: 12.8, 16: 13.6, 17: 14.5, 18: 15.5, 19: 16.5, 20: 17.5, 21: 18.7, 22: 19.8,
        23: 21.1, 24: 22.4, 25: 23.8, 26: 25.2, 27: 26.7, 28: 28.3, 29: 30.0, 30: 31.8,
    ]
    static let leakFraction = 0.05
    static let immediate = "즉시 닫음", late = "늦게 닫음"
    static let massRange = 0.020...0.080, celsiusRange = 15.0...30.0, mmHgRange = 740.0...770.0
    static let resolutionML = 0.1
    /// 전체 압력에서 수증기압을 뺀 건조 기체 압력 (atm).
    static func dryAtm(celsius: Double, mmHg: Double) throws -> Double {
        guard let vapor = vaporMmHg[Int(celsius.rounded())] else { throw ChemCoreError.invalidInput("수증기압표 범위 밖") }
        return try dryGasPressure(total: mmHg, vapor: vapor) / mmHgPerAtm
    }

    static func theoreticalMoles(massGrams: Double) throws -> Double {
        try molesFromMass(grams: massGrams, molarMass: magnesiumMolarMass) // Mg + 2HCl → MgCl₂ + H₂, n(H₂) = n(Mg)
    }

    /// 눈금실린더 판독 부피 (mL, 분해능 적용).
    static func readingML(massGrams: Double, celsius: Double, mmHg: Double, late: Bool) throws -> Double {
        let n = try theoreticalMoles(massGrams: massGrams) * (late ? 1 - leakFraction : 1)
        let liters = try idealGasVolumeL(pressureAtm: dryAtm(celsius: celsius, mmHg: mmHg), moles: n,
                                         kelvin: celsiusToKelvin(celsius))
        return LabBenchDefinition.reading(liters * 1000, resolution: resolutionML)
    }

    /// 눈금실린더가 보여 주는 부피(사용자가 읽어 기록하는 값). 질량·온도·기압이 기록되기 전에는 nil입니다.
    static let volumeKey = "volume-reading"
    static func shownML(_ state: LabBenchState) -> Double? {
        guard let mass = state.inputs["mass"], let celsius = state.inputs["celsius"], let mmHg = state.inputs["mmHg"] else { return nil }
        return try? readingML(massGrams: mass, celsius: celsius, mmHg: mmHg, late: state.choices["stopper"] == late)
    }

    struct Corrected { let theory, experiment, standardML, molarVolume: Double }

    /// 표시된 판독값으로 구한 실험 몰수와, 0 ℃·1 atm 으로 환산한 부피를 이론 몰수로 나눈 몰부피 (L/mol).
    static func corrected(massGrams: Double, celsius: Double, mmHg: Double, readingML: Double) throws -> Corrected {
        let theory = try theoreticalMoles(massGrams: massGrams)
        let experiment = try idealGasMoles(pressureAtm: dryAtm(celsius: celsius, mmHg: mmHg), volumeL: readingML / 1000,
                                           kelvin: celsiusToKelvin(celsius))
        let standard = try idealGasVolumeL(pressureAtm: 1, moles: experiment, kelvin: celsiusToKelvin(0))
        return .init(theory: theory, experiment: experiment, standardML: standard * 1000,
                     molarVolume: try molarVolume(volumeL: standard, moles: theory))
    }

    /// 이론 몰수와의 비교. 표시 분해능으로 생기는 차이는 같다로 봅니다.
    static func comparison(_ c: Corrected) -> String {
        let ratio = c.experiment / c.theory
        return abs(ratio - 1) <= 0.01 ? "같다" : ratio < 1 ? "작다" : "크다"
    }
}

extension LabBenchDefinition {
    private static let literatureNote = "Mg 몰질량 24.305 g/mol과 물의 수증기압표는 일반 문헌값이며 실제 실험에서 쓰는 값은 확인 필요입니다."

    static let gasLaw = LabBenchDefinition(
        week: 13, title: "기체 법칙 실험", scenarioRaw: "gas-law-hydrogen",
        basis: .lecture, basisDetail: "일반 화학 실험 원리에 따른 예시 구성", estimated: true,
        items: [
            benchItem("mg", "마그네슘 리본", .reagent, .symbol("slash"), .lecture),
            benchItem("hcl", "염산 (과량)", .reagent, .symbol("droplet"), .lecture),
            benchItem("balance", "분석저울", .equipment, .asset("AnalyticalBalance"), .lecture).at(-0.7, 0.3),
            benchItem("flask", "삼각플라스크", .equipment, .asset("Erlenmeyer250mL"), .lecture).at(-0.46, 0.1),
            benchItem("cylinder", "눈금실린더", .equipment, .asset("GraduatedCylinder"), .lecture).at(0.4, 0.1),
            benchItem("tubing", "고무관", .equipment, .asset("RubberTubing"), .lecture).at(-0.2, 0.1),
            benchItem("stopper", "마개", .equipment, .asset("Stopper"), .lecture).at(-0.46, 0.3),
            benchItem("trough", "수조", .equipment, .asset("WaterBath"), .lecture).at(0.14, 0.1),
            benchItem("thermometer", "온도계", .equipment, .asset("Thermometer"), .appDefault).at(0.66, 0.1),
            benchItem("barometer", "기압계", .equipment, .symbol("gauge"), .appDefault).at(0.66, 0.3),
        ],
        steps: [
            .init(id: "weigh", title: "Mg 리본 질량을 분석저울로 칭량 (0.020~0.080 g, 추정 조건)",
                  detail: "사전 과제로 이론 기체 발생량을 계산해 둡니다.", needs: ["mg", "balance"], target: "balance",
                  control: benchQuantity("mass", "Mg 질량", "g", GasLawModel.massRange, step: 0.005, 0.040)),
            .init(id: "theory", title: "이론 H₂ 몰수 계산 (ƒ)",
                  detail: "Mg + 2HCl → MgCl₂ + H₂ 이므로 n(H₂) = n(Mg). \(literatureNote)"),
            .init(id: "temp", title: "실험실 온도 기록 (15~30 ℃, 추정 조건)",
                  detail: "부피 판독의 표시값이 온도와 기압에 따라 달라지므로 실험 전에 기록합니다.",
                  needs: ["thermometer"], target: "thermometer",
                  control: benchQuantity("celsius", "실험실 온도", "℃", GasLawModel.celsiusRange, step: 1, 22)),
            .init(id: "pressure", title: "기압 기록 (740~770 mmHg, 추정 조건)",
                  needs: ["barometer"], target: "barometer",
                  control: benchQuantity("mmHg", "기압", "mmHg", GasLawModel.mmHgRange, step: 1, 760)),
            .init(id: "setup-hcl", title: "플라스크에 염산(과량) 넣기",
                  detail: "염산은 과량입니다.", needs: ["hcl", "flask"], target: "flask", action: "넣기"),
            .init(id: "setup-cylinder", title: "물을 채운 눈금실린더를 수조에 거꾸로 세우기",
                  detail: "눈금실린더는 물을 가득 채워 수조에 거꾸로 세웁니다.", needs: ["cylinder", "trough"], target: "cylinder", action: "세우기"),
            .init(id: "setup-tubing", title: "플라스크와 눈금실린더를 고무관으로 연결",
                  detail: "고무관의 한쪽은 플라스크 마개 쪽, 다른 쪽은 거꾸로 선 눈금실린더 안으로 넣습니다.",
                  needs: ["flask", "cylinder", "tubing"], target: "tubing", action: "연결"),
            .init(id: "stopper", title: "Mg를 넣고 마개 닫기",
                  detail: "마개를 늦게 닫으면 기체가 새어 실험값이 이론값보다 작게 나올 수 있습니다. 늦게 닫으면 5 %가 샌 것으로 모의합니다(추정).",
                  needs: ["mg", "stopper"], target: "stopper",
                  control: .choice(.init(key: "stopper", label: "마개 닫는 시점",
                                         options: [GasLawModel.immediate, GasLawModel.late], judgment: false))),
            .init(id: "collect", title: "기포 발생이 멈출 때까지 수소 기체 포집", detail: "물치환법으로 눈금실린더에 모읍니다."),
            .init(id: "level", title: "눈금실린더와 수조의 수위 맞추기",
                  detail: "눈금실린더 안팎의 수위를 같게 맞추면 안의 기체 압력이 대기압과 같아집니다.", needs: ["cylinder", "trough"], target: "cylinder", action: "수위 맞추기"),
            .init(id: "read-volume", title: "포집한 기체의 부피를 눈금실린더에서 읽어 기록",
                  detail: "눈금실린더의 분해능은 0.1 mL입니다. 표시를 읽어 그 값을 입력합니다.", needs: ["cylinder"], target: "cylinder",
                  control: benchReading(GasLawModel.volumeKey, "기체 부피", "mL", 0...150, start: 30.0) { GasLawModel.shownML($0) }),
            .init(id: "correct", title: "수증기압 보정과 n 계산, 0 ℃·1 atm 환산 몰부피 (ƒ)",
                  detail: "P전체 = P기체 + P수증기, PV = nRT. 기록한 판독값으로 계산합니다. \(literatureNote)"),
            benchJudge("judge-n", "실험으로 구한 몰수는 이론값보다", options: ["작다", "같다", "크다"]),
        ],
        observe: { state in
            let has = { (id: String) in state.done.contains(id) }
            var out = LabBenchRows()
            guard let mass = state.inputs["mass"] else { return [] }
            let late = state.choices["stopper"] == GasLawModel.late
            out.add("weigh", "Mg 리본 질량", "\(fixed(mass, 3)) g")
            if has("theory"), let n = try? GasLawModel.theoreticalMoles(massGrams: mass) {
                out.add("theory", "이론 H₂ 몰수", "\(fixed(n * 1000, 3)) mmol", computed: true)
            }
            let celsius = state.inputs["celsius"], mmHg = state.inputs["mmHg"]
            if has("temp"), let celsius { out.add("temp", "실험실 온도", "\(fixed(celsius, 0)) ℃") }
            if has("pressure"), let mmHg { out.add("pressure", "기압", "\(fixed(mmHg, 0)) mmHg") }
            if has("setup-hcl") { out.add("setup-hcl", "플라스크", "염산(과량)을 넣었습니다") }
            if has("setup-cylinder") { out.add("setup-cylinder", "눈금실린더", "물을 채워 수조에 거꾸로 세웠습니다") }
            if has("setup-tubing") { out.add("setup-tubing", "고무관", "플라스크와 눈금실린더를 연결했습니다") }
            if has("stopper") {
                out.add("stopper", "마개", late ? "늦게 닫음 · 발생 기체의 5 %(추정)가 샌 것으로 모의" : "즉시 닫음")
            }
            if has("collect") { out.add("collect", "기체 포집", "기포 발생이 멈췄습니다") }
            if has("level") { out.add("level", "수위", "눈금실린더와 수조의 수위를 맞췄습니다") }
            let reading = state.inputs[GasLawModel.volumeKey]
            if has("read-volume"), let reading { out.add("read-volume", "포집 기체 부피 (내가 읽은 값)", "\(fixed(reading, 1)) mL") }
            if has("correct"), let celsius, let mmHg, let reading,
               let c = try? GasLawModel.corrected(massGrams: mass, celsius: celsius, mmHg: mmHg, readingML: reading),
               let dry = try? GasLawModel.dryAtm(celsius: celsius, mmHg: mmHg) {
                out.add("correct", "보정과 몰부피",
                        "P기체 \(fixed(dry * GasLawModel.mmHgPerAtm, 1)) mmHg · n(실험) \(fixed(c.experiment * 1000, 3)) mmol (이론의 \(fixed(c.experiment / c.theory * 100, 1)) %)\n0 ℃·1 atm 환산 부피 \(fixed(c.standardML, 1)) mL · 몰부피 \(fixed(c.molarVolume, 2)) L/mol",
                        computed: true)
                out.add("n-ref", "몰수 비교 참고", "실험 몰수는 이론값보다 \(GasLawModel.comparison(c))", computed: true)
            }
            return out.rows
        },
        vessels: { _ in [] })
}
