// LabBenchVolumetric.swift
// 2주차 부피측정 기구의 검정. 구형 화면(VolumetricSimulator)의 모델(VolumetricTool·VolumetricPhysics·VolumetricSummary)을 그대로 호출합니다.
// 근거는 일반적인 부피측정 검정 절차와 앱 예시 기록값입니다. 관 안지름·기구 편차·시선 시차·시드는 앱 기본값이라 해당 모의 값에는 추정 표기가 붙습니다.

import ChemCore
import Foundation

enum VolumetricBench {
    struct Trial { let id: String, tool: VolumetricTool, number: Int }

    /// 부피피펫 5회 → 뷰렛 5회 → 부피플라스크 3회.
    static let trials: [Trial] = VolumetricTool.allCases.flatMap { tool in
        (1...tool.trialCount).map { Trial(id: "\(tool.rawValue)-\($0)", tool: tool, number: $0) }
    }

    static var density: Double? { LabBenchDefinition.catalogReagent("water")?.properties["density"]?.value }

    /// 회차마다 4단계: 채우기(fill) → 액면·시선 맞추기(adjust) → 옮겨 저울 읽기·기록(회차 id). 영점(tare)은 처음 한 번입니다.
    static func levelKey(_ trial: Trial) -> String { "level-\(trial.id)" }
    static func eyeKey(_ trial: Trial) -> String { "eye-\(trial.id)" }
    static func massKey(_ trial: Trial) -> String { "mass-\(trial.id)" }
    static func fillID(_ trial: Trial) -> String { "fill-\(trial.id)" }
    static func adjustID(_ trial: Trial) -> String { "adjust-\(trial.id)" }

    /// 구형 기본 시선: 회차마다 시드로 정해진 값에서 시작합니다(VolumetricSimulator.beginTrial).
    static func defaultEye(_ trial: Trial) -> Double { VolumetricPhysics.draw(trial.tool, trial: trial.number - 1).eye }

    static func eye(_ trial: Trial, in state: LabBenchState) -> Double { state.inputs[eyeKey(trial)] ?? defaultEye(trial) }

    /// 그 회차의 모의 판독. 액면은 사용자가 맞춘 값이고 기구 편차는 시드로 정해집니다. 시선은 실제 부피에 영향을 주지 않습니다.
    static func massG(_ trial: Trial, levelMM: Double) -> Double? {
        density.map {
            VolumetricPhysics.balanceReading(massG: VolumetricPhysics.trueVolumeML(trial.tool, trial: trial.number - 1, levelMM: levelMM) * $0)
        }
    }

    /// 렌즈에 보이는 액면-표선 간격(구형 apparentGapMM). 시선을 주면 그 시선으로, 아니면 구형 기본 시선으로 계산합니다.
    static func gapMM(_ trial: Trial, levelMM: Double, eye: Double? = nil) -> Double {
        VolumetricPhysics.apparentGapMM(levelMM: levelMM, eye: eye ?? defaultEye(trial))
    }

    static func gapText(_ gap: Double) -> String {
        abs(gap) < 0.05 ? "겉보기로 표선과 일치"
            : "겉보기로 표선보다 \(gap > 0 ? "위" : "아래") \(LabBenchDefinition.fixed(abs(gap), 2)) mm"
    }

    static func eyeText(_ eye: Double) -> String { eye < -0.05 ? "아래에서 올려봄" : eye > 0.05 ? "위에서 내려봄" : "수평" }

    /// 지금 하는 회차(읽기까지 끝나지 않은 첫 회차). 모두 끝났으면 nil.
    static func current(_ state: LabBenchState) -> Trial? { trials.first { !state.done.contains($0.id) } }

    /// 저울 표시값(구형 balanceDisplay): 영점 전 빈 비커 60.0 g → 영점 0.0 g → 옮긴 뒤 판독. 다음 회차를 채우기 시작하면 비운 비커로 돌아가 0.0 g입니다.
    static func balanceG(_ state: LabBenchState) -> Double {
        guard state.done.contains("tare") else { return VolumetricPhysics.containerG }
        guard let index = trials.lastIndex(where: { state.done.contains($0.id) }), let level = state.inputs[levelKey(trials[index])],
              let mass = massG(trials[index], levelMM: level)
        else { return 0 }
        if index + 1 < trials.count, state.done.contains(fillID(trials[index + 1])) { return 0 }
        return mass
    }

    static func balanceNote(_ state: LabBenchState) -> String {
        guard state.done.contains("tare") else { return "빈 비커 포함 (영점 전)" }
        return balanceG(state) > 0 ? "옮긴 증류수 판독 (0.1 g 단위)" : "영점 맞춤 (빈 비커)"
    }

    static func masses(_ tool: VolumetricTool, in state: LabBenchState) -> [Double] {
        trials.filter { $0.tool == tool && state.done.contains($0.id) }.compactMap { trial in
            state.inputs[levelKey(trial)].flatMap { massG(trial, levelMM: $0) }
        }
    }

