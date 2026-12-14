// LabBenchRedox.swift
// 7주차 산화-환원 적정(과망간산칼륨법). 구형 화면(RedoxSimulator)의 RedoxPart·RedoxConditions·RedoxModel(equivalenceML·flaskColor·fadeSeconds)과
// AnalysisFormula의 농도 계산식을 그대로 호출합니다. 근거는 앱 예시 절차이며 예시값과 판정 기준은 예시 조건 값입니다.
// 색 포화 상수와 탈색 시간 계수는 앱 연습값(RedoxModel의 ponytail 주석)이라 해당 모의 값에는 추정 표기가 붙습니다.

import ChemCore
import Foundation

enum RedoxBench {
    static let heated = "60~70 ℃로 가열", unheated = "가열하지 않음 (실온)"
    /// 예시 기록값: Na₂C₂O₄ 0.1660 g, KMnO₄ 24.80 mL 소비 → 0.01998 M.
    static let example = (massG: 0.1660, volumeML: 24.80)

    static var ratio: Double? { LabBenchDefinition.catalogReagent("kmno4")?.properties["permanganateToReductantRatio"]?.value }
    static var oxalateMolarMass: Double? { LabBenchDefinition.catalogReagent("sodium-oxalate")?.molarMass?.value }
    static var peroxideMolarMass: Double? { LabBenchDefinition.catalogReagent("hydrogen-peroxide")?.molarMass?.value }

    static func conditions(_ state: LabBenchState) -> RedoxConditions {
        var c = RedoxConditions()
        c.permanganateMolarity = state.inputs["kmno4-actual"] ?? c.permanganateMolarity
        c.oxalateMass = state.inputs["s-mass"] ?? c.oxalateMass
        c.peroxidePercent = state.inputs["h-percent"] ?? c.peroxidePercent
        c.heated = state.choices["heat"] != unheated
        return c
    }

    static func model(_ part: RedoxPart, _ state: LabBenchState) -> RedoxModel? {
        guard let ratio, let oxalateMolarMass, let peroxideMolarMass else { return nil }
        return RedoxModel(part: part, conditions: conditions(state), ratio: ratio,
                          oxalateMolarMass: oxalateMolarMass, peroxideMolarMass: peroxideMolarMass)
    }

    /// 구형 진행 영역의 안전 문구.
    static let safety = "보안경·장갑·실험복을 착용하세요. KMnO₄는 피부와 옷에 갈색 얼룩을 남깁니다."

    /// 사용자가 적가를 수행한 뒤의 누적 부피. 수행 전이면 0.
    static func volume(_ prefix: String, _ state: LabBenchState) -> Double {
        state.done.contains("\(prefix)-dose") ? state.inputs["\(prefix)-vol"] ?? 0 : 0
    }

    /// 적가 중인 누적(수행 전 포함). 용기·계기 표시용.
    static func running(_ prefix: String, _ state: LabBenchState) -> Double { state.inputs["\(prefix)-vol"] ?? 0 }

    /// KMnO₄ 몰농도.
    static func standardizedMolarity(massG: Double, volumeML: Double, _ model: RedoxModel) -> Double? {
        try? AnalysisFormula.redoxStandardization.evaluate([massG, model.oxalateMolarMass, volumeML, model.ratio])
    }

    /// 원시료 H₂O₂ 몰농도와 w/v %. 표준화를 마쳤으면 그 결과를, 아니면 공칭 농도를 씁니다.
    static func peroxide(_ state: LabBenchState, readML: Double? = nil) -> (titrant: Double, molarity: Double, percent: Double)? {
        guard let assay = model(.peroxide, state), let standard = model(.standardization, state) else { return nil }
        let titrant = state.done.contains("s-calc")
            ? standardizedMolarity(massG: standard.conditions.oxalateMass, volumeML: volume("s", state), standard)
                ?? assay.conditions.permanganateMolarity
            : assay.conditions.permanganateMolarity
        guard let diluted = try? AnalysisFormula.redoxSample.evaluate([titrant, readML ?? volume("h", state), RedoxConditions.aliquotML, assay.ratio]),
              let stock = try? AnalysisFormula.undiluted.evaluate([diluted, RedoxConditions.dilution]),
              let percent = try? AnalysisFormula.massVolumePercent.evaluate([stock, assay.peroxideMolarMass])
        else { return nil }
        return (titrant, stock, percent)
    }

