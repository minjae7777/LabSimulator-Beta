// LabBenchInstruments.swift
// 공통 실험대 조작 창에 끼워 넣는 주차·단계별 계기 뷰(SwiftUI). 한 곳(LabBenchInstruments의 switch)에서 단계의 instruments를 그립니다.
// 뷰렛 조작(꼭지 유량·한 방울·젓기·재충전·메니스커스 눈금), 적정곡선, 정답 보기, 오차 조절, 탈색 표시를 구형 부품
// (BuretteFlow·TitrationBench.drawLens·TitrationPlot·TitrationErrorControls)을 그대로 재사용해 만듭니다.

import ChemCore
import SwiftUI

/// 단계에 붙은 추가 계기들.
struct LabBenchInstruments: View {
    let model: LabBenchModel
    let step: LabBenchStep

    var body: some View {
        ForEach(Array(step.instruments.enumerated()), id: \.offset) { _, instrument in
            switch instrument {
            case .titrationPlot(let indicator): LabBenchPlotPanel(model: model, step: step, indicator: indicator)
            case .equivalence: LabBenchEquivalencePanel(model: model, step: step)
            case .errors: LabBenchErrorPanel(model: model)
            case .fade: LabBenchFadePanel(model: model, step: step)
            case .volumetricLens(let trial): LabBenchVolumetricLensPanel(model: model, step: step, trialID: trial)
            case .volumetricBalance: LabBenchBalancePanel(model: model)
            case .volumetricConditions(let tool): LabBenchVolumetricConditions(tool: VolumetricTool(rawValue: tool))
            case .precipitationErrors: LabBenchPrecipitationErrors(model: model)
            case .molarMasses: LabBenchMolarMasses()
            case .precipitationCompare: LabBenchPrecipitationCompare(model: model)
            case .bufferPresets: LabBenchBufferPresets(model: model)
            case .bufferColors: LabBenchBufferColors()
            case .bufferRewind: LabBenchBufferRewind(model: model)
            }
        }
    }
}

/// 구형의 출처 표기(배지 + 상세)를 그대로 보여 줍니다.
struct LabBenchSourceNote: View {
    let source: SourcedValue

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SourceBadge(source: source.source, needsConfirmation: source.needsConfirmation)
            Text(source.sourceDetail).benchFont(11).foregroundStyle(BenchTone.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 뷰렛 조작

struct LabBenchBuretteControls: View {
    let model: LabBenchModel
    let step: LabBenchStep
    let dose: LabBenchStep.Dose
    @State private var firstReading = ""
    @FocusState private var focused: Bool

    var body: some View {
        let locked = model.state.done.contains(step.id) || model.state.recorded
        let drop = model.dropML
        VStack(alignment: .leading, spacing: 8) {
            TimelineView(.animation(minimumInterval: 0.15, paused: !model.flowRunning)) { timeline in
                readout(at: timeline.date)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("꼭지 유량 \(simNumber(model.flowRate, 1)) mL/s (최대 \(simNumber(model.maximumFlow, 1)) mL/s)").benchFont(12, .semibold)
                Slider(value: Binding(get: { model.flowRate }, set: { model.setRate(step, $0) }), in: 0...model.maximumFlow)
                    .disabled(locked)
                    .accessibilityLabel("꼭지 유량, mL/s")
                    .accessibilityValue("\(simNumber(model.flowRate, 1)) mL/s")
                    .accessibilityIdentifier("lab-bench-flow")
            }
            Button("꼭지 닫기") { model.setRate(step, 0) }
                .buttonStyle(BenchButton())
                .disabled(locked || !model.flowRunning)
                .accessibilityLabel("꼭지 닫기, 유량 0")
                .accessibilityIdentifier("lab-bench-flow-close")
            // 창 폭이 좁으면 단추를 세로로 쌓아 글자가 잘리지 않게 합니다.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { dropButtons(drop: drop) }
                VStack(spacing: 8) { dropButtons(drop: drop) }
            }
            .buttonStyle(BenchButton())
            .disabled(locked)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { otherButtons }
                VStack(spacing: 8) { otherButtons }
            }
            .buttonStyle(BenchButton())
            .disabled(locked)
            refill(locked: locked)
        }
    }

