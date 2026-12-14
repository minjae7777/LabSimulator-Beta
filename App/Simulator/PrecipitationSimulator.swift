import ChemCore
import RealityKit
import SwiftData
import SwiftUI

// MARK: - 모델 (결정적, 난수 없음)

nonisolated struct PrecipitationConditions: Codable, Equatable, Sendable {
    var calciumMassG = 22.0
    var calciumPrepML = 200.0
    var carbonateMassG = 22.0
    var carbonatePrepML = 200.0
    var calciumUsedML = 20.0
    var carbonateUsedML = 40.0
    var dryHours = 21.0
    var filterPaperG = 0.900
}

/// 오차 원인. 퍼센트·물 질량·시정수는 근거가 없는 연습값(앱 기본값)이다.
nonisolated struct PrecipitationErrors: Codable, Equatable, Sendable {
    static let initialWaterG = 1.0
    static let dryingTimeConstantH = 2.0
    var transferLoss = false
    var transferLossPercent = 10.0
    var filtrateLoss = false
    var filtrateLossPercent = 20.0
    var underDried = false
}

nonisolated struct PrecipitationMolarMasses: Sendable {
    let calciumChloride: Double
    let sodiumCarbonate: Double
    let calciumCarbonate: Double
}

nonisolated enum PrecipitationLimiting: Int, Codable, Sendable {
    case equal, calciumChloride, sodiumCarbonate

    var title: String {
        switch self {
        case .equal: "동일 몰수"
        case .calciumChloride: "CaCl₂"
        case .sodiumCarbonate: "Na₂CO₃"
        }
    }
}

nonisolated struct PrecipitationResult: Sendable {
    let calciumMolarity: Double
    let carbonateMolarity: Double
    let calciumMoles: Double
    let carbonateMoles: Double
    let limiting: PrecipitationLimiting
    let limitingMoles: Double
    let excessMoles: Double
    let theoreticalG: Double
    let residualWaterG: Double
    let grossG: Double
    let netG: Double
    let yieldPercent: Double

    /// 몰수 → 한계반응물 → 이론 수득량. 반올림 없음.
    static func reaction(calciumMoles: Double, carbonateMoles: Double, productMolarMass: Double) throws
        -> (limiting: PrecipitationLimiting, moles: Double, theoreticalG: Double) {
        let code = try AnalysisFormula.limitingReactant.evaluate([calciumMoles, carbonateMoles])
        let moles = try AnalysisFormula.limitingMoles.evaluate([calciumMoles, carbonateMoles])
        let grams = try AnalysisFormula.theoreticalYield.evaluate([moles, productMolarMass])
        return (PrecipitationLimiting(rawValue: Int(code)) ?? .equal, moles, grams)
    }

    static func evaluate(_ c: PrecipitationConditions, _ e: PrecipitationErrors,
                         masses m: PrecipitationMolarMasses) throws -> PrecipitationResult {
        let caM = try AnalysisFormula.monoproticConcentration.evaluate([c.calciumMassG, m.calciumChloride, c.calciumPrepML])
        let coM = try AnalysisFormula.monoproticConcentration.evaluate([c.carbonateMassG, m.sodiumCarbonate, c.carbonatePrepML])
        let caN = try AnalysisFormula.volumeMoles.evaluate([caM, c.calciumUsedML])
        let coN = try AnalysisFormula.volumeMoles.evaluate([coM, c.carbonateUsedML])
        let r = try reaction(calciumMoles: caN, carbonateMoles: coN, productMolarMass: m.calciumCarbonate)
        let filtrate = e.filtrateLoss ? min(max(e.filtrateLossPercent, 0), 100) / 100 : 0
        let transfer = e.transferLoss ? min(max(e.transferLossPercent, 0), 100) / 100 : 0
        let water = e.underDried
            ? PrecipitationErrors.initialWaterG * exp(-max(c.dryHours, 0) / PrecipitationErrors.dryingTimeConstantH) : 0
        // 거름종이를 지난 침전은 잃고, 마른 가루를 옮기다 쏟은 만큼 잃고, 덜 마르면 물이 남는다.
        let measured = theoreticalLoss(r.theoreticalG, filtrate: filtrate, transfer: transfer) + water
        let gross = try AnalysisFormula.sum.evaluate([c.filterPaperG, measured])
        let net = try AnalysisFormula.difference.evaluate([gross, c.filterPaperG])
        return PrecipitationResult(
            calciumMolarity: caM, carbonateMolarity: coM, calciumMoles: caN, carbonateMoles: coN,
            limiting: r.limiting, limitingMoles: r.moles, excessMoles: abs(caN - coN), theoreticalG: r.theoreticalG,
            residualWaterG: water, grossG: gross, netG: net,
            yieldPercent: try AnalysisFormula.yieldPercent.evaluate([net, r.theoreticalG]))
    }

    private static func theoreticalLoss(_ grams: Double, filtrate: Double, transfer: Double) -> Double {
        grams * (1 - filtrate) * (1 - transfer)
    }
}