    /// 구형 outcome: 판독 부피로 표준화·정량 식을 계산합니다(표준화는 KMnO₄ 몰농도, 정량은 원시료 몰농도와 w/v %).
    static func outcome(_ part: RedoxPart, _ state: LabBenchState, readML: Double) -> (molarity: Double, percent: Double?)? {
        switch part {
        case .standardization:
            guard let model = model(.standardization, state),
                  let value = standardizedMolarity(massG: model.conditions.oxalateMass, volumeML: readML, model) else { return nil }
            return (value, nil)
        case .peroxide:
            return peroxide(state, readML: readML).map { ($0.molarity, $0.percent) }
        }
    }

    static func errorText(_ e: TitrationErrors) -> String { IndicatorBench.errorText(e) }

    static func colorText(_ model: RedoxModel, at volume: Double) -> String {
        let fade = model.fadeSeconds(at: volume).map { "한 방울 탈색 약 \(LabBenchDefinition.fixed($0, 1)) s" } ?? "당량점 이후 색 유지"
        return "\(model.colorLabel(at: volume)) · \(fade)"
    }
}

extension LabBenchDefinition {
    private static func titrate(_ prefix: String, _ part: RedoxPart) -> LabBenchStep {
        .init(id: "\(prefix)-dose", title: "\(part.title) · KMnO₄를 적가하고 연분홍색이 30초 지속되면 종말점 기록",
              detail: (part == .standardization ? "처음 몇 방울은 탈색이 느립니다. 색이 사라진 뒤 다음 방울을 넣고, 반응이 빨라지면 유량을 높입니다. "
                       : "가열하지 않습니다. ") + "꼭지 유량 슬라이더, 한 방울, 큰 단위로 적가하고 젓습니다. 색만으로 판단하지 말고 글자 설명도 함께 봅니다. 연분홍색이 30초 이상 지속되는 지점에서 기록을 눌러 누적 부피를 종말점으로 기록합니다. 탈색 시간은 앱 연습값입니다. \(RedoxBench.safety)",
              needs: ["kmno4", "burette", "flask"], target: "burette",
              control: .dose(.init(key: "\(prefix)-vol", label: "KMnO₄", unit: "mL", amount: 0.05, bigAmount: 1,
                                   maximum: RedoxConditions.buretteML,
                                   burette: .init(capacity: { _ in RedoxConditions.buretteML }, refillable: false))),
              instruments: [.equivalence, .fade])
    }