    @ViewBuilder
    private func dropButtons(drop: Double) -> some View {
        Button("한 방울 +\(simNumber(drop)) \(dose.unit)") { model.addDose(step) }
            .lineLimit(1)
            .accessibilityLabel("\(dose.label) 한 방울 더하기, \(simNumber(drop)) \(dose.unit)")
            .accessibilityIdentifier("lab-bench-dose-drop")
        if let big = dose.bigAmount {
            Button("큰 단위 +\(big.formatted()) \(dose.unit)") { model.addDose(step, big: true) }
                .lineLimit(1)
                .accessibilityLabel("\(dose.label) 큰 단위 더하기, \(big.formatted()) \(dose.unit)")
                .accessibilityIdentifier("lab-bench-dose-big")
        }
    }

    @ViewBuilder
    private var otherButtons: some View {
        // 비우기는 주 버튼 아래 구분선 밖(LabBenchUndo)에 둡니다.
        Button("젓기") { model.stir(step) }
            .lineLimit(1)
            .accessibilityIdentifier("lab-bench-stir")
    }

    private func readout(at date: Date) -> some View {
        let live = model.readout(step, at: date)
        let vessel = model.vessels(at: date).first { $0.itemID != step.target }
        return HStack(alignment: .top, spacing: 10) {
            if let live { LabBenchMeniscus(volume: live.segment, capacity: live.capacity) }
            VStack(alignment: .leading, spacing: 3) {
                if let live {
                    Text("현재 눈금 \(simNumber(live.segment)) mL").benchFont(14, .bold)
                    Text("\(dose.label) 누적 \(simNumber(live.total)) \(dose.unit)").benchFont(12, .semibold)
                        .accessibilityIdentifier("lab-bench-dose-total")
                    Text(live.refilled ? "재충전함 · 두 번째 구간 눈금 (구간 용량 \(live.capacity.formatted()) mL)"
                         : "구간 용량 \(live.capacity.formatted()) mL").benchFont(11).foregroundStyle(BenchTone.muted)
                }
                if let vessel {
                    Text(vessel.label).benchFont(12).fixedSize(horizontal: false, vertical: true)
                    Text(vessel.colorName).benchFont(12).foregroundStyle(BenchTone.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func refill(locked: Bool) -> some View {
        if let live = model.readout(step, at: .now), dose.burette?.refillable == true {
            if live.refilled, let first = model.state.refills[dose.key] {
                Text("첫 구간 \(simNumber(first)) mL + 두 번째 구간 \(simNumber(live.segment)) mL = \(simNumber(live.total)) mL")
                    .benchFont(12, .semibold)
                    .accessibilityIdentifier("lab-bench-refill-sum")
            } else if live.segment >= live.capacity {
                VStack(alignment: .leading, spacing: 6) {
                    Label("뷰렛을 다시 채우세요", image: "triangle-alert").benchFont(13, .semibold)
                    Text("채우기 전에 첫 구간의 최종 눈금을 읽어 입력하세요.").benchFont(12).foregroundStyle(BenchTone.muted)
                    TextField("첫 구간 최종 눈금 (mL)", text: $firstReading)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(submit)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .accessibilityIdentifier("lab-bench-first-reading")
                    Button("다시 채우기", action: submit)
                        .buttonStyle(BenchButton(kind: .primary))
                        .disabled(locked || AnalysisTemplate.Input.number(firstReading) == nil)
                        .accessibilityIdentifier("lab-bench-refill")
                }
            }
        }
    }

    private func submit() {
        model.refill(step, firstReading: AnalysisTemplate.Input.number(firstReading))
        focused = false
    }
}

/// 메니스커스 확대 눈금: 구형 돋보기 그림(TitrationBench.drawLens)을 그대로 그려 현재 눈금 둘레만 보여 줍니다.
struct LabBenchMeniscus: View {
    let volume: Double
    let capacity: Double

    var body: some View {
        // drawLens는 캔버스 비율로 돋보기 사각형을 정하므로, 가상 캔버스에 그린 뒤 그 사각형만 잘라 보여 줍니다.
        let canvas = CGSize(width: 360, height: 300)
        let bench = TitrationBench(flaskURL: nil, flow: BuretteFlow(), look: { _ in BenchLook(flask: BenchLook.colorless) },
                                   dropML: 0.05, capacity: capacity, maximumFlow: 4, active: false, magnified: true, setRate: { _ in })
        Canvas { context, _ in
            var shifted = context
            shifted.translateBy(x: -canvas.width * 0.68, y: -canvas.height * 0.12)
            bench.drawLens(in: shifted, size: canvas, volume: volume)
        }
        .frame(width: canvas.width * 0.28, height: canvas.height * 0.37)
        .accessibilityElement()
        .accessibilityLabel("메니스커스 확대 눈금")
        .accessibilityValue("\(simNumber(volume)) mL")
    }
}

// MARK: - 적정곡선 · 정답 보기

private struct LabBenchAnswerToggle: View {
    @Bindable var model: LabBenchModel

    var body: some View {
        Toggle("정답 보기 (당량점)", isOn: $model.showAnswer)
            .toggleStyle(.switch)
            .benchFont(13, .semibold)
            .accessibilityIdentifier("lab-bench-answer")
    }
}

/// 5주차: 구형 TitrationPlot(변색 범위 띠, 현재 점, 정답 보기 시 당량점). 접어 둘 수 있습니다.
struct LabBenchPlotPanel: View {
    let model: LabBenchModel
    let step: LabBenchStep
    let indicator: String
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("적정곡선 · 정답 보기", isExpanded: $expanded) {
            if let curve = IndicatorBench.curve(model.state), let dye = IndicatorBench.scale(SimulationIndicator(rawValue: indicator) ?? .phenolphthalein) {
                VStack(alignment: .leading, spacing: 6) {
                    LabBenchAnswerToggle(model: model)
                    TimelineView(.animation(minimumInterval: 0.15, paused: !model.flowRunning)) { timeline in
                        let volume = model.readout(step, at: timeline.date)?.total ?? 0
                        TitrationPlot(curve: curve, volume: volume, band: dye.range, answer: model.showAnswer)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("적정곡선, NaOH \(simNumber(volume)) mL, \(IndicatorBench.phText(curve.pH(at: volume))), 변색 범위 pH \(simNumber(dye.range.lowerBound, 1))~\(simNumber(dye.range.upperBound, 1))")
                    }
                    if model.showAnswer {
                        Text("당량점 \(simNumber(curve.equivalenceML)) mL · pH \(simNumber(curve.equivalencePH))\n반당량점 pH \(simNumber(curve.halfEquivalencePH))")
                            .benchFont(12).accessibilityIdentifier("lab-bench-equivalence")
                    }
                }
                .padding(.top, 6)
            }
        }
        .benchFont(13, .semibold)
        .accessibilityIdentifier("lab-bench-plot")
    }
}

/// 7주차: 구형 정답 보기(당량점).
struct LabBenchEquivalencePanel: View {
    let model: LabBenchModel
    let step: LabBenchStep

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabBenchAnswerToggle(model: model)
            if model.showAnswer, let redox = RedoxBench.model(step.id.hasPrefix("s") ? .standardization : .peroxide, model.state) {
                Text("당량점 \(simNumber(redox.equivalenceML)) mL").benchFont(12).accessibilityIdentifier("lab-bench-equivalence")
            }
        }
    }
}

// MARK: - 오차 조절

/// 구형 TitrationErrorControls를 그대로 씁니다(종말점 초과 1…20방울, 시차 0.01…1 mL 위/아래, 기포 0.01…1 mL).
struct LabBenchErrorPanel: View {
    let model: LabBenchModel

    var body: some View {
        TitrationErrorControls(
            errors: Binding(get: { LabBenchTitrationErrors.errors(model.state) }, set: { model.setErrors($0) }),
            showsBalance: false)
            .disabled(model.state.recorded)
    }
}

// MARK: - 7주차 탈색

/// 방울 직후의 보라색이 약 X s에 걸쳐 플라스크 색으로 바뀝니다(점멸이 아니라 한 방향의 색 변화). 색과 함께 글자로 전합니다.
struct LabBenchFadePanel: View {
    let model: LabBenchModel
    let step: LabBenchStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let part: RedoxPart = step.id.hasPrefix("s") ? .standardization : .peroxide
        let total = model.readout(step, at: .now)?.total ?? 0
        if let redox = RedoxBench.model(part, model.state) {
            let fade = redox.fadeSeconds(at: total)
            // 동작 줄이기: 색이 바뀌는 과정을 그리지 않고 최종 색과 탈색 시간 글자만 보여 줍니다.
            let active = !reduceMotion && model.lastDropAt.map { Date.now.timeIntervalSince($0) < (fade ?? 0) + 0.3 } ?? false
            TimelineView(.animation(minimumInterval: 0.15, paused: !active)) { timeline in
                let elapsed = reduceMotion ? nil : model.lastDropAt.map { timeline.date.timeIntervalSince($0) }
                let progress = fade.map { fade in elapsed.map { min(max($0 / max(fade, 0.01), 0), 1) } ?? 1 } ?? 1
                let drop = RedoxModel.permanganate, end = redox.flaskColor(at: total)
                let color = Color(red: drop.red + (end.red - drop.red) * progress, green: drop.green + (end.green - drop.green) * progress,
                                  blue: drop.blue + (end.blue - drop.blue) * progress,
                                  opacity: drop.opacity + (end.opacity - drop.opacity) * progress)
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 4).fill(color)
                        .frame(width: 36, height: 36)
                        .overlay { RoundedRectangle(cornerRadius: 4).stroke(BenchTone.muted, lineWidth: 1) }
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fade.map { "탈색 약 \(simNumber($0, 1)) s" } ?? "당량점 이후 · 색 유지").benchFont(13, .semibold)
                        Text(fade == nil ? "연분홍색이 유지됩니다. 30초 지속되면 종말점입니다."
                             : "방울 직후 보라색이 \(redox.colorLabel(at: total))으로 바뀌는 시간입니다 (앱 연습값)").benchFont(11).foregroundStyle(BenchTone.muted)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("lab-bench-fade")
            }
        }
    }
}