/// 혼합 후 탁도(0~1). 시정수 3 s는 앱 기본값.
nonisolated func precipitationTurbidity(elapsed: TimeInterval) -> Double {
    1 - exp(-max(elapsed, 0) / 3)
}

// MARK: - 3D 장면

struct PrecipitationBenchState: Equatable {
    var stage = 0
    var mixed = false
    var turbidity = 0.0
    var filtered = false
    var dried = false
    var cakeFraction = 0.0
}

/// 비커 2개 + 혼합 비커 + 깔때기·거름종이·침전. 노드 참조만 보관하고 값이 바뀔 때만 갱신한다.
@MainActor final class PrecipitationBenchScene {
    let root = Entity()
    private let mixLiquid = Entity()
    private let mixMesh: ModelEntity
    private let funnel = Entity()
    private let cake: ModelEntity
    private var lastState: PrecipitationBenchState?
    private var lastTurbidityStep = -1
    private var lastDried: Bool?

    private static let liquidHeight: Float = 0.1

    init(beakerModel: Entity?, flaskModel: Entity?, funnelModel: Entity?, stopperModel: Entity?) {
        let bench = ModelEntity(mesh: .generateBox(width: 1.1, height: 0.04, depth: 0.55),
                                materials: [Self.solid(0.8, roughness: 0.9)])
        bench.position = [0, -0.02, 0]
        root.addChild(bench)

        for x: Float in [-0.32, -0.16, 0.02] {
            let beaker: Entity
            if let beakerModel {
                beaker = beakerModel.clone(recursive: true)
                beaker.scale = [1.45, 1.32, 1.45]
                beaker.position = [x, 0, 0]
            } else {
                beaker = ModelEntity(mesh: .generateCylinder(height: 0.12, radius: 0.05), materials: [Self.glass()])
                beaker.position = [x, 0.06, 0]
            }
            root.addChild(beaker)
        }
        for x: Float in [-0.32, -0.16] {
            root.addChild(Self.liquid(at: x, level: 0.6, material: Self.liquidMaterial(BenchLook.colorless, opacity: BenchLook.colorless.opacity)))
        }
        let mixBody = ModelEntity(mesh: .generateCylinder(height: 1, radius: 0.046),
                                  materials: [Self.liquidMaterial(BenchLook.colorless, opacity: BenchLook.colorless.opacity)])
        mixBody.position.y = 0.5
        mixLiquid.addChild(mixBody)
        mixLiquid.position = [0.02, 0.003, 0]
        mixLiquid.scale.y = 0.6 * Self.liquidHeight
        root.addChild(mixLiquid)
        mixMesh = mixBody

        let foldedPaper: ModelEntity
        let cakeY: Float
        if let flaskModel, let funnelModel, let stopperModel {
            flaskModel.position = [0.32, 0, 0]
            funnelModel.position = [0.32, 0.098, 0]
            stopperModel.position = [0.32, 0.133, 0]
            foldedPaper = ModelEntity(mesh: .generateCone(height: 0.043, radius: 0.032),
                                      materials: [Self.solid(0.95, roughness: 1)])
            foldedPaper.position = [0.32, 0.194, 0]
            cakeY = 0.184
            for part in [flaskModel, funnelModel, stopperModel] { funnel.addChild(part) }
        } else {
            let flask = ModelEntity(mesh: .generateCylinder(height: 0.1, radius: 0.04), materials: [Self.glass()])
            flask.position = [0.32, 0.05, 0]
            let cone = ModelEntity(mesh: .generateCone(height: 0.08, radius: 0.06), materials: [Self.glass()])
            cone.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
            cone.position = [0.32, 0.14, 0]
            foldedPaper = ModelEntity(mesh: .generateCone(height: 0.076, radius: 0.057),
                                      materials: [Self.solid(0.95, roughness: 1)])
            foldedPaper.position = [0.32, 0.141, 0]
            cakeY = 0.116
            for part in [flask, cone] { funnel.addChild(part) }
        }
        foldedPaper.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
        cake = ModelEntity(mesh: .generateSphere(radius: 0.02), materials: [Self.solid(0.85, roughness: 1)])
        cake.position = [0.32, cakeY, 0]
        for part in [foldedPaper, cake] { funnel.addChild(part) }
        root.addChild(funnel)

        let light = Entity()
        light.components.set(DirectionalLightComponent(color: .white, intensity: 2500, isRealWorldProxy: false))
        light.components.set(DirectionalLightComponent.Shadow(shadowProjection: .automatic(maximumDistance: 12), depthBias: 1))
        light.look(at: .zero, from: [0.6, 1.2, 0.9], relativeTo: nil)
        root.addChild(light)
        for part in root.children where part !== light { part.components.set(GroundingShadowComponent(castsShadow: true)) }
        apply(PrecipitationBenchState())
    }