    static func summary(_ tool: VolumetricTool, in state: LabBenchState) -> VolumetricSummary? {
        let values = masses(tool, in: state)
        guard values.count == tool.trialCount, let density else { return nil }
        return try? VolumetricSummary(massesG: values, densityGramsPerML: density)
    }
}

extension LabBenchDefinition {
    private static func trialSteps(_ trial: VolumetricBench.Trial) -> [LabBenchStep] {
        let tool = trial.tool
        let label = "\(tool.title) · \(trial.number)/\(tool.trialCount)회"
        let seed = VolumetricBench.defaultEye(trial)
        return [
            .init(id: VolumetricBench.fillID(trial), title: "\(label) — 증류수를 표선 근처까지 채우기",
                  detail: "증류수를 표선 바로 아래까지 채웁니다. 이어서 액면을 표선에 맞춥니다(시작 \(fixed(VolumetricPhysics.startLevelMM, 1)) mm).",
                  needs: [tool.rawValue, "water", "beaker", "balance"], target: tool.rawValue,
                  instruments: [.volumetricConditions(tool: tool.rawValue)]),
            .init(id: VolumetricBench.adjustID(trial), title: "\(label) — 액면을 표선에 맞추기 (확대 렌즈·시선)",
                  detail: "확대 렌즈에서 메니스커스 바닥이 표선(가로선)에 닿도록 액면을 미세 조절합니다. 눈높이가 수평이어야 시차가 없고, 시선이 벗어나면 겉보기 간격이 어긋납니다(이 회차의 시작 시선은 모의 시드 값, 시차는 앱 기본값).",
                  needs: [tool.rawValue], target: tool.rawValue,
                  control: .quantity(.init(key: VolumetricBench.levelKey(trial), label: "액면 위치(표선 기준, +가 위)", unit: "mm",
                                           range: VolumetricPhysics.levelRangeMM, step: 0.05,
                                           defaultValue: VolumetricPhysics.startLevelMM, coarseStep: 0.5, previews: true,
                                           companions: [.init(key: VolumetricBench.eyeKey(trial), range: -1...1, defaultValue: seed)])),
                  instruments: [.volumetricLens(trial: trial.id)]),
            .init(id: trial.id, title: "\(label) — 비커로 옮겨 저울 읽기·회차 기록",
                  detail: "옮긴 증류수의 질량을 저울에서 읽어 기록합니다. 저울은 0.1 g 단위로만 표시합니다.",
                  needs: [tool.rawValue, "water", "beaker", "balance"], target: "balance",
                  instruments: [.volumetricBalance],
                  onPerform: { state in
                      if let level = state.inputs[VolumetricBench.levelKey(trial)], let mass = VolumetricBench.massG(trial, levelMM: level) {
                          state.inputs[VolumetricBench.massKey(trial)] = mass
                      }
                  }),
        ]
    }

    private static func summaryStep(_ tool: VolumetricTool) -> LabBenchStep {
        .init(id: "summary-\(tool.rawValue)", title: "\(tool.title) 평균·SD·RSD 계산 (ƒ)",
              detail: "질량 ÷ 물의 밀도로 부피를 구하고 표본표준편차(n−1)를 씁니다. 예시 기록값을 나란히 보여 줍니다.")
    }