// MARK: - 2주차: 확대 렌즈·저울·조건

/// 구형 확대 렌즈(VolumetricLens)와 액면·시선 조절. 조절 중인 초안 값으로 겉보기 간격(액면 + 시선 × 시차)을 바로 그립니다.
/// 시선은 겉보기 간격만 바꾸고 실제 부피에는 영향을 주지 않습니다.
struct LabBenchVolumetricLensPanel: View {
    let model: LabBenchModel
    let step: LabBenchStep
    let trialID: String

    var body: some View {
        if let trial = VolumetricBench.trials.first(where: { $0.id == trialID }), case .quantity(let quantity) = step.control {
            let locked = model.state.done.contains(step.id) || model.state.recorded
            let level = Binding(get: { model.draftQuantity[quantity.key] ?? quantity.defaultValue },
                                set: { model.draftQuantity[quantity.key] = $0 })
            let eyeKey = VolumetricBench.eyeKey(trial)
            let eye = Binding(get: { model.draftQuantity[eyeKey] ?? VolumetricBench.defaultEye(trial) }, set: { model.draftQuantity[eyeKey] = $0 })
            let gap = VolumetricBench.gapMM(trial, levelMM: level.wrappedValue, eye: eye.wrappedValue)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    VolumetricLens(gapMM: gap)
                        .scaleEffect(0.8, anchor: .topLeading)
                        .frame(width: 120, height: 152, alignment: .topLeading)
                        .accessibilityElement()
                        .accessibilityLabel("확대 렌즈")
                        .accessibilityValue(VolumetricBench.gapText(gap))
                        .accessibilityIdentifier("lab-bench-lens")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(VolumetricBench.gapText(gap)).benchFont(13, .semibold)
                        Text("액면 \(simNumber(level.wrappedValue)) mm · 시선 \(VolumetricBench.eyeText(eye.wrappedValue))").benchFont(12)
                        Text("겉보기 간격 = 액면 + 시선 × \(simNumber(VolumetricPhysics.eyeParallaxMM, 1)) mm").benchFont(11).foregroundStyle(BenchTone.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Slider(value: level, in: quantity.range, step: 0.01) { Text("액면 높이") }
                    .disabled(locked)
                    .accessibilityLabel("액면 높이, mm")
                    .accessibilityValue(VolumetricBench.gapText(gap))
                    .accessibilityIdentifier("lab-bench-level")
                Slider(value: eye, in: -1...1) { Text("시선 높이") }
                    .disabled(locked)
                    .accessibilityLabel("시선 높이")
                    .accessibilityValue(VolumetricBench.eyeText(eye.wrappedValue))
                    .accessibilityIdentifier("lab-bench-eye")
                Text("시선 높이 \(VolumetricBench.eyeText(eye.wrappedValue)) (−1 아래 … +1 위)").benchFont(12).foregroundStyle(BenchTone.muted)
            }
        }
    }
}