    func update(_ state: PrecipitationBenchState) {
        guard state != lastState else { return }
        apply(state)
    }

    private func apply(_ state: PrecipitationBenchState) {
        lastState = state
        mixLiquid.isEnabled = state.mixed && !state.filtered
        let step = Int((state.turbidity * 30).rounded())
        if step != lastTurbidityStep {
            lastTurbidityStep = step
            let color = step == 0 ? BenchLook.colorless : IndicatorColor(red: 0.96, green: 0.96, blue: 0.94)
            let opacity = step == 0 ? BenchLook.colorless.opacity : 0.12 + 0.8 * Double(step) / 30
            mixMesh.model?.materials = [Self.liquidMaterial(color, opacity: opacity)]
        }
        funnel.isEnabled = state.stage >= 2
        cake.isEnabled = state.filtered && state.cakeFraction > 0
        let size = Float(0.3 + 0.7 * min(max(state.cakeFraction, 0), 1.3).squareRoot())
        cake.scale = [size, size * 0.35, size]
        if state.dried != lastDried {
            lastDried = state.dried
            cake.model?.materials = [Self.solid(state.dried ? 0.98 : 0.72, roughness: 1)]
        }
    }

    // MARK: 재질과 도형 (3D 재질 전용 물리색이라 DesignTokens 대신 여기에 둔다)

    /// 바닥 피벗 액체. 피벗의 Y 스케일이 높이다.
    private static func liquid(at x: Float, level: Float, material: PhysicallyBasedMaterial) -> Entity {
        let pivot = Entity()
        let body = ModelEntity(mesh: .generateCylinder(height: 1, radius: 0.046), materials: [material])
        body.position.y = 0.5
        pivot.addChild(body)
        pivot.position = [x, 0.003, 0]
        pivot.scale.y = level * liquidHeight
        return pivot
    }

    private static func liquidMaterial(_ color: IndicatorColor, opacity: Double) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: color.red, green: color.green, blue: color.blue)))
        material.roughness = 0.1
        material.blending = .transparent(opacity: .init(floatLiteral: Float(opacity)))
        return material
    }

    private static func solid(_ gray: Double, roughness: Float) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: gray, green: gray, blue: gray)))
        material.metallic = .init(floatLiteral: 0)
        material.roughness = .init(floatLiteral: roughness)
        return material
    }

    private static func glass() -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: 0.55, green: 0.62, blue: 0.66)))
        material.roughness = 0.05
        material.clearcoat = .init(floatLiteral: 1)
        material.blending = .transparent(opacity: .init(floatLiteral: 0.12))
        // 반투명 유리가 깊이를 기록하면 안쪽 용액이 가려진다.
        material.writesDepth = false
        return material
    }
}

private struct PrecipitationBench3D: View {
    let state: PrecipitationBenchState
    // 기본 가상 카메라는 원점을 보므로 관심 중심(y≈0.07)을 원점에 두고 키운다.
    private static let sceneScale: Float = 4.0
    @State private var scene: PrecipitationBenchScene?

