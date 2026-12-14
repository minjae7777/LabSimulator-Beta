import ChemCore
import Foundation
import RealityKit
import SwiftData
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - 계산 (화면과 분리한 순수 모델)

nonisolated enum BufferSample: Sendable { case buffer, water }

/// 10 mL 시료에 HCl·NaOH를 방울 단위로 넣었을 때의 조성. 모든 pH는 ChemCore 전하균형 solver로 구한다.
nonisolated struct BufferConditions: Codable, Equatable, Sendable {
    var acidParts = 1
    var baseParts = 1
    var hclDrops = 0
    var naohDrops = 0
    var titrantMolarity = 0.1
    var sampleML = 10.0
    var dropML = 0.05
    var acidStockM = 0.5
    var baseStockM = 0.5

    /// 단위는 mol, 부피는 L. 부피는 가산된다고 가정.
    private var amounts: (acid: Double, base: Double, hcl: Double, naoh: Double, liters: Double) {
        let total = Double(acidParts + baseParts)
        let titrant = dropML / 1000 * titrantMolarity
        return (acidStockM * sampleML / 1000 * Double(acidParts) / total,
                baseStockM * sampleML / 1000 * Double(baseParts) / total,
                Double(hclDrops) * titrant, Double(naohDrops) * titrant,
                (sampleML + Double(hclDrops + naohDrops) * dropML) / 1000)
    }

    /// 시료가 중화할 수 있는 산(n(A⁻))·염기(n(HA))의 처음 양, mmol. 증류수는 0.
    func capacityMmol(_ sample: BufferSample) -> (acid: Double, base: Double) {
        guard sample == .buffer else { return (0, 0) }
        let a = amounts
        return (a.base * 1000, a.acid * 1000)
    }

    func addedMmol() -> (hcl: Double, naoh: Double) { (amounts.hcl * 1000, amounts.naoh * 1000) }

    /// 전하 균형: Na⁺(아세트산나트륨 + NaOH) − Cl⁻(HCl)을 순 강전해질로 둔다.
    func pH(_ sample: BufferSample, pKa: Double) throws -> Double {
        let a = amounts
        let weak = sample == .buffer ? (a.acid + a.base) / a.liters : 0
        let sodium = (sample == .buffer ? a.base : 0) + a.naoh
        return try solvePH(totalWeakAcid: weak, pKa: pKa, netStrongCation: (sodium - a.hcl) / a.liters)
    }

    /// 비교 표시 전용. 반응 ②·③이 완결된다고 보고 남은 HA·A⁻ 몰수로 구하며, 어느 한쪽이 소진되면 nil.
    func hendersonPH(_ sample: BufferSample, pKa: Double) -> Double? {
        guard sample == .buffer else { return nil }
        let a = amounts
        return try? hendersonHasselbalchPH(pKa: pKa, acid: a.acid + a.hcl - a.naoh, base: a.base - a.hcl + a.naoh)
    }

    var totalDrops: Int { hclDrops + naohDrops }
}

/// 범용지시약 색-pH 대응(예시 문헌값, 확인 필요)의 앵커 색. 구간 사이는 보간한 표시용 근사다.
nonisolated enum UniversalIndicatorColor {
    private static let stops: [(pH: Double, color: IndicatorColor)] = [
        (3, .init(red: 0.86, green: 0.16, blue: 0.22)),
        (4.5, .init(red: 0.96, green: 0.55, blue: 0.14)),
        (6, .init(red: 0.98, green: 0.84, blue: 0.16)),
        (7, .init(red: 0.30, green: 0.70, blue: 0.32)),
        (8, .init(red: 0.16, green: 0.52, blue: 0.86)),
        (10.5, .init(red: 0.16, green: 0.40, blue: 0.82)),
        (11.5, .init(red: 0.42, green: 0.24, blue: 0.72))
    ]

    static func color(at pH: Double) -> IndicatorColor {
        for (low, high) in zip(stops, stops.dropFirst()) where pH <= high.pH {
            return .transition(pH: pH, range: low.pH...high.pH, from: low.color, to: high.color)
        }
        return stops[stops.count - 1].color
    }

    static func name(at pH: Double) -> String {
        switch pH {
        case ..<3: "빨강(분홍)"
        case ..<6: "주황 → 노랑"
        case ..<7: "노랑 → 초록"
        case ..<8: "초록 → 파랑"
        case ..<11: "파랑"
        default: "보라(남색)"
        }
    }
}

