// LabBenchBuffer.swift
// 6주차 완충용액. 구형 화면(BufferSimulator)의 BufferConditions(pH는 ChemCore 전하균형 solver, 헨더슨-하셀바흐는 비교용)와
// UniversalIndicatorColor를 그대로 호출합니다. 근거는 일반적인 완충용액 실험 절차와 앱 예시 조건입니다.
// 범용지시약 색-pH 대응은 문헌값이며 확인 필요입니다(제품마다 다르고 구간 사이 색은 앱이 보간합니다).

import ChemCore
import Foundation

enum BufferBench {
    static let dilute = "0.1 M (묽은 HCl·NaOH)"
    static let concentrated = "6 M (가정 · 확인 필요)"

    /// 지시약 방울 수(예시 절차의 "3방울씩"). 이전 저장본은 이 키가 없고 단계만 완료이므로 3방울로 읽습니다.
    static let indicatorKey = "indicator-drops", indicatorDrops = 3

    static func indicatorCount(_ state: LabBenchState) -> Int {
        state.done.contains("indicator") ? indicatorDrops : Int(state.inputs[indicatorKey] ?? 0)
    }

    static var pKa: Double? { LabBenchDefinition.catalogReagent("acetic-acid")?.pKa?.value }

    /// 사용자가 정한 입력으로 만든 조건. 적가량은 누를 때마다(수행 전에도) 반영해 두 비커의 pH와 색이 즉시 바뀝니다.
    static func conditions(_ state: LabBenchState, withDrops: Bool = true) -> BufferConditions {
        var c = BufferConditions()
        c.acidParts = Int(state.inputs["acid-parts"] ?? Double(c.acidParts))
        c.baseParts = Int(state.inputs["base-parts"] ?? Double(c.baseParts))
        if state.choices["titrant"] == concentrated { c.titrantMolarity = 6 }
        if withDrops {
            c.hclDrops = Int(state.inputs["hcl-drops"] ?? 0)
            c.naohDrops = Int(state.inputs["naoh-drops"] ?? 0)
        }
        return c
    }

    /// 구형 비커 액면 규칙(BufferSimulator.fraction): 방울 수에 따라 0.45에서 0.55까지.
    static func level(_ c: BufferConditions) -> Double { 0.45 + 0.1 * Double(min(c.totalDrops, 40)) / 40 }

    static func pH(_ sample: BufferSample, _ c: BufferConditions) -> Double? {
        pKa.flatMap { try? c.pH(sample, pKa: $0) }
    }
}

extension LabBenchDefinition {
    /// 구형 +1·+5 방울 적가(최대 100방울)를 누적 적가(dose)로 옮겼습니다. 한 번 누를 때마다 두 비커에 같은 양이 들어갑니다.
    private static func drops(_ key: String, _ label: String) -> LabBenchStep.Control {
        .dose(.init(key: key, label: label, unit: "방울", amount: 1, bigAmount: 5, maximum: 100))
    }

    private static func parts(_ key: String, _ label: String) -> LabBenchStep.Control {
        benchQuantity(key, label, "부", 1...9, step: 1, 1)
    }