/// 실시간 저울 표시(0.1 g): 빈 비커 60.0 g → 영점 0.0 g → 옮긴 뒤 판독.
struct LabBenchBalancePanel: View {
    let model: LabBenchModel

    var body: some View {
        let grams = VolumetricBench.balanceG(model.state)
        VStack(alignment: .leading, spacing: 2) {
            Text("저울 \(simNumber(grams, 1)) g").benchFont(20, .bold).monospacedDigit()
            Text(VolumetricBench.balanceNote(model.state)).benchFont(12).foregroundStyle(BenchTone.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("저울")
        .accessibilityValue("\(simNumber(grams, 1)) g, \(VolumetricBench.balanceNote(model.state))")
        .accessibilityIdentifier("lab-bench-balance")
    }
}

/// 구형 조건 패널: 값과 출처를 한곳에서 봅니다.
struct LabBenchVolumetricConditions: View {
    let tool: VolumetricTool?

    private static func sourced(_ source: SourceKind, _ detail: String) -> SourcedValue {
        SourcedValue(value: nil, upperValue: nil, qualifier: nil, unit: "", source: source, sourceDetail: detail,
                     needsConfirmation: false, alternatives: [])
    }

    var body: some View {
        DisclosureGroup("조건 · 출처") {
            VStack(alignment: .leading, spacing: 6) {
                if let density = LabBenchDefinition.catalogReagent("water")?.properties["density"] {
                    row("물의 밀도 \(simNumber(density.value ?? 0, 5)) g/cm³", density)
                }
                row("수온 \(simNumber(VolumetricPhysics.temperatureC, 1)) ℃", Self.sourced(.reportStated, "예시 조건 — 수온 25.0℃"))
                row("저울 해상도 \(simNumber(VolumetricPhysics.resolutionG, 1)) g", Self.sourced(.reportStated, "예시 조건 — 질량은 0.1 g 단위까지 기록"))
                if let tool {
                    row("관 안지름 \(simNumber(tool.boreMM, 0)) mm", Self.sourced(.appDefault, "표선 부근 내경 가정. 액면 1 mm당 \(simNumber(tool.mlPerMM, 3)) mL"))
                    row("기구 고유 편차 SD \(simNumber(tool.instrumentSDML)) mL",
                        Self.sourced(.appDefault, "시드 고정 난수(시드 \(VolumetricPhysics.seed)). 회차마다 같은 값"))
                    row("시선 시차 ±\(simNumber(VolumetricPhysics.eyeParallaxMM, 1)) mm",
                        Self.sourced(.appDefault, "시선이 수평에서 가장 벗어날 때 액면이 어긋나 보이는 크기"))
                }
            }
            .padding(.top, 6)
        }
        .benchFont(13, .semibold)
        .accessibilityIdentifier("lab-bench-conditions")
    }

    private func row(_ text: String, _ value: SourcedValue) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).benchFont(12, .semibold)
            LabBenchSourceNote(source: value)
        }
    }
}