private nonisolated struct BufferRecord: Codable {
    let conditions: BufferConditions
    let pKa: Double
    let bufferPH: Double
    let bufferHendersonPH: Double?
    let waterPH: Double
}

enum BufferSources {
    static func make(_ value: Double, _ unit: String, _ source: SourceKind, _ detail: String,
                     confirm: Bool = false) -> SourcedValue {
        SourcedValue(value: value, unit: unit, source: source, sourceDetail: detail,
                     needsConfirmation: confirm, alternatives: [])
    }

    static let sample = make(10, "mL", .reportStated, "예시 조건 — 완충용량을 시료 10 mL 기준으로 계산")
    static let stock = make(0.5, "M", .reportStated, "예시 조건 — 아세트산·아세트산나트륨 각 0.5 M")
    static let drop = make(0.05, "mL", .reportStated, "예시 조건 — 한 방울 약 0.05 mL 기준")
    static let reportRatio = make(0, "", .reportStated, "예시 조건 — 1 : 1, 4 : 1 두 완충용액을 제조")
    static let freeRatio = make(0, "", .appDefault, "예시 절차에 없는 연습용 비율")
    static let diluteTitrant = make(0.1, "M", .reportStated, "예시 조건 — 0.1 M 정도의 묽은 HCl·NaOH를 한 방울씩 적가")
    static let reportHCl = make(6, "M", .assumption,
                                "예시 조건 — 시판 염산(약 12 M 가정)을 1 : 1 희석한 약 6 M, 원액 농도 미확인. NaOH도 같은 농도로 연습",
                                confirm: true)
    static let indicatorDrops = make(3, "방울", .reportStated, "예시 조건 — 시험관마다 범용지시약 3방울")
    static let water = make(6.5, "", .assumption, "예시 조건 — 공기 중 CO₂를 고려한 추정값. 이 화면의 전하균형 계산은 CO₂를 무시해 7.00에서 시작")
    static let safety = make(0, "", .appDefault, "강산·강염기를 다루므로 보안경과 장갑을 착용하세요(일반 실험실 수칙).")
}

// MARK: - 3D 장면

/// 비커 2개와 실험대. 노드 참조만 보관하고 update에서는 수위·색(바뀔 때만 재질)만 바꾼다.
@MainActor private final class BufferScene {
    let root = Entity()
    private var liquids: [ModelEntity] = []
    private var lastColors: [IndicatorColor?] = [nil, nil]
    private static let liquidMax: Float = 0.13

    init(beakerModel: Entity?) {
        let stage = Entity()
        stage.position.y = -0.08
        root.addChild(stage)

        let bench = ModelEntity(mesh: .generateBox(width: 0.7, height: 0.04, depth: 0.4, cornerRadius: 0.004),
                                materials: [Self.matte()])
        bench.position.y = -0.02
        bench.components.set(GroundingShadowComponent(castsShadow: true))
        stage.addChild(bench)

        for x: Float in [-0.14, 0.14] {
            let beaker: Entity
            if let beakerModel {
                beaker = beakerModel.clone(recursive: true)
                beaker.scale = [1.9, 1.75, 1.9]
                beaker.position = [x, 0, 0]
            } else {
                beaker = ModelEntity(mesh: .generateCylinder(height: 0.16, radius: 0.065), materials: [Self.glass()])
                beaker.position = [x, 0.08, 0]
            }
            beaker.components.set(GroundingShadowComponent(castsShadow: true))
            stage.addChild(beaker)
            let liquid = ModelEntity(mesh: .generateCylinder(height: 1, radius: 0.06),
                                     materials: [Self.liquid(BenchLook.colorless)])
            liquid.position = [x, 0.005, 0]
            liquid.scale = [1, 0.001, 1]
            stage.addChild(liquid)
            liquids.append(liquid)
        }

        let light = Entity()
        light.components.set(DirectionalLightComponent(color: .white, intensity: 2500, isRealWorldProxy: false))
        light.components.set(DirectionalLightComponent.Shadow(shadowProjection: .automatic(maximumDistance: 12), depthBias: 1))
        light.look(at: .zero, from: [0.5, 1.2, 0.9], relativeTo: nil)
        root.addChild(light)
    }