    static let buffer = LabBenchDefinition(
        week: 6, title: "완충용액의 제조와 범용지시약을 이용한 pH 영역 확인", scenarioRaw: "acetate-buffer",
        basis: .lecture, basisDetail: "일반적인 완충용액 절차 · 농도·방울·분량은 앱 예시 조건",
        estimated: false,
        items: {
            var acetic = benchItem("acetic-acid", "0.5 M 아세트산", .reagent, .asset("CabinetBottleAceticAcid"), .reportStated,
                                   detail: "pKa 4.76")
            acetic.needsConfirmation = catalogReagent("acetic-acid")?.pKa?.needsConfirmation ?? false
            var universal = benchItem("universal-indicator", "범용지시약", .reagent, .asset("CabinetBottleDropper"), .literature,
                                      detail: "색-pH 대응은 일반 문헌값, 제품마다 다름")
            universal.needsConfirmation = catalogReagent("universal-indicator")?.indicator?.needsConfirmation ?? true
            return [
                acetic,
                benchItem("sodium-acetate", "0.5 M 아세트산나트륨", .reagent, .asset("CabinetBottleSodiumAcetate"), .reportStated),
                benchItem("hcl", "HCl (적가용)", .reagent, .symbol("droplet"), .reportStated),
                benchItem("naoh", "NaOH (적가용)", .reagent, .asset("CabinetBottleSodiumHydroxide"), .reportStated),
                universal,
                benchItem("water", "증류수 (대조군)", .reagent, .symbol("droplet"), .reportStated),
                benchItem("beaker", "비커 2개", .equipment, .asset("Beaker"), .reportStated).at(0, 0.12),
                benchItem("cylinder", "눈금실린더·피펫", .equipment, .asset("GraduatedCylinder"), .reportStated).at(-0.36, 0.12),
                benchItem("dropper", "스포이드", .equipment, .asset("Dropper"), .reportStated).at(0.34, 0.12),
            ]
        }(),
        steps: [
            .init(id: "acid-parts", title: "0.5 M 아세트산의 부피 비율 정하기",
                  detail: "예시 절차는 1 : 1과 4 : 1 두 완충용액을 만듭니다. 그 밖의 비율은 예시 절차에 없는 연습용입니다.",
                  needs: ["acetic-acid", "cylinder"], target: "cylinder", control: parts("acid-parts", "아세트산"),
                  instruments: [.bufferPresets]),
            .init(id: "base-parts", title: "0.5 M 아세트산나트륨의 부피 비율 정하기", needs: ["sodium-acetate", "cylinder"], target: "cylinder",
                  control: parts("base-parts", "아세트산나트륨")),
            .init(id: "mix", title: "완충용액 10 mL 만들기 (대조군은 증류수 10 mL)",
                  detail: "시료는 10 mL 기준입니다(예시 조건). 두 비커 중 하나는 증류수 대조군입니다.", needs: ["beaker", "water"], target: "beaker"),
            .init(id: "indicator", title: "범용지시약 3방울씩 넣고 색 확인",
                  detail: "「한 방울」을 누를 때마다 두 비커에 한 방울씩 들어가 색이 짙어집니다. 3방울이 되면 「기록」할 수 있습니다. 색은 근사 pH 범위만 알려 주는 정성적 방법입니다. 숫자 pH를 항상 함께 확인합니다.",
                  needs: ["universal-indicator", "dropper"], target: "dropper",
                  control: .dose(.drops(key: BufferBench.indicatorKey, label: "범용지시약", count: BufferBench.indicatorDrops...BufferBench.indicatorDrops)),
                  instruments: [.bufferColors]),
            .init(id: "titrant", title: "적가할 HCl·NaOH의 농도 고르기",
                  detail: "묽은 용액을 한 방울씩 적가하는 방식이 일반적인 절차입니다. 한 방울은 0.05 mL로 계산합니다.",
                  control: .choice(.init(key: "titrant", label: "적가 용액 농도", options: [BufferBench.dilute, BufferBench.concentrated],
                                         judgment: false))),
            .init(id: "dose-hcl", title: "두 비커에 HCl을 같은 방울 수로 적가",
                  detail: "+1방울·+5방울을 반복해 누르면 두 비커의 pH와 범용지시약 색이 바로 바뀝니다. 한 방울은 0.05 mL로 계산합니다. 정한 뒤 「기록」으로 수행합니다.",
                  needs: ["hcl", "dropper"], target: "hcl", control: drops("hcl-drops", "HCl")),
            .init(id: "dose-naoh", title: "두 비커에 NaOH를 같은 방울 수로 적가 (선택)",
                  detail: "앞 단계에서 넣은 HCl에 이어 누적됩니다. 넣지 않으려면 건너뜁니다.",
                  needs: ["naoh", "dropper"], target: "naoh", optional: true, control: drops("naoh-drops", "NaOH")),
            .init(id: "compare", title: "완충용액과 증류수의 pH 변화 비교 (ƒ)",
                  detail: "pH는 전하균형 solver 값이고 헨더슨-하셀바흐 값은 이론 비교용입니다. 적가를 더 하려면 「적가로 돌아가기」를 누릅니다.",
                  instruments: [.bufferRewind]),
        ],
        observe: { state in
            var out = LabBenchRows()
            let has = { (id: String) in state.done.contains(id) }
            let c = BufferBench.conditions(state)
            let fresh = BufferBench.conditions(state, withDrops: false)
            let pKa = BufferBench.pKa
            let name = { (pH: Double?) -> String in pH.map(UniversalIndicatorColor.name(at:)) ?? "—" }
            let fx = { (value: Double?) -> String in value.map { fixed($0, 2) } ?? "—" }
            if has("acid-parts") { out.add("acid-parts", "0.5 M 아세트산", "\(c.acidParts)부", estimated: false) }
            if has("base-parts") { out.add("base-parts", "0.5 M 아세트산나트륨", "\(c.baseParts)부", estimated: false) }
            if has("mix") {
                let total = Double(c.acidParts + c.baseParts)
                let capacity = c.capacityMmol(.buffer)
                out.add("mix", "완충용액 \(c.acidParts) : \(c.baseParts)",
                        "[HA] \(fixed(c.acidStockM * Double(c.acidParts) / total, 3)) M · [A⁻] \(fixed(c.baseStockM * Double(c.baseParts) / total, 3)) M (시료 \(fixed(c.sampleML, 0)) mL)\npH \(fx(BufferBench.pH(.buffer, fresh))) (전하균형) · 완충 범위 pH \(fx(pKa.map { $0 - 1 }))~\(fx(pKa.map { $0 + 1 })) · 중화 상한 산 \(fixed(capacity.acid, 2)) mmol, 염기 \(fixed(capacity.base, 2)) mmol\n대조군 증류수 pH \(fx(BufferBench.pH(.water, fresh))) (CO₂를 무시한 계산, 예시 추정값 6.5)",
                        computed: true, estimated: false)
            }
            if has("indicator") {
                let buffer = BufferBench.pH(.buffer, fresh), water = BufferBench.pH(.water, fresh)
                out.add("indicator", "범용지시약 3방울", "완충용액 pH \(fx(buffer)) · \(name(buffer))\n대조군 pH \(fx(water)) · \(name(water))\n색-pH 대응은 문헌값(확인 필요), 구간 사이 색은 앱이 보간한 근사입니다.",
                        estimated: false)
            }
            if has("titrant") { out.add("titrant", "적가 용액", state.choices["titrant"] ?? "—", estimated: false) }
            if has("dose-hcl") { out.add("dose-hcl", "HCl 적가", "\(c.hclDrops)방울 (H⁺ \(fixed(c.addedMmol().hcl, 3)) mmol)", estimated: false) }
            if has("dose-naoh") { out.add("dose-naoh", "NaOH 적가", "\(c.naohDrops)방울 (OH⁻ \(fixed(c.addedMmol().naoh, 3)) mmol)", estimated: false) }
            if has("compare") {
                let bufferStart = BufferBench.pH(.buffer, fresh), bufferNow = BufferBench.pH(.buffer, c)
                let waterStart = BufferBench.pH(.water, fresh), waterNow = BufferBench.pH(.water, c)
                let theory = pKa.flatMap { c.hendersonPH(.buffer, pKa: $0) }
                let delta = { (now: Double?, start: Double?) -> Double? in now.flatMap { n in start.map { n - $0 } } }
                let signed = { (value: Double?) -> String in value.map { ($0 >= 0 ? "+" : "−") + fixed(abs($0), 2) } ?? "—" }
                let bufferDelta = delta(bufferNow, bufferStart), waterDelta = delta(waterNow, waterStart)
                var text = "완충용액: 첨가 전 \(fx(bufferStart)) → 현재 \(fx(bufferNow)) (전하균형) · 헨더슨-하셀바흐 \(fx(theory)) (이론) · ΔpH \(signed(bufferDelta)) · \(name(bufferNow))\n증류수: 첨가 전 \(fx(waterStart)) → 현재 \(fx(waterNow)) · ΔpH \(signed(waterDelta)) · \(name(waterNow))"
                if let bufferDelta, let waterDelta, abs(waterDelta) > 0 {
                    text += "\n완충용액의 |ΔpH| \(fixed(abs(bufferDelta), 2))는 증류수 |ΔpH| \(fixed(abs(waterDelta), 2))의 \(fixed(abs(bufferDelta) / abs(waterDelta) * 100, 0)) %"
                }
                if theory == nil, c.totalDrops > 0 { text += "\n완충 성분이 소진되어 헨더슨-하셀바흐 식을 쓸 수 없습니다(완충용량 초과)." }
                out.add("compare", "pH 변화 비교", text, computed: true, estimated: false)
            }
            return out.rows
        },
        vessels: { state in
            guard state.done.contains("mix") else { return [] }
            let c = BufferBench.conditions(state)
            let count = BufferBench.indicatorCount(state), colored = count > 0
            let strength = Double(count) / Double(BufferBench.indicatorDrops)
            let vessel = { (id: String, label: String, pH: Double?) -> LabBenchVessel in
                let text = pH.map { "pH \(fixed($0, 2))" } ?? "pH —"
                guard colored, let pH else {
                    return .init(id: id, label: "\(label) · \(text)", shape: .beaker, color: LabBenchColor(236, 240, 240),
                                 colorName: colored ? "—" : "무색 (지시약 넣기 전)", itemID: "beaker", level: BufferBench.level(c))
                }
                let color = UniversalIndicatorColor.color(at: pH)
                let name = UniversalIndicatorColor.name(at: pH)
                return .init(id: id, label: "\(label) · \(text)", shape: .beaker,
                             color: vesselColor(IndicatorColor(red: color.red, green: color.green, blue: color.blue, opacity: 0.8 * strength)),
                             colorName: count < BufferBench.indicatorDrops ? "\(name) (옅게, 지시약 \(count)/\(BufferBench.indicatorDrops)방울)" : name,
                             itemID: "beaker", level: BufferBench.level(c))
            }
            return [vessel("buffer", "완충용액 \(c.acidParts) : \(c.baseParts)", BufferBench.pH(.buffer, c)),
                    vessel("water", "대조군 · 증류수", BufferBench.pH(.water, c))]
        },
        record: { state in
            let c = BufferBench.conditions(state)
            guard let buffer = BufferBench.pH(.buffer, c), let water = BufferBench.pH(.water, c) else { return (0, 0) }
            return (buffer, water)
        })
}