// MARK: - 3주차: 오차 3종·몰질량·비교

/// 구형 오차 3종을 독립적으로 켜고 끄고 크기(%)를 조절합니다(옮길 때 손실 1…50 %, 거름종이 통과 1…60 %, 건조 불충분).
struct LabBenchPrecipitationErrors: View {
    let model: LabBenchModel

    private func edit(_ change: (inout PrecipitationErrors) -> Void) {
        var errors = StoichiometryBench.errors(model.state)
        change(&errors)
        model.setPrecipitationErrors(errors)
    }

    var body: some View {
        let errors = StoichiometryBench.errors(model.state)
        let locked = model.state.done.contains(StoichiometryBench.errorsStep) || model.state.recorded
        VStack(alignment: .leading, spacing: 6) {
            Toggle("옮길 때 손실", isOn: Binding(get: { errors.transferLoss }, set: { on in edit { $0.transferLoss = on } }))
                .accessibilityIdentifier("lab-bench-error-transfer")
            if errors.transferLoss {
                Stepper("마른 침전 \(simNumber(errors.transferLossPercent, 0)) % 쏟음",
                        value: Binding(get: { errors.transferLossPercent }, set: { value in edit { $0.transferLossPercent = value } }),
                        in: 1...50, step: 1)
                    .accessibilityIdentifier("lab-bench-error-transfer-percent")
            }
            Toggle("거름종이 통과 손실", isOn: Binding(get: { errors.filtrateLoss }, set: { on in edit { $0.filtrateLoss = on } }))
                .accessibilityIdentifier("lab-bench-error-filtrate")
            if errors.filtrateLoss {
                Stepper("미세 입자 \(simNumber(errors.filtrateLossPercent, 0)) % 통과",
                        value: Binding(get: { errors.filtrateLossPercent }, set: { value in edit { $0.filtrateLossPercent = value } }),
                        in: 1...60, step: 1)
                    .accessibilityIdentifier("lab-bench-error-filtrate-percent")
            }
            Toggle("건조 불충분", isOn: Binding(get: { errors.underDried }, set: { on in edit { $0.underDried = on } }))
                .accessibilityIdentifier("lab-bench-error-dry")
            HStack(alignment: .firstTextBaseline) {
                SourceBadge(source: .appDefault, needsConfirmation: false)
                Text("오차 크기는 근거 없는 연습값입니다. 세 원인의 크기는 측정값이 없습니다.").benchFont(11).foregroundStyle(BenchTone.muted)
            }
            if locked { Text("오차 설정을 수행했습니다. 절차를 다시 시작하면 바꿀 수 있습니다.").benchFont(11).foregroundStyle(BenchTone.muted) }
        }
        .toggleStyle(.switch)
        .benchFont(13, .semibold)
        .disabled(locked)
    }
}

