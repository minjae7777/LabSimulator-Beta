import ChemCore
import RealityKit
import SwiftData
import SwiftUI

// MARK: 모델 (순수 계산, 테스트 대상)

nonisolated enum VolumetricTool: String, Codable, CaseIterable, Identifiable, Sendable {
    case pipette, burette, flask

    var id: String { rawValue }
    var title: String {
        switch self {
        case .pipette: "부피피펫 10 mL"
        case .burette: "뷰렛 0~10 mL 구간"
        case .flask: "부피플라스크 50 mL"
        }
    }
    var nominalML: Double { self == .flask ? 50 : 10 }
    /// 예시 회차: 부피피펫·뷰렛 5회, 부피플라스크 3회.
    var trialCount: Int { self == .flask ? 3 : 5 }
    // ponytail: 아래 세 값은 앱 기본값(근거 자료 없음). 실측 보정 노브.
    /// 표선 부근 관 안지름(mm).
    var boreMM: Double { [.pipette: 4.0, .burette: 10.0, .flask: 12.0][self] ?? 10 }
    /// 기구 고유 편차(배출·잔류 등) 표준편차(mL).
    var instrumentSDML: Double { self == .flask ? 0.03 : 0.02 }
    /// 표선에서 액면이 1 mm 어긋날 때의 부피(mL).
    var mlPerMM: Double { Double.pi * boreMM * boreMM / 4 / 1000 }
    var salt: UInt64 { UInt64(Self.allCases.firstIndex(of: self) ?? 0) + 1 }
    /// 합성 질량 데이터와 밀도 0.99705 g/mL에서 계산한 예시 통계.
    var report: (mean: Double, sd: Double, rsd: Double) {
        switch self {
        case .pipette: (10.03, 0.16, 1.58)
        case .burette: (10.03, 0.10, 1.00)
        case .flask: (50.05, 0.20, 0.40)
        }
    }
}

nonisolated struct VolumetricTrial: Codable, Equatable, Sendable {
    /// 표선 기준 실제 액면(mm, +가 위).
    let levelMM: Double
    /// 시선 높이(−1 아래~+1 위).
    let eye: Double
    let trueVolumeML: Double
    /// 저울 표시값(0.1 g).
    let massG: Double
}

nonisolated enum VolumetricPhysics {
    /// 연습용 고정 시드(앱 기본값). 같은 시드 → 같은 난수.
    static let seed: UInt64 = 20_260_922
    /// 시선이 한 단위(위/아래 끝) 벗어날 때 액면이 표선에서 어긋나 보이는 크기(mm). 앱 기본값.
    static let eyeParallaxMM = 0.5
    /// 예시 조건: 질량은 0.1 g 단위까지 기록.
    static let resolutionG = 0.1
    static let temperatureC = 25.0
    static let containerG = 60.0
    static let levelRangeMM = -3.0...3.0
    static let startLevelMM = -2.0

    static func draw(_ tool: VolumetricTool, trial: Int) -> (eye: Double, noiseML: Double) {
        var rng = VolumetricRandom(state: seed &+ tool.salt &* 1_000_003 &+ UInt64(trial))
        let eye = 2 * rng.unit() - 1
        return (eye, rng.gaussian() * tool.instrumentSDML)
    }

    static func trueVolumeML(_ tool: VolumetricTool, trial: Int, levelMM: Double) -> Double {
        tool.nominalML + levelMM * tool.mlPerMM + draw(tool, trial: trial).noiseML
    }

    static func balanceReading(massG: Double) -> Double {
        Double(Int((massG / resolutionG).rounded())) * resolutionG
    }

    /// 시선 때문에 렌즈에 보이는 액면-표선 간격(mm).
    static func apparentGapMM(levelMM: Double, eye: Double) -> Double { levelMM + eye * eyeParallaxMM }
}

private nonisolated struct VolumetricRandom {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    /// Box–Muller.
    mutating func gaussian() -> Double {
        let u1 = 1 - unit()
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * unit())
    }
}