    func update(colors: [IndicatorColor], fractions: [Float]) {
        for index in liquids.indices where index < colors.count && index < fractions.count {
            let height = max(fractions[index], 0.01) * Self.liquidMax
            liquids[index].scale.y = height
            liquids[index].position.y = 0.005 + height / 2
            if colors[index] != lastColors[index] {
                lastColors[index] = colors[index]
                liquids[index].model?.materials = [Self.liquid(colors[index])]
            }
        }
    }

    private static func liquid(_ color: IndicatorColor) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: color.red, green: color.green, blue: color.blue)))
        material.roughness = 0.1
        material.blending = .transparent(opacity: .init(floatLiteral: Float(color.opacity)))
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

    private static func matte() -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: 0.78, green: 0.78, blue: 0.76)))
        material.metallic = .init(floatLiteral: 0)
        material.roughness = .init(floatLiteral: 0.95)
        return material
    }
}

private struct BufferBench3D: View {
    let colors: [IndicatorColor]
    let fractions: [Float]

    // 기본 카메라는 원점을 보므로 장면 중심을 원점에 두고 키운다. 약간 위에서 내려다보도록 기울인다.
    private static let sceneScale: Float = 4.2
    @State private var scene: BufferScene?

    var body: some View {
        RealityView { content in
            let beaker = await LabBenchScene.load("Beaker", needs: ["GlassBody"], glassParts: ["GlassBody"])
            let scene = BufferScene(beakerModel: beaker)
            scene.root.scale = [Self.sceneScale, Self.sceneScale, Self.sceneScale]
            scene.root.orientation = simd_quatf(angle: 0.35, axis: [1, 0, 0])
            content.add(scene.root)
            scene.update(colors: colors, fractions: fractions)
            self.scene = scene
        } update: { _ in
            scene?.update(colors: colors, fractions: fractions)
        }
        .realityViewCameraControls(.orbit)
        .accessibilityHidden(true)
    }
}

// MARK: - 화면

struct BufferSimulator: View {
    @Environment(\.modelContext) private var context
    @Environment(\.activeExperimentProject) private var project
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var conditions = BufferConditions()
    @State private var stage = 0
    @State private var indicatorAdded = false
    @State private var completed = false
    @State private var problem: String?

    let catalog: ReagentCatalog

    init(catalog: ReagentCatalog) { self.catalog = catalog }

    private let steps = ["아세트산·아세트산나트륨 비율 정하기", "범용지시약 3방울 넣고 색 확인", "HCl·NaOH를 같은 방울 수로 적가",
                         "결과 비교하고 리허설 완료"]
    private let lastStage = 3
    private static let titrantChoices = [0.1, 6.0]

    private var pKaSource: SourcedValue? { catalog.reagents.first { $0.id == "acetic-acid" }?.pKa }
    private var pKa: Double? { pKaSource?.value }
    private var indicator: Indicator? { catalog.reagents.first { $0.id == "universal-indicator" }?.indicator }

    private func pH(_ sample: BufferSample, _ state: BufferConditions? = nil) -> Double? {
        guard let pKa else { return nil }
        return try? (state ?? conditions).pH(sample, pKa: pKa)
    }

    private func fresh(_ sample: BufferSample) -> BufferConditions {
        var start = conditions
        start.hclDrops = 0
        start.naohDrops = 0
        return start
    }

    private func color(_ sample: BufferSample) -> IndicatorColor {
        guard indicatorAdded, let value = pH(sample) else { return BenchLook.colorless }
        let color = UniversalIndicatorColor.color(at: value)
        return IndicatorColor(red: color.red, green: color.green, blue: color.blue, opacity: 0.8)
    }

    private func fraction() -> Float {
        0.45 + 0.1 * Float(min(conditions.totalDrops, 40)) / 40
    }