/// 구형 칭량 단계의 몰질량 표시(문구·출처 그대로)와 순도.
struct LabBenchMolarMasses: View {
    var body: some View {
        let calcium = LabBenchDefinition.catalogReagent("calcium-chloride"), carbonate = LabBenchDefinition.catalogReagent("sodium-carbonate")
        let product = LabBenchDefinition.reagentCatalog?.products.first { $0.id == "calcium-carbonate" }
        VStack(alignment: .leading, spacing: 6) {
            if let value = calcium?.molarMass { line("CaCl₂", value) }
            if let value = carbonate?.molarMass { line("Na₂CO₃", value) }
            if let value = product?.molarMass { line("CaCO₃", value) }
            if let a = calcium?.purity?.value, let b = carbonate?.purity?.value {
                Text("순도 CaCl₂ \(simNumber(a, 1)) % 이상 · Na₂CO₃ \(simNumber(b, 1)) % 이상 (예시 조건, 계산에는 반영하지 않음)")
                    .benchFont(11).foregroundStyle(BenchTone.muted)
            }
        }
        .accessibilityIdentifier("lab-bench-molar-masses")
    }

    private func line(_ name: String, _ value: SourcedValue) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(name) 몰질량 \(simNumber(value.value ?? 0)) g/mol").benchFont(12, .semibold)
            LabBenchSourceNote(source: value)
        }
    }
}