    var body: some View {
        RealityView { content in
            let beaker = await LabBenchScene.load("Beaker", needs: ["GlassBody"], glassParts: ["GlassBody"])
            let flask = await LabBenchScene.load("VacuumFlask", needs: ["HeavyWallGlass"], glassParts: ["HeavyWallGlass", "Sidearm"])
            let funnel = await LabBenchScene.load("Funnel", needs: ["FunnelGlass"], glassParts: ["FunnelGlass"])
            let stopper = await LabBenchScene.load("Stopper")
            let scene = PrecipitationBenchScene(beakerModel: beaker, flaskModel: flask, funnelModel: funnel, stopperModel: stopper)
            scene.root.scale = [Self.sceneScale, Self.sceneScale, Self.sceneScale]
            // 실험대를 옆에서 보지 않도록 약간 내려다보게 기울인다.
            scene.root.orientation = simd_quatf(angle: 0.3, axis: [1, 0, 0])
            scene.root.position = [0, -0.07 * Self.sceneScale, 0]
            content.add(scene.root)
            self.scene = scene
        } update: { _ in
            scene?.update(state)
        }
        .realityViewCameraControls(.orbit)
        .accessibilityHidden(true)
    }
}

// MARK: - 화면

struct PrecipitationSimulator: View {
    @Environment(\.modelContext) private var context
    @Environment(\.activeExperimentProject) private var project
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var conditions = PrecipitationConditions()
    @State private var errors = PrecipitationErrors()
    @State private var stage = 0
    @State private var done: Set<Int> = []
    @State private var mixedAt: Date?
    @State private var saved = false
    @State private var problem: String?
    @State private var errorsExpanded = false

    let catalog: ReagentCatalog

    init(catalog: ReagentCatalog) {
        self.catalog = catalog
    }

    private static let steps = [
        "CaCl₂·Na₂CO₃를 칭량해 각각 200 mL 수용액 만들기",
        "CaCl₂ 20 mL와 Na₂CO₃ 40 mL를 섞어 CaCO₃ 침전 만들기",
        "감압여과로 침전을 거르고 증류수로 씻기",
        "여과지와 함께 건조오븐에서 건조",
        "여과지 + 침전물 질량을 재고 수득률 계산",
    ]