    static let volumetric = LabBenchDefinition(
        week: 2, title: "부피측정 기구의 검정", scenarioRaw: "volumetric-pipette",
        basis: .reportStated, basisDetail: "일반적인 부피측정 검정 절차 · 예시 기록값", estimated: false,
        items: [
            benchItem("water", "증류수", .reagent, .symbol("droplet"), .reportStated, detail: "25.0 ℃, 밀도는 시약 정보의 값"),
            benchItem("beaker", "비커", .equipment, .asset("Beaker"), .reportStated).at(0.12, 0.12),
            benchItem("balance", "전자저울 (0.1 g)", .equipment, .asset("ElectronicBalance"), .reportStated).at(-0.12, 0.12),
            benchItem("pipette", "부피피펫 10 mL", .equipment, .asset("VolumetricPipette10mL"), .reportStated).at(-0.42, 0.1),
            benchItem("burette", "뷰렛 (0~10 mL 구간)", .equipment, .asset("Burette"), .reportStated).at(-0.68, 0.1),
            benchItem("flask", "부피플라스크 50 mL", .equipment, .asset("VolumetricFlask50mL"), .reportStated).at(0.46, 0.1),
        ],
        steps: [
            .init(id: "tare", title: "빈 비커를 저울에 올리고 영점 맞추기",
                  detail: "비커를 비운 상태로 저울의 영점을 맞춥니다. 기구를 바꿀 때에도 비커는 비워 같은 영점을 씁니다.",
                  needs: ["beaker", "balance"], target: "balance",
                  instruments: [.volumetricBalance, .volumetricConditions(tool: "")]),
        ] + VolumetricBench.trials.flatMap { trialSteps($0) } + VolumetricTool.allCases.map { summaryStep($0) },
        observe: { state in
            var out = LabBenchRows()
            if state.done.contains("tare") { out.add("tare", "저울 영점", "0.0 g", estimated: false) }
            for trial in VolumetricBench.trials {
                let level = state.inputs[VolumetricBench.levelKey(trial)]
                let eye = VolumetricBench.eye(trial, in: state)
                if state.done.contains(VolumetricBench.adjustID(trial)), let level {
                    out.add(VolumetricBench.adjustID(trial), "\(trial.tool.title) · \(trial.number)회차 액면 맞춤",
                            "액면 \(fixed(level, 2)) mm · 시선 \(VolumetricBench.eyeText(eye)) · \(VolumetricBench.gapText(VolumetricBench.gapMM(trial, levelMM: level, eye: eye)))")
                }
                if state.done.contains(trial.id), let level, let mass = VolumetricBench.massG(trial, levelMM: level) {
                    out.add(trial.id, "\(trial.tool.title) · \(trial.number)회차",
                            "액면 \(fixed(level, 2)) mm · \(VolumetricBench.gapText(VolumetricBench.gapMM(trial, levelMM: level, eye: eye))) · 저울 \(fixed(mass, 1)) g")
                }
            }
            for tool in VolumetricTool.allCases where state.done.contains("summary-\(tool.rawValue)") {
                guard let result = VolumetricBench.summary(tool, in: state) else { continue }
                let reported = tool.report
                out.add("summary-\(tool.rawValue)", "\(tool.title) 요약",
                        "내 결과 평균 \(fixed(result.meanML, 2)) mL · SD \(fixed(result.sdML, 2)) mL · RSD \(fixed(result.rsdPercent, 2)) % · 오차 \(fixed(result.meanML - tool.nominalML, 2)) mL\n예시 기록값 평균 \(fixed(reported.mean, 2)) mL · SD \(fixed(reported.sd, 2)) mL · RSD \(fixed(reported.rsd, 2)) % (앱 예시값)",
                        computed: true, estimated: false)
            }
            return out.rows
        },
        vessels: { state in
            let clear = LabBenchColor(236, 240, 240), water = LabBenchColor(190, 220, 240)
            var out: [LabBenchVessel] = []
            // 지금 회차의 기구: 채운 뒤부터 액면과 겉보기 간격을 글자로 보여 줍니다(3D 용액은 그리지 않음).
            if let trial = VolumetricBench.current(state), state.done.contains(VolumetricBench.fillID(trial)) {
                let level = state.inputs[VolumetricBench.levelKey(trial)] ?? VolumetricPhysics.startLevelMM
                let eye = VolumetricBench.eye(trial, in: state)
                out.append(.init(id: "tool", label: "\(trial.tool.title) \(trial.number)회차 · 액면 \(fixed(level, 2)) mm", shape: .beaker, color: water,
                                 colorName: "물 · 시선 \(VolumetricBench.eyeText(eye)), \(VolumetricBench.gapText(VolumetricBench.gapMM(trial, levelMM: level, eye: eye)))",
                                 itemID: trial.tool.rawValue, drawsLiquid: false))
            }
            out.append(.init(id: "balance", label: "전자저울 · \(fixed(VolumetricBench.balanceG(state), 1)) g", shape: .beaker, color: clear,
                             colorName: VolumetricBench.balanceNote(state), itemID: "balance", drawsLiquid: false))
            guard state.done.contains("tare") else { return out }
            if VolumetricBench.balanceG(state) > 0, let last = VolumetricBench.trials.last(where: { state.done.contains($0.id) }),
               let level = state.inputs[VolumetricBench.levelKey(last)], let mass = VolumetricBench.massG(last, levelMM: level) {
                let eye = VolumetricBench.eye(last, in: state)
                out.append(.init(id: "beaker", label: "\(last.tool.title) \(last.number)회차 · 저울 \(fixed(mass, 1)) g", shape: .beaker, color: water,
                                 colorName: "물 · 액면 \(fixed(level, 2)) mm, \(VolumetricBench.gapText(VolumetricBench.gapMM(last, levelMM: level, eye: eye)))",
                                 estimated: true, itemID: "beaker"))
            } else {
                out.append(.init(id: "beaker", label: "비커 · 저울 0.0 g (영점)", shape: .beaker, color: clear, colorName: "비어 있음", itemID: "beaker", drawsLiquid: false))
            }
            return out
        },
        record: { state in
            let tool = VolumetricTool.pipette
            return (tool.nominalML, VolumetricBench.summary(tool, in: state)?.meanML ?? 0)
        })
}