nonisolated struct VolumetricSummary: Equatable, Sendable {
    let volumesML: [Double]
    let meanML: Double
    let sdML: Double
    let rsdPercent: Double

    init(massesG: [Double], densityGramsPerML: Double) throws {
        volumesML = try massesG.map { try volumeML(massGrams: $0, densityGramsPerML: densityGramsPerML) }
        meanML = try arithmeticMean(volumesML)
        sdML = try sampleStandardDeviation(volumesML)
        rsdPercent = try relativeStandardDeviationPercent(volumesML)
    }
}

// MARK: 화면

struct VolumetricSimulator: View {
    @Environment(\.modelContext) private var context
    @Environment(\.activeExperimentProject) private var project
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var tool = VolumetricTool.pipette
    @State private var tared = false
    @State private var filled = false
    @State private var transferred = false
    @State private var level = VolumetricPhysics.startLevelMM
    @State private var eye: Double
    @State private var trials: [VolumetricTrial] = []
    @State private var saved = false
    @State private var problem: String?

    let catalog: ReagentCatalog

    init(catalog: ReagentCatalog) {
        self.catalog = catalog
        _eye = State(initialValue: VolumetricPhysics.draw(.pipette, trial: 0).eye)
    }

    private var density: SourcedValue? { catalog.reagents.first { $0.id == "water" }?.properties["density"] }
    private var trialIndex: Int { trials.count }
    private var complete: Bool { trials.count >= tool.trialCount }
    private var stage: Int { !tared ? 0 : !filled ? 1 : !transferred ? 2 : 3 }
    private var trueVolume: Double { VolumetricPhysics.trueVolumeML(tool, trial: trialIndex, levelMM: level) }
    private var reading: Double {
        VolumetricPhysics.balanceReading(massG: trueVolume * (density?.value ?? 1))
    }
    private var balanceDisplay: Double { transferred ? reading : tared ? 0 : VolumetricPhysics.containerG }
    private var apparentGap: Double { VolumetricPhysics.apparentGapMM(levelMM: level, eye: eye) }
    private var summary: VolumetricSummary? {
        guard complete, let rho = density?.value else { return nil }
        return try? VolumetricSummary(massesG: trials.map(\.massG), densityGramsPerML: rho)
    }
    private let steps = ["기구 선택 · 빈 비커 영점", "표선 근처까지 채우기", "액면을 표선에 맞추고 옮기기", "저울 읽기 · 회차 기록"]

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 3 * DS.Space.s4
            let wide = width >= DS.Layout.simTwoColumnWidth && !typeSize.isAccessibilitySize
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.s4))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s4))
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.s4) {
                    header
                    if density?.value != nil {
                        layout {
                            bench.frame(width: wide ? width * 0.55 : nil)
                            controls.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ContentUnavailableView("물의 밀도 자료를 찾지 못했습니다", image: "droplet")
                    }
                }
                .padding(DS.Space.s4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                progress.padding(.horizontal, DS.Space.s4).padding(.vertical, DS.Space.s2)
                    .background(DS.Palette.bg)
            }
        }
        .background(DS.Palette.bg)
        .navigationTitle("부피 측정 리허설")
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("확인", role: .cancel) {}
        }
    }

    // MARK: 헤더·실험대

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack { title; Spacer(); resetButton }
            VStack(alignment: .leading) { title; resetButton }
        }
    }

    private var title: some View {
        Text("부피 측정 기구의 정확도·정밀도").dsFont(DS.TypeScale.h2)
            .accessibilityIdentifier("sim2-title")
    }

    private var resetButton: some View {
        Button("처음부터", image: .rotateCcw) { reset(tool) }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("sim2-reset")
    }

    private var bench: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("실험대").dsFont(DS.TypeScale.h4)
            ZStack {
                VolumetricBench3D(state: sceneState)
                if filled && !transferred {
                    VolumetricLens(gapMM: apparentGap)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(DS.Space.s2)
                        .accessibilityElement()
                        .accessibilityLabel("확대 렌즈")
                        .accessibilityValue(gapDescription)
                        .accessibilityIdentifier("sim2-lens")
                }
                Text("\(simNumber(balanceDisplay, 1)) g")
                    .dsFont(DS.TypeScale.h3)
                    .monospacedDigit()
                    .padding(.horizontal, DS.Space.s2).padding(.vertical, DS.Space.s1)
                    .background(DS.Palette.bg, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(DS.Space.s2)
                    .accessibilityLabel("저울")
                    .accessibilityValue("\(simNumber(balanceDisplay, 1)) g")
                    .accessibilityIdentifier("sim2-balance")
            }
            .frame(height: DS.Layout.simBenchHeight)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg))
        }
    }

    private var sceneState: VolumetricSceneState {
        let column: Float? = filled && !transferred ? Float(level / 1000) : nil
        return VolumetricSceneState(tool: tool, columnOffsetM: column, transferredML: transferred ? trueVolume : 0)
    }

    private var gapDescription: String {
        if abs(apparentGap) < 0.05 { return "메니스커스 바닥이 표선과 일치합니다" }
        return "메니스커스 바닥이 표선보다 \(abs(apparentGap) < 0.5 ? "약간 " : "")\(apparentGap > 0 ? "위" : "아래")에 있습니다"
    }

    // MARK: 조작

    private var controls: some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            Text("조작").dsFont(DS.TypeScale.h4)
            Picker("기구", selection: Binding(get: { tool }, set: { reset($0) })) {
                ForEach(VolumetricTool.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("sim2-tool")
            if complete {
                result
            } else {
                stageControls
            }
            trialTable
            if !complete { conditionPanel }
        }
    }

    @ViewBuilder private var stageControls: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("\(trialIndex + 1)회차 / \(tool.trialCount)회").dsFont(DS.TypeScale.cardTitle)
            switch stage {
            case 0:
                Text("비커를 저울에 올리고 영점을 맞춥니다. 저울에는 빈 비커 질량이 표시됩니다.").font(.caption)
                Button("빈 비커 영점", image: .scale) { tared = true }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("sim2-tare")
            case 1:
                Text("증류수를 표선 바로 아래까지 채웁니다.").font(.caption)
                Button("표선 근처까지 채우기", image: .droplet) {
                    level = VolumetricPhysics.startLevelMM
                    filled = true
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("sim2-fill")
            case 2:
                fineControls
            default:
                Text("옮긴 증류수의 질량을 저울에서 읽어 기록합니다. 저울은 0.1 g 단위로만 표시합니다.").font(.caption)
                Button("\(simNumber(reading, 1)) g 기록", image: .check) { record() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("sim2-record")
            }
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    @ViewBuilder private var fineControls: some View {
        Text("확대 렌즈에서 메니스커스 바닥이 표선(가로선)에 닿도록 맞춘 뒤 옮깁니다. 눈높이가 수평이어야 시차가 없습니다.")
            .font(.caption)
        HStack {
            Button("0.05 mm 내리기", image: .minus) { nudge(-0.05) }
                .labelStyle(.iconOnly)
            Slider(value: $level, in: VolumetricPhysics.levelRangeMM, step: 0.01) { Text("액면 높이") }
                .accessibilityValue(gapDescription)
                .accessibilityIdentifier("sim2-level")
            Button("0.05 mm 올리기", image: .plus) { nudge(0.05) }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        Slider(value: $eye, in: -1...1) { Text("시선 높이") }
            .accessibilityValue(eye < -0.05 ? "아래에서 올려봄" : eye > 0.05 ? "위에서 내려봄" : "수평")
            .accessibilityIdentifier("sim2-eye")
        Text("시선: \(eye < -0.05 ? "아래에서 올려봄" : eye > 0.05 ? "위에서 내려봄" : "수평")")
            .font(.caption).foregroundStyle(DS.Palette.textLabel)
        Button("비커로 옮기기", image: .arrowRight) { transferred = true }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("sim2-transfer")
    }

    private func nudge(_ delta: Double) {
        level = min(max(level + delta, VolumetricPhysics.levelRangeMM.lowerBound), VolumetricPhysics.levelRangeMM.upperBound)
    }

    private func record() {
        trials.append(VolumetricTrial(levelMM: level, eye: eye, trueVolumeML: trueVolume, massG: reading))
        beginTrial()
    }

    private func beginTrial() {
        filled = false
        transferred = false
        level = VolumetricPhysics.startLevelMM
        eye = VolumetricPhysics.draw(tool, trial: trials.count).eye
    }

    private func reset(_ newTool: VolumetricTool) {
        tool = newTool
        trials = []
        tared = false
        saved = false
        beginTrial()
    }

    // MARK: 결과

    private var trialTable: some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text("기록").dsFont(DS.TypeScale.h5)
            if trials.isEmpty {
                Text("아직 기록한 회차가 없습니다.").font(.caption).foregroundStyle(DS.Palette.textLabel)
            } else {
                Grid(alignment: .leading, horizontalSpacing: DS.Space.s3, verticalSpacing: DS.Space.s1) {
                    GridRow { Text("회차"); Text("질량 (g)"); Text("부피 (mL)") }.font(.caption.bold())
                    ForEach(Array(trials.enumerated()), id: \.offset) { index, trial in
                        GridRow {
                            Text("\(index + 1)")
                            Text(simNumber(trial.massG, 1))
                            Text(simNumber(trial.massG / (density?.value ?? 1)))
                        }
                    }
                }
                .font(.caption)
                .accessibilityIdentifier("sim2-trials")
            }
        }
    }

    @ViewBuilder private var result: some View {
        if let summary {
            let reported = tool.report
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Label("\(tool.trialCount)회 측정을 마쳤습니다", image: "circle-check")
                    .accessibilityIdentifier("sim2-complete")
                Grid(alignment: .leading, horizontalSpacing: DS.Space.s3, verticalSpacing: DS.Space.s1) {
                    GridRow { Text("항목"); Text("내 결과"); Text("예시 기록") }.font(.caption.bold())
                    GridRow { Text("평균 부피 (mL)"); Text(simNumber(summary.meanML)); Text(simNumber(reported.mean)) }
                    GridRow { Text("SD (mL)"); Text(simNumber(summary.sdML)); Text(simNumber(reported.sd)) }
                    GridRow { Text("RSD (%)"); Text(simNumber(summary.rsdPercent)); Text(simNumber(reported.rsd)) }
                    GridRow { Text("오차 (mL)"); Text(simNumber(summary.meanML - tool.nominalML)); Text("—") }
                }
                .font(.caption)
                .accessibilityIdentifier("sim2-summary")
                HStack(alignment: .firstTextBaseline) {
                    SourceBadge(source: .reportStated, needsConfirmation: false)
                    Text("앱 예시 기록값 · 질량 0.1 g 단위 기록이 흩어짐의 한계")
                        .font(.caption).foregroundStyle(DS.Palette.textLabel)
                }
                if saved {
                    Label("리허설 완료", image: "badge-check").accessibilityIdentifier("sim2-completed")
                } else {
                    Button("리허설 기록 저장", image: .download) { save(summary) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("sim2-save")
                }
            }
            .padding(DS.Space.s2)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
        } else {
            Text("결과를 계산하지 못했습니다. 처음부터 다시 진행해 주세요.")
        }
    }

    private struct Record: Codable {
        let tool: VolumetricTool
        let temperatureC: Double
        let densityGramsPerML: Double
        let resolutionG: Double
        let seed: UInt64
        let eyeParallaxMM: Double
        let trials: [VolumetricTrial]
    }

    private func save(_ summary: VolumetricSummary) {
        guard !saved, let rho = density?.value else { return }
        let record = Record(tool: tool, temperatureC: VolumetricPhysics.temperatureC, densityGramsPerML: rho,
                            resolutionG: VolumetricPhysics.resolutionG, seed: VolumetricPhysics.seed,
                            eyeParallaxMM: VolumetricPhysics.eyeParallaxMM, trials: trials)
        do {
            try SimulationRun.record(week: 2, scenarioRaw: "volumetric-\(tool.rawValue)",
                                     conditionsData: JSONEncoder().encode(record),
                                     endpointML: tool.nominalML, userReadingML: summary.meanML, projectID: project?.recordID, in: context)
            saved = true
        } catch { problem = "리허설 기록을 저장하지 못했습니다." }
    }

    // MARK: 조건·출처

    private var conditionPanel: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("조건").dsFont(DS.TypeScale.h4)
            if let density {
                conditionRow("물의 밀도 \(simNumber(density.value ?? 0, 5)) g/cm³", density)
            }
            conditionRow("수온 \(simNumber(VolumetricPhysics.temperatureC, 1)) ℃",
                         Self.sourced(.reportStated, "예시 조건 — 수온 25.0℃"))
            conditionRow("저울 해상도 \(simNumber(VolumetricPhysics.resolutionG, 1)) g",
                         Self.sourced(.reportStated, "예시 조건 — 질량은 0.1 g 단위까지 기록"))
            conditionRow("관 안지름 \(simNumber(tool.boreMM, 0)) mm",
                         Self.sourced(.appDefault, "표선 부근 내경 가정. 액면 1 mm당 \(simNumber(tool.mlPerMM, 3)) mL"))
            conditionRow("기구 고유 편차 SD \(simNumber(tool.instrumentSDML)) mL",
                         Self.sourced(.appDefault, "시드 고정 난수(시드 \(VolumetricPhysics.seed)). 회차마다 같은 값"))
            conditionRow("시선 시차 ±\(simNumber(VolumetricPhysics.eyeParallaxMM, 1)) mm",
                         Self.sourced(.appDefault, "시선이 수평에서 가장 벗어날 때 액면이 어긋나 보이는 크기"))
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    private func conditionRow(_ text: String, _ value: SourcedValue) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(text)
                SourceBadge(source: value.source, needsConfirmation: value.needsConfirmation)
                Text(value.sourceDetail).font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            VStack(alignment: .leading) {
                Text(text)
                SourceBadge(source: value.source, needsConfirmation: value.needsConfirmation)
                Text(value.sourceDetail).font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
        }
    }

    private static func sourced(_ source: SourceKind, _ detail: String) -> SourcedValue {
        SourcedValue(value: nil, upperValue: nil, qualifier: nil, unit: "", source: source, sourceDetail: detail,
                     needsConfirmation: false, alternatives: [])
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            ProgressView(value: Double(complete ? steps.count : stage + 1), total: Double(steps.count))
                .accessibilityLabel("실험 진행")
            Text(complete ? "측정 완료 · 결과를 예시 기록값과 비교하세요" : "\(stage + 1) / \(steps.count) · \(steps[stage])")
                .dsFont(DS.TypeScale.cardTitle)
            HStack {
                SourceBadge(source: .reportStated, needsConfirmation: false)
                Text("일반적인 부피측정 검정 절차").font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: 확대 렌즈

struct VolumetricLens: View {
    /// 렌즈에 보이는 액면-표선 간격(mm, +가 위).
    let gapMM: Double

    var body: some View {
        Canvas { context, size in
            let frame = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: DS.Radius.lg)
            context.fill(frame, with: .color(DS.Palette.bg))
            context.stroke(frame, with: .color(DS.Palette.divider))
            var clip = context
            clip.clip(to: frame)
            let center = size.height / 2
            let left = size.width * 0.25, right = size.width * 0.75
            let y = center - gapMM * 30
            let liquid = Path { path in
                path.move(to: .init(x: left, y: y - 10))
                path.addQuadCurve(to: .init(x: right, y: y - 10), control: .init(x: size.width / 2, y: y + 10))
                path.addLine(to: .init(x: right, y: size.height))
                path.addLine(to: .init(x: left, y: size.height))
                path.closeSubpath()
            }
            clip.fill(liquid, with: .color(DS.Palette.accentTint))
            clip.stroke(liquid, with: .color(DS.Palette.accent700), lineWidth: 1)
            let mark = Path { path in
                path.move(to: .init(x: left - 16, y: center))
                path.addLine(to: .init(x: right + 16, y: center))
            }
            clip.stroke(mark, with: .color(DS.Palette.text), lineWidth: 1.5)
            clip.draw(Text("표선").font(.system(size: 10)), at: .init(x: 4, y: center - 8), anchor: .leading)
        }
        .frame(width: 150, height: 190)
    }
}

// MARK: 3D 장면

struct VolumetricSceneState: Equatable {
    var tool: VolumetricTool
    /// 기구 안 액면의 표선 기준 높이(m). nil이면 비어 있음.
    var columnOffsetM: Float?
    var transferredML: Double
}

/// 노드 참조만 보관하고, 갱신 때는 위치·스케일·활성 여부만 바꾼다(재질·메시는 한 번만 만든다).
@MainActor private final class VolumetricScene {
    private struct Parts {
        let root: Entity
        let liquids: [ModelEntity]
        let bottoms: [Float]
        let heights: [Float]
        let markY: Float
    }

    let root = Entity()
    private var parts: [VolumetricTool: Parts] = [:]
    private let beakerLiquid: ModelEntity
    private let beakerBottom: Float
    private static let beakerRadius: Float = 0.031

    init(balanceModel: Entity?, beakerModel: Entity?, toolModels: [VolumetricTool: Entity]) {
        let bench = ModelEntity(mesh: .generateBox(width: 0.9, height: 0.03, depth: 0.5),
                                materials: [Self.solid(0.78, metallic: 0, roughness: 0.95)])
        bench.position = [0, -0.015, 0]
        let balance: Entity
        if let balanceModel, let pan = balanceModel.findEntity(named: "LoadPoint") {
            balance = balanceModel
            balance.position = [0.17, 0.005, -pan.position(relativeTo: balance).z]
            balance.findEntity(named: "Readout")?.isEnabled = false
            beakerBottom = balance.position.y + pan.position(relativeTo: balance).y
        } else {
            balance = Entity()
            balance.position.x = 0.17
            let body = ModelEntity(mesh: .generateBox(width: 0.2, height: 0.04, depth: 0.26),
                                   materials: [Self.solid(0.86, metallic: 0.2, roughness: 0.5)])
            body.position.y = 0.02
            let platter = ModelEntity(mesh: .generateCylinder(height: 0.006, radius: 0.07),
                                      materials: [Self.solid(0.6, metallic: 1, roughness: 0.35)])
            platter.position.y = 0.043
            balance.addChild(body)
            balance.addChild(platter)
            beakerBottom = 0.046
        }
        let beaker: Entity
        if let beakerModel {
            beaker = beakerModel
            beaker.position = [0.17, beakerBottom, 0]
        } else {
            beaker = ModelEntity(mesh: .generateCylinder(height: 0.08, radius: 0.032), materials: [Self.glass()])
            beaker.position = [0.17, beakerBottom + 0.04, 0]
        }
        beakerLiquid = ModelEntity(mesh: .generateCylinder(height: 1, radius: Self.beakerRadius),
                                   materials: [Self.water()])
        beakerLiquid.position = [0.17, beakerBottom, 0]
        beakerLiquid.isEnabled = false
        for part in [bench, balance, beaker, beakerLiquid] as [Entity] {
            part.components.set(GroundingShadowComponent(castsShadow: true))
            root.addChild(part)
        }
        for tool in VolumetricTool.allCases {
            let built = toolModels[tool].flatMap { Self.buildAuthored(tool, model: $0) } ?? Self.build(tool)
            built.root.isEnabled = false
            root.addChild(built.root)
            parts[tool] = built
        }
        let light = Entity()
        light.components.set(DirectionalLightComponent(color: .white, intensity: 2500, isRealWorldProxy: false))
        light.components.set(DirectionalLightComponent.Shadow(shadowProjection: .automatic(maximumDistance: 12), depthBias: 1))
        light.look(at: .zero, from: [0.6, 1.2, 0.9], relativeTo: nil)
        root.addChild(light)
    }

    func apply(_ state: VolumetricSceneState) {
        for (tool, part) in parts { part.root.isEnabled = tool == state.tool }
        if let part = parts[state.tool] {
            let top = part.markY + (state.columnOffsetM ?? -part.markY)
            for (index, liquid) in part.liquids.enumerated() {
                let bottom = part.bottoms[index]
                let height = state.columnOffsetM == nil ? 0 : min(max(top - bottom, 0), part.heights[index])
                liquid.isEnabled = height > 0.0001
                liquid.scale.y = max(height, 0.0001)
                liquid.position.y = bottom + height / 2
            }
        }
        let height = Float(state.transferredML * 1e-6 / (Double.pi * Double(Self.beakerRadius * Self.beakerRadius)))
        beakerLiquid.isEnabled = height > 0.0001
        beakerLiquid.scale.y = max(height, 0.0001)
        beakerLiquid.position.y = beakerBottom + height / 2
    }

    private static func spec(_ tool: VolumetricTool) -> (segments: [(radius: Float, height: Float)], markY: Float) {
        // 모양만 흉내 낸 단순 형상(m). 부피와 비례하지 않는다.
        switch tool {
        case .pipette: ([(0.0025, 0.05), (0.004, 0.10), (0.016, 0.10), (0.004, 0.13)], 0.32)
        case .burette: ([(0.003, 0.04), (0.010, 0.36)], 0.28)
        case .flask: ([(0.050, 0.08), (0.009, 0.12)], 0.15)
        }
    }

    private static func build(_ tool: VolumetricTool) -> Parts {
        let spec = spec(tool)
        let toolRoot = Entity()
        toolRoot.position = [-0.12, 0, 0]
        var liquids = [ModelEntity](), bottoms = [Float](), heights = [Float]()
        var y: Float = 0
        var markRadius = spec.segments[0].radius
        for (radius, height) in spec.segments {
            let glass = ModelEntity(mesh: .generateCylinder(height: height, radius: radius), materials: [glass()])
            glass.position = [0, y + height / 2, 0]
            let liquid = ModelEntity(mesh: .generateCylinder(height: 1, radius: radius * 0.85), materials: [water()])
            liquid.isEnabled = false
            if y <= spec.markY { markRadius = radius }
            for part in [glass, liquid] { toolRoot.addChild(part) }
            glass.components.set(GroundingShadowComponent(castsShadow: true))
            liquids.append(liquid)
            bottoms.append(y)
            heights.append(height)
            y += height
        }
        let ring = ModelEntity(mesh: .generateCylinder(height: 0.0008, radius: markRadius + 0.0006),
                               materials: [solid(0.15, metallic: 0, roughness: 0.8)])
        ring.position = [0, spec.markY, 0]
        toolRoot.addChild(ring)
        return Parts(root: toolRoot, liquids: liquids, bottoms: bottoms, heights: heights, markY: spec.markY)
    }

    private static func buildAuthored(_ tool: VolumetricTool, model: Entity) -> Parts? {
        let toolRoot = Entity()
        toolRoot.addChild(model)
        let markY: Float
        // shortcut: stepped inner profiles keep the liquid inside the glass until measured profiles are available.
        let segments: [(radius: Float, bottom: Float, top: Float)]
        switch tool {
        case .pipette:
            guard let mark = model.findEntity(named: "FillLine") else { return nil }
            markY = mark.position(relativeTo: toolRoot).y
            segments = [(0.0011, 0.022, 0.123), (0.0019, 0.123, 0.137), (0.0056, 0.137, 0.197),
                        (0.0020, 0.197, 0.220), (0.00195, 0.220, 0.423)]
        case .burette:
            guard let zero = model.findEntity(named: "Mark0"), let full = model.findEntity(named: "MarkFull"),
                  let tip = model.findEntity(named: "NozzleTip"), let edge = model.findEntity(named: "LiquidEdge")
            else { return nil }
            model.position.y -= tip.position(relativeTo: toolRoot).y
            let zeroY = zero.position(relativeTo: toolRoot).y
            markY = zeroY + (full.position(relativeTo: toolRoot).y - zeroY) * 0.4
            let inside = edge.position(relativeTo: toolRoot)
            segments = [(abs(inside.x) * 0.97, inside.y, zeroY + 0.02)]
        case .flask:
            guard let mark = model.findEntity(named: "FillLine") else { return nil }
            model.findEntity(named: "Stopper")?.isEnabled = false
            markY = mark.position(relativeTo: toolRoot).y
            segments = [(0.0157, 0.002, 0.004), (0.019, 0.004, 0.021),
                        (0.015, 0.021, 0.028), (0.007, 0.028, 0.0356), (0.0045, 0.0356, 0.144)]
        }
        let liquids = segments.map { segment in
            let liquid = ModelEntity(mesh: .generateCylinder(height: 1, radius: segment.radius), materials: [water()])
            toolRoot.addChild(liquid)
            return liquid
        }
        toolRoot.position.x = -0.12
        return Parts(root: toolRoot, liquids: liquids, bottoms: segments.map(\.bottom),
                     heights: segments.map { $0.top - $0.bottom }, markY: markY)
    }

    // 유리·물·실험대 색은 3D 재질 전용 물리색이라 DesignTokens 대신 여기에 둔다.
    private static func solid(_ gray: Double, metallic: Float, roughness: Float) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: gray, green: gray, blue: gray)))
        material.metallic = .init(floatLiteral: metallic)
        material.roughness = .init(floatLiteral: roughness)
        return material
    }

    private static func glass() -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: 0.85, green: 0.95, blue: 1)))
        material.roughness = 0.05
        material.clearcoat = .init(floatLiteral: 1)
        material.blending = .transparent(opacity: .init(floatLiteral: 0.25))
        // 반투명 유리가 깊이를 기록하면 안쪽 용액이 가려진다.
        material.writesDepth = false
        return material
    }

    private static func water() -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: 0.55, green: 0.8, blue: 0.95)))
        material.roughness = 0.1
        material.blending = .transparent(opacity: .init(floatLiteral: 0.55))
        return material
    }
}