    private var calcium: Reagent? { catalog.reagents.first { $0.id == "calcium-chloride" } }
    private var carbonate: Reagent? { catalog.reagents.first { $0.id == "sodium-carbonate" } }
    private var product: Product? { catalog.products.first { $0.id == "calcium-carbonate" } }
    private var masses: PrecipitationMolarMasses? {
        guard let a = calcium?.molarMass?.value, let b = carbonate?.molarMass?.value, let c = product?.molarMass.value else { return nil }
        return PrecipitationMolarMasses(calciumChloride: a, sodiumCarbonate: b, calciumCarbonate: c)
    }
    private var ideal: PrecipitationResult? { masses.flatMap { try? .evaluate(conditions, PrecipitationErrors(), masses: $0) } }
    private var applied: PrecipitationResult? { masses.flatMap { try? .evaluate(conditions, errors, masses: $0) } }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 3 * DS.Space.s4
            let wide = width >= DS.Layout.simTwoColumnWidth && !typeSize.isAccessibilitySize
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.s4))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s4))
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.s4) {
                    header
                    if let ideal, let applied {
                        layout {
                            bench(applied, ideal: ideal).frame(width: wide ? width * 0.55 : nil)
                            controls(ideal, applied).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ContentUnavailableView("시약 자료를 확인해 주세요", image: "test-tubes")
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
        .navigationTitle("침전 수득률 리허설")
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("확인", role: .cancel) {}
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack { title; Spacer(); resetButton }
            VStack(alignment: .leading) { title; resetButton }
        }
    }

    private var title: some View {
        Text("화학양론 — CaCl₂ + Na₂CO₃ → CaCO₃↓ + 2NaCl").dsFont(DS.TypeScale.h2)
            .accessibilityIdentifier("sim3-title")
    }

    private var resetButton: some View {
        Button("처음부터", image: .rotateCcw) {
            conditions = PrecipitationConditions()
            errors = PrecipitationErrors()
            stage = 0
            done = []
            mixedAt = nil
            saved = false
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("sim3-reset")
    }

    // MARK: 실험대

    private func bench(_ applied: PrecipitationResult, ideal: PrecipitationResult) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("실험대").dsFont(DS.TypeScale.h4)
            TimelineView(.periodic(from: .now, by: 0.1)) { timeline in
                let turbidity = mixedAt.map { precipitationTurbidity(elapsed: timeline.date.timeIntervalSince($0)) } ?? 0
                let state = PrecipitationBenchState(
                    stage: stage, mixed: mixedAt != nil, turbidity: (turbidity * 30).rounded() / 30,
                    filtered: done.contains(2), dried: done.contains(3),
                    cakeFraction: applied.netG / max(ideal.theoreticalG, .leastNormalMagnitude))
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    PrecipitationBench3D(state: state)
                        .frame(height: DS.Layout.simBenchHeight)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg))
                    if mixedAt != nil {
                        Text("탁도 \(simNumber(state.turbidity * 100, 0)) %")
                            .dsFont(DS.TypeScale.cardTitle)
                            .accessibilityIdentifier("sim3-turbidity")
                    }
                }
            }
            Text("드래그해 시점을 돌려 볼 수 있습니다.").font(.caption).foregroundStyle(DS.Palette.textLabel)
        }
    }

    // MARK: 조작

    private func controls(_ ideal: PrecipitationResult, _ applied: PrecipitationResult) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            stagePanel(applied)
            errorControls
            if done.contains(4) { resultPanel(ideal, applied) }
        }
    }

    @ViewBuilder private func stagePanel(_ applied: PrecipitationResult) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("조건").dsFont(DS.TypeScale.h4)
            switch stage {
            case 0: prepare(applied)
            case 1: mix
            case 2: filter
            case 3: dry(applied)
            default: weigh(applied)
            }
        }
        .padding(DS.Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    private func prepare(_ applied: PrecipitationResult) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("CaCl₂ \(simNumber(conditions.calciumMassG, 1)) g → \(simNumber(conditions.calciumPrepML, 0)) mL")
            sourceLine(Self.sourced(conditions.calciumMassG, "g", .reportStated, "예시 조건 — 전자저울 0.1 g 단위"))
            Text("Na₂CO₃ \(simNumber(conditions.carbonateMassG, 1)) g → \(simNumber(conditions.carbonatePrepML, 0)) mL")
            sourceLine(Self.sourced(conditions.carbonateMassG, "g", .reportStated, "예시 조건 — 전자저울 0.1 g 단위"))
            if let value = calcium?.molarMass { molarMassLine("CaCl₂", value) }
            if let value = carbonate?.molarMass { molarMassLine("Na₂CO₃", value) }
            if let value = product?.molarMass { molarMassLine("CaCO₃", value) }
            purityLine
            Button("녹여서 부피 맞추기", image: .flaskConical) { complete(0) }
                .buttonStyle(.borderedProminent)
                .disabled(done.contains(0))
                .accessibilityIdentifier("sim3-dissolve")
            if done.contains(0) {
                Text("CaCl₂ \(simNumber(applied.calciumMolarity, 3)) M · Na₂CO₃ \(simNumber(applied.carbonateMolarity, 3)) M")
                    .accessibilityIdentifier("sim3-molarity")
            }
        }
    }

    private var mix: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Stepper("CaCl₂ 수용액 \(simNumber(conditions.calciumUsedML, 0)) mL", value: $conditions.calciumUsedML, in: 10...30, step: 5)
                .disabled(done.contains(1))
                .accessibilityIdentifier("sim3-calcium-used")
            if conditions.calciumUsedML == 20 { sourceLine(Self.usedSource) }
            Stepper("Na₂CO₃ 수용액 \(simNumber(conditions.carbonateUsedML, 0)) mL", value: $conditions.carbonateUsedML, in: 10...60, step: 5)
                .disabled(done.contains(1))
                .accessibilityIdentifier("sim3-carbonate-used")
            if conditions.carbonateUsedML == 40 { sourceLine(Self.usedSource) }
            Button("피펫으로 옮겨 섞기", image: .droplets) {
                mixedAt = .now
                complete(1)
            }
            .buttonStyle(.borderedProminent)
            .disabled(done.contains(1))
            .accessibilityIdentifier("sim3-mix")
            Text("섞으면 흰 CaCO₃ 침전이 생기며 탁도가 올라갑니다. 탁도 시정수 3 s는 앱 기본값입니다.")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
        }
    }

    private var filter: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("거름종이 \(simNumber(conditions.filterPaperG, 3)) g")
            sourceLine(Self.sourced(conditions.filterPaperG, "g", .reportStated,
                                    "예시 기록값 — 같은 세트의 다른 여과지 1장을 정밀저울로 잰 값"))
            Button("감압여과·세척", image: .listFilter) { complete(2) }
                .buttonStyle(.borderedProminent)
                .disabled(done.contains(2))
                .accessibilityIdentifier("sim3-filter")
            if done.contains(2) {
                Text(errors.filtrateLoss ? "여과액이 약간 뿌옇게 흐립니다 — 미세 입자가 통과했습니다." : "여과액이 맑습니다.")
                    .font(.caption).accessibilityIdentifier("sim3-filtrate")
            }
        }
    }

    private func dry(_ applied: PrecipitationResult) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Stepper("건조 시간 \(simNumber(conditions.dryHours, 0)) h", value: $conditions.dryHours, in: 1...24, step: 1)
                .disabled(done.contains(3))
                .accessibilityIdentifier("sim3-dry-hours")
            if conditions.dryHours == 21 {
                sourceLine(Self.sourced(21, "h", .reportStated, "예시 조건 — 건조오븐 약 21시간"))
            }
            Button("건조오븐에 넣기", image: .thermometerSun) { complete(3) }
                .buttonStyle(.borderedProminent)
                .disabled(done.contains(3))
                .accessibilityIdentifier("sim3-dry")
            if done.contains(3), errors.underDried {
                Text("남은 수분 \(simNumber(applied.residualWaterG, 3)) g")
                    .font(.caption).accessibilityIdentifier("sim3-residual-water")
            }
            Text("건조 불충분을 켜면 남은 수분이 질량을 키웁니다. 초기 수분 1.0 g · 시정수 2 h는 앱 기본값입니다.")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
        }
    }

    private func weigh(_ applied: PrecipitationResult) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Button("저울에 올리기", image: .scale) { complete(4) }
                .buttonStyle(.borderedProminent)
                .disabled(done.contains(4))
                .accessibilityIdentifier("sim3-weigh")
            if done.contains(4) {
                Text("여과지 + 침전물 \(simNumber(applied.grossG, 3)) g − 여과지 \(simNumber(conditions.filterPaperG, 3)) g = \(simNumber(applied.netG, 3)) g")
                    .accessibilityIdentifier("sim3-net")
            }
        }
    }

    private var errorControls: some View {
        DisclosureGroup("오차 원인", isExpanded: $errorsExpanded) {
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Toggle("옮길 때 손실", isOn: $errors.transferLoss).accessibilityIdentifier("sim3-error-transfer")
                if errors.transferLoss {
                    Stepper("마른 침전 \(simNumber(errors.transferLossPercent, 0)) % 쏟음", value: $errors.transferLossPercent, in: 1...50, step: 1)
                }
                Toggle("거름종이 통과 손실", isOn: $errors.filtrateLoss).accessibilityIdentifier("sim3-error-filtrate")
                if errors.filtrateLoss {
                    Stepper("미세 입자 \(simNumber(errors.filtrateLossPercent, 0)) % 통과", value: $errors.filtrateLossPercent, in: 1...60, step: 1)
                }
                Toggle("건조 불충분", isOn: $errors.underDried).accessibilityIdentifier("sim3-error-dry")
                HStack(alignment: .firstTextBaseline) {
                    SourceBadge(source: .appDefault, needsConfirmation: false)
                    Text("오차 크기는 근거 없는 연습값입니다. 세 원인의 크기는 측정값이 없습니다.")
                        .font(.caption).foregroundStyle(DS.Palette.textLabel)
                }
            }
            .padding(.vertical, DS.Space.s1)
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    // MARK: 결과

    private func resultPanel(_ ideal: PrecipitationResult, _ applied: PrecipitationResult) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("오차 비교").dsFont(DS.TypeScale.h4)
            Grid(alignment: .leading, horizontalSpacing: DS.Space.s2, verticalSpacing: DS.Space.s1) {
                GridRow { Text("항목"); Text("오차 없음"); Text("오차 적용") }.font(.caption.bold())
                GridRow { Text("CaCl₂ 몰수"); Text("\(simNumber(ideal.calciumMoles, 4)) mol"); Text("\(simNumber(applied.calciumMoles, 4)) mol") }
                GridRow { Text("Na₂CO₃ 몰수"); Text("\(simNumber(ideal.carbonateMoles, 4)) mol"); Text("\(simNumber(applied.carbonateMoles, 4)) mol") }
                GridRow { Text("한계반응물"); Text(ideal.limiting.title); Text(applied.limiting.title) }
                GridRow { Text("이론적 수득량"); Text("\(simNumber(ideal.theoreticalG)) g"); Text("\(simNumber(applied.theoreticalG)) g") }
                GridRow { Text("실험적 수득량"); Text("\(simNumber(ideal.netG, 3)) g"); Text("\(simNumber(applied.netG, 3)) g") }
                GridRow { Text("수득률"); Text("\(simNumber(ideal.yieldPercent, 1)) %"); Text("\(simNumber(applied.yieldPercent, 1)) %") }
            }
            .font(.caption)
            .accessibilityIdentifier("sim3-error-result")
            Text("과잉반응물 잔량 \(simNumber(applied.excessMoles, 4)) mol · 수득률 \(simNumber(applied.yieldPercent - ideal.yieldPercent, 1)) %p 변화")
                .font(.caption)
            if applied.yieldPercent > 100 {
                Text("100 %를 넘으면 불완전 건조나 불순물 혼입을 의심합니다.")
                    .font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            if saved {
                Label("리허설 완료", image: "circle-check").accessibilityIdentifier("sim3-completed")
            } else {
                Button("리허설 기록 저장", image: .download) { save(applied) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("sim3-save")
            }
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    private func save(_ applied: PrecipitationResult) {
        guard !saved else { return }
        do {
            let encoder = JSONEncoder()
            try SimulationRun.record(week: 3, scenarioRaw: "caco3-precipitation",
                                     conditionsData: encoder.encode(conditions), errorsData: encoder.encode(errors),
                                     endpointML: applied.theoreticalG, userReadingML: applied.netG, projectID: project?.recordID, in: context)
            saved = true
        } catch { problem = "리허설 기록을 저장하지 못했습니다." }
    }

    // MARK: 출처 표시

    private static let usedSource = sourced(20, "mL", .reportStated, "예시 조건 — CaCl₂ 수용액 20 mL와 Na₂CO₃ 수용액 40 mL")

    private static func sourced(_ value: Double, _ unit: String, _ source: SourceKind, _ detail: String) -> SourcedValue {
        SourcedValue(value: value, upperValue: nil, qualifier: nil, unit: unit, source: source, sourceDetail: detail,
                     needsConfirmation: false, alternatives: [])
    }

    private func sourceLine(_ value: SourcedValue) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                SourceBadge(source: value.source, needsConfirmation: value.needsConfirmation)
                Text(value.sourceDetail).font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            VStack(alignment: .leading) {
                SourceBadge(source: value.source, needsConfirmation: value.needsConfirmation)
                Text(value.sourceDetail).font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
        }
    }

    private func molarMassLine(_ name: String, _ value: SourcedValue) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text("\(name) 몰질량 \(simNumber(value.value ?? 0)) g/mol")
            sourceLine(value)
        }
    }

    @ViewBuilder private var purityLine: some View {
        if let a = calcium?.purity?.value, let b = carbonate?.purity?.value {
            Text("순도 CaCl₂ \(simNumber(a, 1)) % 이상 · Na₂CO₃ \(simNumber(b, 1)) % 이상 (예시 조건, 계산에는 반영하지 않음)")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
        }
    }

    // MARK: 진행

    private func complete(_ index: Int) {
        done.insert(index)
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            ProgressView(value: Double(stage + 1), total: Double(Self.steps.count))
                .accessibilityLabel("실험 진행")
            Text("\(stage + 1) / \(Self.steps.count) · \(Self.steps[stage])")
                .dsFont(DS.TypeScale.cardTitle)
            HStack {
                SourceBadge(source: .reportStated, needsConfirmation: false)
                Text("일반적인 침전·여과·건조 절차").font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            if let safety = safety {
                Label(safety, image: "shield-alert").font(.caption)
            }
            if stage < Self.steps.count - 1 {
                Button("다음 단계", image: .arrowRight) { stage += 1 }
                    .buttonStyle(.borderedProminent)
                    .disabled(!done.contains(stage))
                    .accessibilityIdentifier("sim3-next")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var safety: String? {
        switch stage {
        case 2: "감압여과 시 유리 흡인병의 파손에 주의하세요."
        case 3: "건조오븐에서 꺼낼 때에는 내열장갑을 착용하세요."
        default: nil
        }
    }
}