/// 구형 오차 비교 Grid(오차 없음 | 오차 적용)와 100 % 초과 경고.
struct LabBenchPrecipitationCompare: View {
    let model: LabBenchModel

    var body: some View {
        if let ideal = StoichiometryBench.result(model.state, applied: false), let applied = StoichiometryBench.result(model.state, applied: true) {
            VStack(alignment: .leading, spacing: 6) {
                Text("오차 비교").benchFont(13, .semibold)
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                    GridRow { Text("항목"); Text("오차 없음"); Text("오차 적용") }.fontWeight(.semibold)
                    GridRow { Text("CaCl₂ 몰수"); Text("\(simNumber(ideal.calciumMoles, 4)) mol"); Text("\(simNumber(applied.calciumMoles, 4)) mol") }
                    GridRow { Text("Na₂CO₃ 몰수"); Text("\(simNumber(ideal.carbonateMoles, 4)) mol"); Text("\(simNumber(applied.carbonateMoles, 4)) mol") }
                    GridRow { Text("한계반응물"); Text(ideal.limiting.title); Text(applied.limiting.title) }
                    GridRow { Text("이론적 수득량"); Text("\(simNumber(ideal.theoreticalG)) g"); Text("\(simNumber(applied.theoreticalG)) g") }
                    GridRow { Text("실험적 수득량"); Text("\(simNumber(ideal.netG, 3)) g"); Text("\(simNumber(applied.netG, 3)) g") }
                    GridRow { Text("수득률"); Text("\(simNumber(ideal.yieldPercent, 1)) %"); Text("\(simNumber(applied.yieldPercent, 1)) %") }
                }
                .benchFont(12)
                .accessibilityIdentifier("lab-bench-precipitation-compare")
                Text("과잉반응물 잔량 \(simNumber(applied.excessMoles, 4)) mol · 수득률 \(simNumber(applied.yieldPercent - ideal.yieldPercent, 1)) %p 변화")
                    .benchFont(12)
                if StoichiometryBench.exceedsHundred(applied.yieldPercent) {
                    Text(StoichiometryBench.overHundred).benchFont(12, .semibold).foregroundStyle(BenchTone.warning)
                        .accessibilityIdentifier("lab-bench-over-hundred")
                }
            }
        }
    }
}

// MARK: - 6주차: 프리셋·색 대응표·적가로 돌아가기

/// 구형 1 : 1·4 : 1 프리셋. 아세트산·아세트산나트륨 비율 초안을 한 번에 정합니다.
struct LabBenchBufferPresets: View {
    let model: LabBenchModel

    var body: some View {
        let acid = model.draftQuantity["acid-parts"] ?? 1, base = model.draftQuantity["base-parts"] ?? 1
        let report = (acid, base) == (1, 1) || (acid, base) == (4, 1)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button("1 : 1") { set(1, 1) }.accessibilityIdentifier("lab-bench-preset-equal")
                Button("4 : 1") { set(4, 1) }.accessibilityIdentifier("lab-bench-preset-acidic")
            }
            .buttonStyle(BenchButton())
            .disabled(model.state.done.contains("acid-parts") || model.state.recorded)
            Text("아세트산 \(Int(acid))부 : 아세트산나트륨 \(Int(base))부").benchFont(12, .semibold)
            LabBenchSourceNote(source: report ? BufferSources.reportRatio : BufferSources.freeRatio)
        }
    }

    private func set(_ acid: Double, _ base: Double) {
        model.draftQuantity["acid-parts"] = acid
        model.draftQuantity["base-parts"] = base
    }
}

/// 구형 범용지시약 색 대응표(출처·확인 필요 표기 유지)와 안전 문구.
struct LabBenchBufferColors: View {
    @State private var expanded = true