private struct VolumetricBench3D: View {
    let state: VolumetricSceneState
    // 기본 가상 카메라는 원점을 보므로 관심 중심(x≈0.035, y≈0.2)을 원점에 두고 키운다.
    private static let sceneScale: Float = 3.6
    @State private var scene: VolumetricScene?

    var body: some View {
        RealityView { content in
            let balance = await LabBenchScene.load("ElectronicBalance", needs: ["LoadPoint"])
            let beaker = await LabBenchScene.load("Beaker", needs: ["GlassBody"], glassParts: ["GlassBody"])
            let toolModels: [VolumetricTool: Entity] = await [
                .pipette: LabBenchScene.load("VolumetricPipette10mL", glassParts: ["GlassBody"]),
                .burette: LabBenchScene.load("Burette", glassParts: ["GlassTube", "ValveHousing", "Nozzle"]),
                .flask: LabBenchScene.load("VolumetricFlask50mL", glassParts: ["GlassBody"])
            ].compactMapValues { $0 }
            let scene = VolumetricScene(balanceModel: balance, beakerModel: beaker, toolModels: toolModels)
            scene.root.scale = [Self.sceneScale, Self.sceneScale, Self.sceneScale]
            scene.root.position = [-0.035 * Self.sceneScale, -0.2 * Self.sceneScale, 0]
            scene.apply(state)
            content.add(scene.root)
            self.scene = scene
        } update: { _ in
            scene?.apply(state)
        }
        .realityViewCameraControls(.orbit)
        .accessibilityHidden(true)
    }
}