    static let redox = LabBenchDefinition(
        week: 7, title: "산화-환원 적정: 과망간산칼륨법", scenarioRaw: "kmno4-standardization",
        basis: .handout, basisDetail: "앱 예시 절차(표준화·정량 단계)", estimated: false,
        items: [
            benchItem("kmno4", "0.02 M KMnO₄", .reagent, .symbol("droplet"), .handout, detail: "예시 조건"),
            benchItem("sodium-oxalate", "Na₂C₂O₄ (1차 표준물질)", .reagent, .asset("CabinetBottleOxalate"), .handout, detail: "134.00 g/mol"),
            benchItem("sulfuric-acid", "3 M H₂SO₄", .reagent, .symbol("droplet"), .handout, detail: "물에 산을 넣어 희석"),
            benchItem("hydrogen-peroxide", "3 % H₂O₂ (미지 시료)", .reagent, .asset("CabinetBottlePeroxide"), .handout, detail: "w/v, 34.01 g/mol"),
            benchItem("water", "증류수", .reagent, .symbol("droplet"), .handout),
            benchItem("burette", "50 mL 뷰렛", .equipment, .asset("Burette"), .handout).at(-0.1, 0.0),
            benchItem("stand", "뷰렛 스탠드", .equipment, .asset("BuretteStand"), .handout).at(-0.16, 0.0),
            benchItem("flask", "250 mL 삼각플라스크", .equipment, .asset("Erlenmeyer250mL"), .handout).at(-0.1, 0.0),
            benchItem("volumetric", "100 mL 부피플라스크", .equipment, .asset("VolumetricFlask100mL"), .handout).at(0.2, 0.2),
            benchItem("pipette", "10 mL 홀피펫", .equipment, .asset("VolumetricPipette10mL"), .handout).at(0.44, 0.2),
            benchItem("cylinder", "눈금실린더", .equipment, .asset("GraduatedCylinder"), .handout).at(0.68, 0.2),
            benchItem("balance", "전자저울 (0.1 mg)", .equipment, .asset("AnalyticalBalance"), .handout).at(-0.62, 0.2),
            benchItem("hotplate", "핫플레이트", .equipment, .asset("HotplateStirrer"), .handout).at(-0.38, 0.2),
            benchItem("thermometer", "온도계", .equipment, .asset("Thermometer"), .handout),
        ],
        steps: [
            .init(id: "s-conc", title: "뷰렛 KMnO₄의 실제 농도 정하기 (모의 조건, 표시는 0.02 M)",
                  detail: "표시 농도 0.02 M은 공칭값이고 실제 농도는 표준화로 구합니다. 이 모의에서는 연습을 위해 실제 농도를 정해 둡니다. \(RedoxBench.safety)",
                  needs: ["kmno4"], target: "kmno4", control: benchQuantity("kmno4-actual", "KMnO₄ 실제 농도", "M", 0.0150...0.0250, step: 0.0005, 0.0200)),
            .init(id: "s-weigh", title: "Na₂C₂O₄ 칭량 (0.16~0.18 g, 목표 0.166 g)",
                  detail: "0.1 mg 단위까지 기록하고 250 mL 삼각플라스크에 직접 칭량합니다.", needs: ["sodium-oxalate", "balance", "flask"], target: "balance",
                  control: benchQuantity("s-mass", "Na₂C₂O₄ 질량", "g", 0.160...0.180, step: 0.001, 0.166)),
            .init(id: "s-dissolve", title: "증류수 50 mL와 3 M H₂SO₄ 10 mL에 녹이기", detail: "눈금실린더로 넣고 흔들어 완전히 녹입니다.",
                  needs: ["water", "sulfuric-acid", "cylinder", "flask"], target: "flask"),
            .init(id: "s-heat", title: "60~70 ℃로 가열하기 (끓이지 않음)",
                  detail: "실온에서는 반응이 매우 느려 60~70 ℃로 가열합니다. 80 ℃ 이상에서는 옥살산이 분해됩니다. 가열하지 않는 경우 탈색이 더 느리게 모의됩니다.",
                  needs: ["hotplate", "thermometer", "flask"], target: "hotplate",
                  control: .choice(.init(key: "heat", label: "가열", options: [RedoxBench.heated, RedoxBench.unheated], judgment: false))),
            .init(id: "s-fill", title: "뷰렛에 KMnO₄를 채우고 초기 눈금 기록",
                  detail: "용액이 진해 메니스커스 윗면에서 읽습니다. 초기 눈금은 0.00 mL로 둡니다.", needs: ["burette", "stand", "kmno4"], target: "burette"),
            titrate("s", .standardization),
            .init(id: "s-read", title: "KMnO₄ 표준화 · 최종 눈금 읽기", detail: "메니스커스 윗면을 읽습니다.", needs: ["burette"], target: "burette"),
            .init(id: "s-calc", title: "KMnO₄ 몰농도 계산 (ƒ)",
                  detail: "M(KMnO₄) = [m(Na₂C₂O₄) ÷ 134.00 × 2/5] ÷ V(KMnO₄). 3회 값의 상대 편차가 0.5 % 이내이면 평균을 쓰는 일반적인 기준이 있으나 이 리허설은 1회만 수행합니다."),
            .init(id: "h-dilute", title: "3 % H₂O₂ 10.00 mL를 100 mL로 희석 (희석배수 10)",
                  detail: "홀피펫으로 취해 100 mL 부피플라스크에 넣고 표선까지 채웁니다.",
                  needs: ["hydrogen-peroxide", "pipette", "volumetric", "water"], target: "volumetric",
                  control: benchQuantity("h-percent", "H₂O₂ 원액 농도 (w/v)", "%", 2.0...4.0, step: 0.1, 3.0)),
            .init(id: "h-aliquot", title: "희석 시료 10.00 mL + 증류수 20 mL + 3 M H₂SO₄ 10 mL (가열 안 함)",
                  detail: "가열하면 H₂O₂가 분해됩니다.", needs: ["pipette", "flask", "water", "sulfuric-acid", "cylinder"], target: "flask"),
            titrate("h", .peroxide),
            .init(id: "h-read", title: "H₂O₂ 정량 · 최종 눈금 읽기", needs: ["burette"], target: "burette"),
            .init(id: "h-calc", title: "H₂O₂ 몰농도와 w/v % 계산 (ƒ)",
                  detail: "M(H₂O₂) = [5/2 × M(KMnO₄) × V(KMnO₄)] ÷ V(시료) × 10, w/v (%) = M × 34.01 ÷ 10."),
            .init(id: "errors", title: "이번 적정에서 생긴 오차 원인 조절 (모의 조건)",
                  detail: "종말점 초과(1~20방울), 메니스커스 시차(0.01~1 mL), 뷰렛 기포(0.01~1 mL)를 구형 오차 조절과 같은 범위로 정합니다. 표준화와 정량에 같은 값을 적용합니다.",
                  instruments: [.errors]),
            .init(id: "compare", title: "표준화·정량의 오차 비교 (ƒ)", detail: "오차 없음과 오차 적용 값을 나란히 봅니다(앱 예시 절차)."),
        ],
        observe: { state in
            var out = LabBenchRows()
            let has = { (id: String) in state.done.contains(id) }
            let c = RedoxBench.conditions(state)
            if has("s-conc") { out.add("s-conc", "KMnO₄ 실제 농도 (모의 조건)", "\(fixed(c.permanganateMolarity, 4)) M · 표시 농도 0.02 M", estimated: false) }
            if has("s-weigh") { out.add("s-weigh", "Na₂C₂O₄ 질량", "\(fixed(c.oxalateMass, 3)) g (예시 범위 0.16~0.18 g)", estimated: false) }
            if has("s-dissolve") { out.add("s-dissolve", "Na₂C₂O₄ 용액", "증류수 50 mL + 3 M H₂SO₄ 10 mL에 녹임", estimated: false) }
            if has("s-heat") { out.add("s-heat", "가열", c.heated ? "60~70 ℃" : "가열하지 않음 — 탈색이 느립니다", estimated: false) }
            if has("s-fill") { out.add("s-fill", "초기 눈금", "0.00 mL (메니스커스 윗면)", estimated: false) }
            if has("s-dose"), let model = RedoxBench.model(.standardization, state) {
                let v = RedoxBench.volume("s", state)
                out.add("s-dose", "표준화 · 종말점 판정", "KMnO₄ \(fixed(v, 2)) mL · 플라스크 \(RedoxBench.colorText(model, at: v))")
            }
            if has("s-read") { out.add("s-read", "표준화 · 최종 눈금", "\(fixed(RedoxBench.volume("s", state), 2)) mL", estimated: false) }
            if has("s-calc"), let model = RedoxBench.model(.standardization, state),
               let value = RedoxBench.standardizedMolarity(massG: c.oxalateMass, volumeML: RedoxBench.volume("s", state), model),
               let example = RedoxBench.standardizedMolarity(massG: RedoxBench.example.massG, volumeML: RedoxBench.example.volumeML, model) {
                out.add("s-calc", "KMnO₄ 몰농도",
                        "\(fixed(value, 5)) M (모의 실제 \(fixed(c.permanganateMolarity, 4)) M)\n예시 기록값: Na₂C₂O₄ \(fixed(RedoxBench.example.massG, 4)) g, \(fixed(RedoxBench.example.volumeML, 2)) mL 소비 → \(fixed(example, 5)) M",
                        computed: true, estimated: false)
            }
            if has("h-dilute") { out.add("h-dilute", "희석", "H₂O₂ 원액 \(fixed(c.peroxidePercent, 1)) % (w/v) 10.00 mL → 100 mL", estimated: false) }
            if has("h-aliquot") { out.add("h-aliquot", "시료", "희석 시료 10.00 mL + 증류수 20 mL + 3 M H₂SO₄ 10 mL", estimated: false) }
            if has("h-dose"), let model = RedoxBench.model(.peroxide, state) {
                let v = RedoxBench.volume("h", state)
                out.add("h-dose", "H₂O₂ 정량 · 종말점 판정", "KMnO₄ \(fixed(v, 2)) mL · 플라스크 \(RedoxBench.colorText(model, at: v))")
            }
            if has("h-read") { out.add("h-read", "정량 · 최종 눈금", "\(fixed(RedoxBench.volume("h", state), 2)) mL", estimated: false) }
            if has("h-calc"), let value = RedoxBench.peroxide(state) {
                out.add("h-calc", "H₂O₂ 농도",
                        "\(fixed(value.molarity, 4)) M · \(fixed(value.percent, 2)) % (w/v)\n사용한 KMnO₄ \(fixed(value.titrant, 5)) M\(has("s-calc") ? " (표준화 결과)" : " (공칭 농도)") · 원액 설정 \(fixed(c.peroxidePercent, 1)) %와 비교",
                        computed: true, estimated: false)
            }
            if has("errors") { out.add("errors", "오차 원인 (모의 조건)", RedoxBench.errorText(LabBenchTitrationErrors.errors(state))) }
            if has("compare") {
                let errors = LabBenchTitrationErrors.errors(state), drop = LabBenchTitrationErrors.dropML(state)
                var lines: [String] = []
                for (prefix, part) in [("s", RedoxPart.standardization), ("h", .peroxide)] where has("\(prefix)-dose") {
                    let endpoint = RedoxBench.volume(prefix, state)
                    let unit = part == .standardization ? "KMnO₄ 농도" : "H₂O₂ 농도"
                    guard let volumes = try? errors.volumes(at: endpoint, dropML: drop),
                          let ideal = RedoxBench.outcome(part, state, readML: endpoint),
                          let applied = RedoxBench.outcome(part, state, readML: volumes.readML),
                          let change = try? AnalysisFormula.percentDifference.evaluate([applied.molarity, ideal.molarity])
                    else { lines.append("\(part.title): 오차를 적용한 판독 부피가 0 mL 이하입니다. 시차 또는 종말점을 조절하세요"); continue }
                    lines.append("\(part.title) · 실제 배출 \(fixed(endpoint, 2)) | \(fixed(volumes.deliveredML, 2)) mL · 시차 판독 \(fixed(endpoint, 2)) | \(fixed(volumes.readML, 2)) mL\n  \(unit) \(fixed(ideal.molarity, 5)) | \(fixed(applied.molarity, 5)) M (\(fixed(abs(change), 2)) % \(change < 0 ? "낮음" : change > 0 ? "높음" : "변화 없음"), 오차 없음 | 오차 적용)")
                }
                out.add("compare", "오차 비교", lines.joined(separator: "\n"), computed: true)
            }
            return out.rows
        },
        vessels: { state in
            let peroxide = state.done.contains("h-aliquot")
            let dissolved = peroxide || state.done.contains("s-dissolve")
            var out: [LabBenchVessel] = []
            let part = peroxide ? RedoxPart.peroxide : .standardization
            let prefix = peroxide ? "h" : "s"
            let v = RedoxBench.running(prefix, state)
            if dissolved, let model = RedoxBench.model(part, state) {
                let dosing = state.done.contains("\(prefix)-dose") || v > 0
                let color = model.flaskColor(at: v)
                // 액면은 구형 실험대의 근사식(시료 50 mL 기준)을 그대로 씁니다.
                out.append(.init(id: "flask", label: "\(part.title) · KMnO₄ \(fixed(v, 2)) mL", shape: .beaker, color: vesselColor(visibleLiquid(color)),
                                 colorName: dosing ? RedoxBench.colorText(model, at: v) : "무색", estimated: dosing, itemID: "flask",
                                 level: min(0.95, 0.35 + 0.22 * min(v, 50) / 50)))
            }
            if state.done.contains("s-fill") {
                let capacity = RedoxConditions.buretteML
                out.append(.init(id: "burette", label: "뷰렛 KMnO₄ 눈금 \(fixed(v, 2)) mL / \(fixed(capacity, 0)) mL", shape: .burette,
                                 color: vesselColor(RedoxModel.permanganate), colorName: "보라 (진한 용액)", itemID: "burette", level: v / capacity))
            }
            return out
        },
        record: { state in
            let v = RedoxBench.volume("s", state)
            return (v, v)
        })
}