    private func fmt(_ value: Double?, _ digits: Int = 2) -> String { value.map { simNumber($0, digits) } ?? "—" }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 3 * DS.Space.s4
            let wide = width >= DS.Layout.simTwoColumnWidth && !typeSize.isAccessibilitySize
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.s4))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s4))
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.s4) {
                    header
                    if pKa != nil {
                        layout {
                            bench.frame(width: wide ? width * 0.55 : nil)
                            controls.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ContentUnavailableView("아세트산 pKa 자료를 찾지 못했습니다", image: "flask-conical")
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
        .navigationTitle("완충용액 리허설")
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
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text("완충용액의 제조와 범용지시약 pH 확인").dsFont(DS.TypeScale.h2)
                .accessibilityIdentifier("sim6-title")
            if pKaSource?.needsConfirmation == true || indicator?.needsConfirmation == true {
                Label("확인 필요 값 사용", image: "triangle-alert")
                    .foregroundStyle(DS.Palette.accent700)
                    .accessibilityIdentifier("sim6-source-warning")
            }
        }
    }

    private var resetButton: some View {
        Button("처음부터", image: .rotateCcw) {
            conditions = BufferConditions()
            indicatorAdded = false
            completed = false
            stage = 0
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("sim6-reset")
    }

    // MARK: 실험대

    private var bench: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("실험대").dsFont(DS.TypeScale.h4)
            BufferBench3D(colors: [color(.buffer), color(.water)], fractions: [fraction(), fraction()])
                .frame(height: DS.Layout.simBenchHeight)
                .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) { beakerCard(.buffer); beakerCard(.water) }
                VStack(alignment: .leading) { beakerCard(.buffer); beakerCard(.water) }
            }
        }
    }

    private func beakerCard(_ sample: BufferSample) -> some View {
        let isBuffer = sample == .buffer
        let value = pH(sample)
        return VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text(isBuffer ? "완충용액 \(conditions.acidParts) : \(conditions.baseParts)" : "대조군 · 증류수")
                .dsFont(DS.TypeScale.cardTitle)
            Text("pH \(fmt(value))")
                .dsFont(DS.TypeScale.h4)
                .accessibilityIdentifier(isBuffer ? "sim6-buffer-ph" : "sim6-water-ph")
            Text(indicatorAdded ? value.map(UniversalIndicatorColor.name(at:)) ?? "—" : "지시약 넣기 전 · 무색")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
        .accessibilityElement(children: .combine)
    }

    // MARK: 조작

    @ViewBuilder private var controls: some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            switch stage {
            case 0: mixPanel
            case 1: indicatorPanel
            case 2: dosePanel
            default: resultPanel
            }
        }
    }

    private func panel<Content: View>(_ heading: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text(heading).dsFont(DS.TypeScale.h4)
            content()
        }
        .padding(DS.Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    private func part(_ keyPath: WritableKeyPath<BufferConditions, Int>) -> Binding<Int> {
        Binding(get: { conditions[keyPath: keyPath] }, set: {
            conditions[keyPath: keyPath] = $0
            indicatorAdded = false
        })
    }

    private var mixPanel: some View {
        let reportRatio = (conditions.acidParts, conditions.baseParts) == (1, 1) || (conditions.acidParts, conditions.baseParts) == (4, 1)
        let low = pKa.map { $0 - 1 }, high = pKa.map { $0 + 1 }
        let total = Double(conditions.acidParts + conditions.baseParts)
        return panel("완충용액 만들기") {
            HStack {
                Button("1 : 1") { conditions.acidParts = 1; conditions.baseParts = 1 }
                    .accessibilityIdentifier("sim6-preset-equal")
                Button("4 : 1") { conditions.acidParts = 4; conditions.baseParts = 1 }
                    .accessibilityIdentifier("sim6-preset-acidic")
            }
            .buttonStyle(.bordered)
            Stepper("0.5 M 아세트산 \(conditions.acidParts)", value: part(\.acidParts), in: 1...9)
                .accessibilityIdentifier("sim6-acid-parts")
            Stepper("0.5 M 아세트산나트륨 \(conditions.baseParts)", value: part(\.baseParts), in: 1...9)
                .accessibilityIdentifier("sim6-base-parts")
            source(reportRatio ? BufferSources.reportRatio : BufferSources.freeRatio)
            Text("섞은 뒤 [HA] \(simNumber(conditions.acidStockM * Double(conditions.acidParts) / total)) M · [A⁻] \(simNumber(conditions.baseStockM * Double(conditions.baseParts) / total)) M (시료 \(simNumber(conditions.sampleML, 0)) mL)")
            source(BufferSources.sample)
            source(BufferSources.stock)
            if let pKaSource, let value = pKaSource.value {
                Text("pKa \(simNumber(value)) · 완충범위 pH \(fmt(low))~\(fmt(high))")
                source(pKaSource)
            }
            let capacity = conditions.capacityMmol(.buffer)
            Text("중화 상한: 산 n(A⁻) \(simNumber(capacity.acid)) mmol · 염기 n(HA) \(simNumber(capacity.base)) mmol")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
            Text("대조군 증류수의 pH 6.5는 예시 추정값입니다.").font(.caption).foregroundStyle(DS.Palette.textLabel)
            source(BufferSources.water)
        }
    }

    private var indicatorPanel: some View {
        panel("범용지시약") {
            Button("범용지시약 3방울 넣기", image: .droplet) { indicatorAdded = true }
                .buttonStyle(.borderedProminent)
                .disabled(indicatorAdded)
                .accessibilityIdentifier("sim6-add-indicator")
            source(BufferSources.indicatorDrops)
            if indicatorAdded {
                Text("완충용액 pH \(fmt(pH(.buffer))) · \(pH(.buffer).map(UniversalIndicatorColor.name(at:)) ?? "—")")
                    .accessibilityIdentifier("sim6-indicator-result")
                Text("색은 근사 pH 범위만 알려 주는 정성적 방법입니다. 숫자 pH는 항상 함께 확인하세요.")
                    .font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            if let indicator {
                ForEach(indicator.colorTable ?? [], id: \.pH) { step in
                    Text("pH \(step.pH) · \(step.color)").font(.caption)
                }
                HStack {
                    SourceBadge(source: indicator.colorSource, needsConfirmation: indicator.needsConfirmation)
                    Text("문헌값(확인 필요) — 제품에 따라 색조가 다릅니다. 구간 사이 색은 앱이 보간해 표시합니다.")
                        .font(.caption).foregroundStyle(DS.Palette.textLabel)
                }
            }
        }
    }

    private func dose(_ title: String, hcl: Int = 0, naoh: Int = 0, id: String) -> some View {
        Button(title) {
            conditions.hclDrops = min(conditions.hclDrops + hcl, 100)
            conditions.naohDrops = min(conditions.naohDrops + naoh, 100)
        }
        .buttonStyle(.bordered)
        .disabled(conditions.hclDrops + hcl > 100 || conditions.naohDrops + naoh > 100)
        .accessibilityIdentifier(id)
    }

    private var dosePanel: some View {
        let added = conditions.addedMmol()
        return panel("적가") {
            Picker("적가 용액 농도", selection: Binding(get: { conditions.titrantMolarity }, set: {
                conditions.titrantMolarity = $0
                conditions.hclDrops = 0
                conditions.naohDrops = 0
            })) {
                ForEach(Self.titrantChoices, id: \.self) { Text("\(simNumber($0, 1)) M").tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("sim6-titrant")
            source(conditions.titrantMolarity == 6 ? BufferSources.reportHCl : BufferSources.diluteTitrant)
            ViewThatFits(in: .horizontal) {
                HStack { doseButtons }
                VStack(alignment: .leading) { doseButtons }
            }
            Text("두 비커에 같은 양을 넣습니다. 한 방울 \(simNumber(conditions.dropML)) mL")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
            source(BufferSources.drop)
            Text("HCl \(conditions.hclDrops)방울 (H⁺ \(simNumber(added.hcl)) mmol) · NaOH \(conditions.naohDrops)방울 (OH⁻ \(simNumber(added.naoh)) mmol)")
                .accessibilityIdentifier("sim6-drops")
            Button("첨가량 비우기", image: .rotateCcw) {
                conditions.hclDrops = 0
                conditions.naohDrops = 0
            }
            .disabled(conditions.totalDrops == 0)
        }
    }

    @ViewBuilder private var doseButtons: some View {
        dose("HCl +1방울", hcl: 1, id: "sim6-hcl-1")
        dose("HCl +5방울", hcl: 5, id: "sim6-hcl-5")
        dose("NaOH +1방울", naoh: 1, id: "sim6-naoh-1")
        dose("NaOH +5방울", naoh: 5, id: "sim6-naoh-5")
    }

    private var resultPanel: some View {
        let start = fresh(.buffer)
        let bufferNow = pH(.buffer), waterNow = pH(.water)
        let bufferStart = pH(.buffer, start), waterStart = pH(.water, start)
        let bufferDelta = bufferNow.flatMap { now in bufferStart.map { now - $0 } }
        let waterDelta = waterNow.flatMap { now in waterStart.map { now - $0 } }
        let theory = pKa.flatMap { conditions.hendersonPH(.buffer, pKa: $0) }
        return panel("결과 비교") {
            resultCard("완충용액 \(conditions.acidParts) : \(conditions.baseParts)", start: bufferStart, now: bufferNow,
                       theory: theory, theoryApplies: true, delta: bufferDelta)
            resultCard("대조군 · 증류수", start: waterStart, now: waterNow, theory: nil, theoryApplies: false, delta: waterDelta)
            Text("HCl \(conditions.hclDrops)방울 · NaOH \(conditions.naohDrops)방울 (\(simNumber(conditions.titrantMolarity, 1)) M)")
            if let bufferDelta, let waterDelta, abs(waterDelta) > 0 {
                Text("완충용액의 |ΔpH| \(simNumber(abs(bufferDelta)))는 대조군 |ΔpH| \(simNumber(abs(waterDelta)))의 \(simNumber(abs(bufferDelta) / abs(waterDelta) * 100, 0)) %")
                    .accessibilityIdentifier("sim6-summary")
            }
            if theory == nil, conditions.totalDrops > 0 {
                Text("완충 성분(A⁻ 또는 HA)이 소진되어 헨더슨-하셀바흐 식을 쓸 수 없습니다. 완충용량을 넘은 상태입니다.")
                    .font(.caption).foregroundStyle(DS.Palette.accent700)
            }
            Text("pH는 전하균형 solver 값이고, 헨더슨-하셀바흐 값은 이론 비교용입니다.")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
            if completed {
                Label("리허설 완료", image: "circle-check").accessibilityIdentifier("sim6-completed")
            } else {
                HStack {
                    Button("적가로 돌아가기", image: .arrowLeft) { stage = 2 }
                    Button("리허설 완료", image: .check, action: complete)
                        .buttonStyle(.borderedProminent)
                        .disabled(conditions.totalDrops == 0 || bufferNow == nil || waterNow == nil)
                        .accessibilityIdentifier("sim6-complete")
                }
            }
        }
    }

    private func resultCard(_ name: String, start: Double?, now: Double?, theory: Double?, theoryApplies: Bool,
                            delta: Double?) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text(name).dsFont(DS.TypeScale.cardTitle)
            Grid(alignment: .leading, horizontalSpacing: DS.Space.s2, verticalSpacing: DS.Space.s1) {
                GridRow { Text("첨가 전 pH"); Text(fmt(start)) }
                GridRow { Text("현재 pH (전하균형)"); Text(fmt(now)) }
                if theoryApplies { GridRow { Text("헨더슨-하셀바흐 (이론)"); Text(fmt(theory)) } }
                GridRow { Text("ΔpH"); Text(delta.map { ($0 >= 0 ? "+" : "−") + simNumber(abs($0)) } ?? "—") }
                GridRow { Text("지시약 색"); Text(now.map(UniversalIndicatorColor.name(at:)) ?? "—") }
            }
            .font(.caption)
        }
    }

    private func complete() {
        guard !completed, let pKa, let buffer = pH(.buffer), let water = pH(.water) else { return }
        do {
            let record = BufferRecord(conditions: conditions, pKa: pKa, bufferPH: buffer,
                                      bufferHendersonPH: conditions.hendersonPH(.buffer, pKa: pKa), waterPH: water)
            try SimulationRun.record(week: 6, scenarioRaw: "acetate-buffer",
                                     conditionsData: JSONEncoder().encode(record),
                                     endpointML: buffer, userReadingML: water, projectID: project?.recordID, in: context)
            completed = true
        } catch { problem = "리허설 기록을 저장하지 못했습니다." }
    }

    private func source(_ value: SourcedValue) -> some View {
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

    private var progress: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            ProgressView(value: Double(stage + 1), total: Double(steps.count))
                .accessibilityLabel("실험 진행")
            Text("\(stage + 1) / \(steps.count) · \(steps[stage])").dsFont(DS.TypeScale.cardTitle)
            HStack {
                SourceBadge(source: .lecture, needsConfirmation: false)
                Text("일반적인 완충용액 절차").font(.caption).foregroundStyle(DS.Palette.textLabel)
            }
            Label(BufferSources.safety.sourceDetail, image: "shield-alert").font(.caption)
            if stage < lastStage {
                Button("다음 단계", image: .arrowRight) { stage += 1 }
                    .buttonStyle(.borderedProminent)
                    .disabled(stage == 1 && !indicatorAdded)
                    .accessibilityIdentifier("sim6-next")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