    var body: some View {
        let indicator = LabBenchDefinition.catalogReagent("universal-indicator")?.indicator
        VStack(alignment: .leading, spacing: 4) {
            if let indicator {
                DisclosureGroup("색 대응표", isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(indicator.colorTable ?? [], id: \.pH) { step in
                            Text("pH \(step.pH) · \(step.color)").benchFont(12)
                        }
                        HStack(alignment: .firstTextBaseline) {
                            SourceBadge(source: indicator.colorSource, needsConfirmation: indicator.needsConfirmation)
                            Text("예시 색 — 제품에 따라 색조가 다릅니다. 구간 사이 색은 앱이 보간해 표시합니다.")
                                .benchFont(11).foregroundStyle(BenchTone.muted)
                        }
                    }
                    .padding(.top, 4)
                }
                .benchFont(13, .semibold)
                .accessibilityIdentifier("lab-bench-color-table")
            }
            Label(BufferSources.safety.sourceDetail, image: "shield-alert").benchFont(12)
                .accessibilityIdentifier("lab-bench-safety")
        }
    }
}

/// 구형 "적가로 돌아가기": 비교 단계에서 적가 단계로 되돌립니다(누적 적가는 그대로).
struct LabBenchBufferRewind: View {
    let model: LabBenchModel

    var body: some View {
        Button("적가로 돌아가기") { model.rewind(to: "dose-hcl") }
            .buttonStyle(BenchButton())
            .disabled(model.state.recorded || !model.state.done.contains("dose-hcl"))
            .accessibilityIdentifier("lab-bench-rewind")
    }
}


// MARK: - 9주차 초시계

/// 혼합 시작 → 경과 시간이 흐르며 용액이 탁해져 표시(×)를 가림 → 사용자가 표시가 사라진 순간 정지. 배속은 화면용 값이며 판독은 모의 시간입니다.
struct LabBenchStopwatchControls: View {
    let model: LabBenchModel
    let step: LabBenchStep
    let quantity: LabBenchStep.Quantity

    var body: some View {
        let stopwatch = quantity.stopwatch
        let mine = model.timer?.step.id == step.id
        let locked = model.state.done.contains(step.id) || model.state.recorded
        VStack(alignment: .leading, spacing: 8) {
            TimelineView(.animation(minimumInterval: 0.1, paused: !mine)) { timeline in
                let elapsed = mine ? model.simulatedElapsed(at: timeline.date) : nil
                let visible = (elapsed ?? 0) < (stopwatch?.hiddenAfter ?? 0)
                VStack(alignment: .leading, spacing: 3) {
                    Text("경과 \(simNumber(elapsed ?? 0, 1)) s (모의 시간)").benchFont(18, .bold).monospacedDigit()
                        .accessibilityIdentifier("lab-bench-stopwatch")
                    Text(mine ? (visible ? "표시(×)가 보입니다" : "표시(×)가 사라졌습니다 — 정지를 누르세요")
                         : "혼합을 시작하면 용액이 점점 탁해집니다").benchFont(12)
                    if mine, model.timer?.speed != 1 {
                        Text("화면 배속 ×\(Int(model.timer?.speed ?? 1)) — 실제 시간보다 빠르게 흐르며 판독은 모의 시간입니다")
                            .benchFont(11).foregroundStyle(BenchTone.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if !mine {
                Picker("화면 배속", selection: Bindable(model).timerSpeed) {
                    ForEach(stopwatch?.speeds ?? [1], id: \.self) { Text("×\(Int($0))").tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(locked)
                .accessibilityLabel("화면 배속")
                .accessibilityIdentifier("lab-bench-stopwatch-speed")
                Text("실제 시간으로 기다리기 길어 배속을 고를 수 있습니다 (화면용 값)").benchFont(11).foregroundStyle(BenchTone.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("혼합 시작") { model.startTimer(step) }
                .buttonStyle(BenchButton(kind: .primary))
                .disabled(locked || mine || !model.definition.blocks(step, in: model.state).isEmpty)
                .accessibilityIdentifier("lab-bench-stopwatch-start")
            Button("표시가 사라짐 · 정지") { model.stopTimer(step) }
                .buttonStyle(BenchButton(kind: .dark))
                .disabled(!mine)
                .accessibilityIdentifier("lab-bench-stopwatch-stop")
            if model.state.done.contains(step.id), let reading = model.state.inputs[quantity.key] {
                Text("내가 멈춘 판독 \(simNumber(reading, 1)) s (모의 시간)").benchFont(13, .semibold)
            }
        }
    }
}
