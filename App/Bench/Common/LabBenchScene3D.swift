// LabBenchScene3D.swift
// 공통 실험대의 3D 장면(RealityKit). 4주차 KHPBenchScene3D의 방식(Snapshot 비교 갱신·픽/드래그/탭·선택 고리·카메라·확대·실패 대체)을 따르되,
// 기구 종류와 무관하게 LabBenchModel의 항목·위치·용기를 그립니다. 기구 모형은 기존 usdz를 LabBenchScene.load로 한 번씩만 불러오고,
// 없거나 실패하면 종류별 단순 도형으로 대체합니다. 화면에 보이는 수치·색 이름은 창과 "용기 상태" 줄이 글자로 제공합니다.

import RealityKit
import SwiftUI

struct LabBenchScene3D: View {
    let model: LabBenchModel
    /// 유량이 흐르는 동안 화면의 시계가 주는 시각. 그 시각의 뷰렛 누적을 장면에 반영합니다.
    var date = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage = LabBenchStage()
    @State private var gesture: Gesture?
    @State private var pinchRadius: Float?

    private enum Gesture {
        case orbit(last: CGSize)
        case item(String, offset: SIMD2<Float>)
    }

    var body: some View {
        GeometryReader { proxy in
            let snapshot = LabBenchStage.Snapshot(model, reduceMotion: reduceMotion,
                                                  aspect: Float(proxy.size.width / max(proxy.size.height, 1)), at: date)
            RealityView { content in
                content.camera = .virtual
                // 장면을 실제로 쓸 수 있을 때만 붙입니다. 준비에 실패하면 2D 실험대로 넘깁니다.
                do {
                    try stage.build()
                    content.add(stage.root)
                    stage.apply(snapshot)
                } catch {
                    model.sceneFailed = true
                }
            } update: { _ in
                stage.apply(snapshot)
            }
            .task(id: snapshot.modelNames) { await stage.loadModels(snapshot.placed.map(\.item)) }
            .background(BenchTone.app)
            .contentShape(.rect)
            .gesture(drag(in: proxy.size))
            .simultaneousGesture(MagnifyGesture()
                .onChanged { value in
                    let start = pinchRadius ?? model.camera.radius
                    pinchRadius = start
                    model.camera.radius = start
                    model.camera.zoom(by: 1 / Float(max(value.magnification, 0.01)))
                }
                .onEnded { _ in pinchRadius = nil })
            #if os(macOS)
            .background(ScrollWheel { delta in model.camera.zoom(by: 1 - Float(delta) * 0.012) })
            #endif
        }
        .accessibilityHidden(true)
    }

    private var pickables: [(id: String, center: SIMD2<Float>, radius: Float, height: Float)] {
        model.placedItems.compactMap { item in
            guard let point = model.point(of: item.id) else { return nil }
            let size = stage.size(of: item.id)
            return (item.id, [Float(point.x), Float(point.y)], size.radius, size.height)
        }
    }

    private func drag(in size: CGSize) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard pinchRadius == nil else { return }
                switch gesture {
                case nil:
                    let ray = model.camera.ray(through: value.startLocation, in: size)
                    if let hit = BenchPlacement.pick(ray, items: pickables), let position = model.point(of: hit) {
                        let here = SIMD2<Float>(Float(position.x), Float(position.y))
                        gesture = .item(hit, offset: here - (BenchPlacement.tabletop(ray) ?? here))
                    } else {
                        gesture = .orbit(last: .zero)
                    }
                case .orbit(let last):
                    model.camera.orbit(dx: Float(value.translation.width - last.width),
                                       dy: Float(value.translation.height - last.height))
                    gesture = .orbit(last: value.translation)
                case .item(let id, let offset):
                    guard moved(value),
                          let point = BenchPlacement.tabletop(model.camera.ray(through: value.location, in: size))
                    else { return }
                    let target = point + offset
                    model.drag(id, to: .init(x: Double(target.x), y: Double(target.y)))
                }
            }
            .onEnded { value in
                defer { gesture = nil }
                switch gesture {
                case .item(let id, _):
                    if model.dragging == id { model.drop(id) } else { model.select(id) }
                case .orbit:
                    if !moved(value) { model.select(nil) }
                case nil:
                    break
                }
            }
    }

    private func moved(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) + abs(value.translation.height) > 4
    }
}

// MARK: - 장면

@MainActor
final class LabBenchStage {
    struct Placed: Equatable {
        let item: LabBenchItem
        let x: Float, z: Float
    }

    struct Snapshot: Equatable {
        var placed: [Placed]
        var vessels: [LabBenchVessel]
        var selection: String?, target: String?
        var camera: BenchCamera
        var cameraMoves: Int
        var reduceMotion: Bool
        var aspect: Float

        init(_ model: LabBenchModel, reduceMotion: Bool, aspect: Float, at date: Date = .now) {
            placed = model.placedItems.map { item in
                let point = model.point(of: item.id) ?? .init(x: 0, y: 0)
                return Placed(item: item, x: Float(point.x), z: Float(point.y))
            }
            vessels = model.vessels(at: date)
            selection = model.selection
            target = model.targetItemID
            camera = model.camera
            cameraMoves = model.cameraMoves
            self.reduceMotion = reduceMotion
            self.aspect = aspect
        }

        /// 불러올 모델 이름(중복 없음). 바뀔 때만 로드 작업이 다시 돕니다.
        var modelNames: [String] { Set(placed.compactMap(\.item.modelName)).sorted() }
    }

    struct PreparationError: Error {}

    private enum Style { case solution, amber, wideMouth, dropper, solid, ice, metal, plain }

    let root = Entity()
    private let camera = PerspectiveCamera()
    private let ring = ModelEntity()
    private let targetRing = ModelEntity()
    private let tag = Entity()
    private var holders: [String: Entity] = [:]
    private var bodies: [String: Entity] = [:]
    private var sizes: [String: (radius: Float, height: Float)] = [:]
    private var labels: [String: (holder: Entity, pill: ModelEntity, text: ModelEntity)] = [:]
    private var labelSelected: [String: Bool] = [:]
    private var labelWidths: [String: Float] = [:]
    private var labelTiers: [String: Int] = [:]
    /// 뷰렛 모델의 눈금선(Mark0·MarkFull)과 액체 끝(LiquidEdge) 위치. 항목(holder) 좌표계입니다.
    private struct Gauge { let x: Float, z: Float, bottom: Float, top0: Float, topFull: Float, radius: Float }
    private var gauges: [String: Gauge] = [:]
    private var modelNames: [String: String] = [:]
    private var vesselGroups: [String: Entity] = [:]
    private var shownVessels: [String: [LabBenchVessel]] = [:]
    /// 모델 이름별 원본(한 번만 로드). 실패한 이름은 들어 있지 않고 도형으로 그립니다.
    private var models: [String: Entity] = [:]
    private var attempted: Set<String> = []
    private var last: Snapshot?

    func size(of id: String) -> (radius: Float, height: Float) { sizes[id] ?? (0.07, 0.15) }

    /// 화면 밖 렌더링(스냅샷 테스트)이 쓰는 진입점. 화면과 같은 순서(조립 → 반영 → 모델 불러오기)로 장면을 준비하고,
    /// 렌더러의 활성 카메라로 쓸 카메라 엔티티를 열어 둡니다. 장면 구성 코드는 복제하지 않습니다.
    var cameraEntity: Entity { camera }

    func prepare(_ snapshot: Snapshot) async throws {
        try build()
        apply(snapshot)
        await loadModels(snapshot.placed.map(\.item))
        apply(snapshot)
    }

    // MARK: 재질

    private static func rgba(_ color: LabBenchColor, _ alpha: Double = 1) -> SimpleMaterial.Color {
        .init(red: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255, blue: CGFloat(color.b) / 255, alpha: alpha)
    }

    private static func solid(_ color: SimpleMaterial.Color, rough: Float = 0.6) -> RealityKit.Material {
        SimpleMaterial(color: color, roughness: .float(rough), isMetallic: false)
    }

    private static func clear(_ tint: SimpleMaterial.Color, opacity: Float) -> RealityKit.Material {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint)
        material.roughness = 0.15
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        material.faceCulling = .none
        return material
    }

    /// 유리 기구: 4주차 장면(KHPBenchScene3D.glass)과 같은 청회색 반투명. 앞뒤 면을 모두 그려 가장자리가 짙게 보입니다.
    private static let glass: RealityKit.Material = {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: rgba(LabBenchColor(212, 226, 234)))
        material.roughness = 0.05
        material.blending = .transparent(opacity: .init(floatLiteral: 0.34))
        material.faceCulling = .none
        material.writesDepth = false
        return material
    }()

    private static func setMaterial(_ material: RealityKit.Material, on entity: Entity) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = Array(repeating: material, count: max(model.materials.count, 1))
            entity.components.set(model)
        }
        for child in entity.children { setMaterial(material, on: child) }
    }

    private static func flat(_ color: SimpleMaterial.Color) -> RealityKit.Material {
        var material = UnlitMaterial(color: color)
        material.faceCulling = .none
        return material
    }

    // 3D 재질 전용 색은 디자인 토큰(BenchTone)에서 가져옵니다.
    private static let accent = BenchColor(BenchTone.accent), warning = BenchColor(BenchTone.warning)
    private static let ink = BenchColor(BenchTone.text), white = BenchColor.white

    private static func part(_ mesh: MeshResource, _ material: RealityKit.Material,
                             _ x: Float = 0, _ y: Float = 0, _ z: Float = 0) -> ModelEntity {
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.position = [x, y, z]
        return entity
    }

    // MARK: 조립

    func build() throws {
        guard root.children.isEmpty else { return }
        do {
            camera.camera = .init(near: 0.05, far: 50, fieldOfViewInDegrees: BenchCamera.fovDegrees,
                                  fieldOfViewOrientation: .vertical)
            root.addChild(camera)
            let sun = DirectionalLight()
            sun.light.intensity = 3200
            sun.shadow = .init()
            sun.look(at: .zero, from: [1.1, 3, 1.9], relativeTo: nil)
            root.addChild(sun)
            let fill = DirectionalLight()
            fill.light.intensity = 1300
            fill.look(at: .zero, from: [-1.6, 1.4, 2.4], relativeTo: nil)
            root.addChild(fill)
            // 상판: 4주차와 같은 치수(2.6 × 1.3 m).
            root.addChild(Self.part(.generateBox(width: 2.6, height: 0.05, depth: 1.3), Self.solid(Self.white, rough: 0.8), 0, -0.025, 0))
            root.addChild(Self.part(.generateBox(width: 2.6, height: 0.5, depth: 1.3), Self.solid(BenchColor(BenchTone.line)), 0, -0.3, 0))

            // 선택 고리(실선)와 조작 대상 고리(점선). 둘 다 단위 반지름이고 항목 크기에 맞춰 키웁니다.
            ring.model = .init(mesh: try BenchScene.lathe([[1, 0], [1.07, 0]], segments: 64), materials: [Self.flat(Self.accent)])
            ring.isEnabled = false
            root.addChild(ring)
            let dashes = (0..<28).map { index -> ClosedRange<Float> in
                let start = Float(index) * 2 * .pi / 28
                return start...(start + .pi / 28)
            }
            targetRing.model = .init(mesh: try BenchScene.lathe([[1, 0], [1.1, 0]], segments: 3, arcs: dashes),
                                     materials: [Self.flat(Self.warning)])
            targetRing.isEnabled = false
            root.addChild(targetRing)
            Self.fill(tag, "조작 대상", pill: Self.warning, text: Self.white, scale: 0.017)
            tag.isEnabled = false
            root.addChild(tag)
            guard ring.model != nil, targetRing.model != nil else { throw PreparationError() }
        } catch {
            root.children.removeAll()
            throw error
        }
    }

    /// 글자 알약(항상 카메라를 향함). holder 아래에 알약과 글자를 둡니다.
    @discardableResult
    private static func fill(_ holder: Entity, _ string: String, pill: SimpleMaterial.Color, text: SimpleMaterial.Color,
                             scale: Float) -> (pill: ModelEntity, text: ModelEntity) {
        let font = MeshResource.Font(name: "AppleSDGothicNeo-SemiBold", size: 1) ?? .systemFont(ofSize: 1)
        let mesh = MeshResource.generateText(string, extrusionDepth: 0.001, font: font)
        let label = ModelEntity(mesh: mesh, materials: [flat(text)])
        label.scale = .init(repeating: scale)
        label.position = [-mesh.bounds.center.x * scale, -mesh.bounds.center.y * scale, 0.001]
        let width = mesh.bounds.extents.x * scale + 0.03
        let capsule = ModelEntity(mesh: .generatePlane(width: width, height: 0.048, cornerRadius: 0.024), materials: [flat(pill)])
        holder.components.set(BillboardComponent())
        holder.addChild(capsule)
        holder.addChild(label)
        return (capsule, label)
    }

    // MARK: 항목

    /// 시약은 병 모양·뚜껑·몸통 색으로, 기구는 기본 상자로 구분합니다. 이름은 구형 기구장 병 에셋(CabinetBottle*)의 종류를 따릅니다.
    private static func style(_ item: LabBenchItem) -> Style {
        if case .symbol(let name) = item.thumbnail {
            if ["box", "grid-3x3"].contains(name) { return .solid }
            if name == "snowflake" { return .ice }
            if ["square", "slash"].contains(name) { return .metal }
        }
        guard item.kind == .reagent else { return .plain }
        if case .asset(let name) = item.thumbnail {
            if ["CabinetBottleAmber", "CabinetBottleMethylOrange", "CabinetBottleAceticAcid"].contains(name) { return .amber }
            if ["CabinetBottleSodiumHydroxide", "CabinetBottleSodiumAcetate"].contains(name) { return .wideMouth }
            if name == "CabinetBottleDropper" { return .dropper }
        }
        return .solution
    }

    /// 병 몸통·뚜껑 색(ReagentBottleModel의 몸통 유리색과 뚜껑색 값). 형태로도 구분되므로 색만으로 전하지 않습니다.
    private static func tone(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> SimpleMaterial.Color {
        .init(red: r, green: g, blue: b, alpha: a)
    }

    private static func bottle(radius: Float, height: Float, neck: Float, neckHeight: Float, glassTint: SimpleMaterial.Color,
                               cap: SimpleMaterial.Color, capRadius: Float, capHeight: Float, bulb: Bool = false) -> Entity {
        let body = Entity()
        let shoulder = height - neckHeight
        body.addChild(part(.generateCylinder(height: shoulder, radius: radius), clear(glassTint, opacity: 0.7), 0, shoulder / 2, 0))
        body.addChild(part(.generateCylinder(height: neckHeight, radius: neck), clear(glassTint, opacity: 0.7), 0, shoulder + neckHeight / 2, 0))
        if bulb {
            // 스포이드 병: 고무 주머니가 뚜껑 위로 솟습니다.
            body.addChild(part(.generateCylinder(height: capHeight, radius: capRadius), solid(cap), 0, height + capHeight / 2, 0))
            let rubber = part(.generateSphere(radius: capRadius * 0.9), solid(ink), 0, height + capHeight + capRadius * 0.9, 0)
            rubber.scale = [1, 1.5, 1]
            body.addChild(rubber)
        } else {
            body.addChild(part(.generateCylinder(height: capHeight, radius: capRadius), solid(cap), 0, height + capHeight / 2, 0))
        }
        return body
    }

    /// 실험대에서 한눈에 구분되는 크기(가장 긴 변, m). 화면용 값입니다.
    private static func targetSize(_ model: String) -> Float {
        switch model {
        case "Burette", "BuretteStand": 0.6
        case "VolumetricPipette10mL", "Pipette", "Thermometer": 0.34
        case "DryingOven", "RubberTubing": 0.27
        case "Stopper": 0.07
        default: 0.2
        }
    }

    /// 항목의 몸체와 크기(바닥 반경·높이). 모델이 불러와져 있으면 크기를 맞춘 모델, 아니면 종류별 도형.
    private func makeBody(_ item: LabBenchItem) -> (body: Entity, size: (radius: Float, height: Float)) {
        let neutral = Self.solid(BenchColor(BenchTone.disabled))
        if let name = item.modelName, let proto = models[name] {
            let pivot = Entity()
            pivot.addChild(proto.clone(recursive: true))
            let bounds = pivot.visualBounds(relativeTo: pivot)
            let longest = max(bounds.extents.x, bounds.extents.y, bounds.extents.z)
            if longest > 0.0001 {
                let scale = Self.targetSize(name) / longest
                pivot.scale = .init(repeating: scale)
                pivot.position = [-bounds.center.x * scale, -bounds.min.y * scale, -bounds.center.z * scale]
                let holder = Entity()
                holder.addChild(pivot)
                return (holder, (max(bounds.extents.x, bounds.extents.z) / 2 * scale, bounds.extents.y * scale))
            }
        }
        let body = Entity()
        switch Self.style(item) {
        case .solution:
            return (Self.bottle(radius: 0.03, height: 0.095, neck: 0.013, neckHeight: 0.02, glassTint: Self.tone(0.68, 0.79, 0.77),
                                cap: Self.tone(0.30, 0.44, 0.47), capRadius: 0.016, capHeight: 0.014), (0.03, 0.109))
        case .amber:
            return (Self.bottle(radius: 0.03, height: 0.105, neck: 0.012, neckHeight: 0.026, glassTint: Self.tone(0.34, 0.14, 0.057),
                                cap: Self.tone(0.85, 0.74, 0.54), capRadius: 0.015, capHeight: 0.014), (0.03, 0.119))
        case .wideMouth:
            return (Self.bottle(radius: 0.036, height: 0.07, neck: 0.03, neckHeight: 0.012, glassTint: Self.tone(0.91, 0.89, 0.83),
                                cap: Self.tone(0.12, 0.23, 0.68), capRadius: 0.032, capHeight: 0.016), (0.036, 0.086))
        case .dropper:
            return (Self.bottle(radius: 0.023, height: 0.07, neck: 0.011, neckHeight: 0.014, glassTint: Self.tone(0.91, 0.89, 0.83),
                                cap: Self.tone(0.30, 0.44, 0.47), capRadius: 0.012, capHeight: 0.01, bulb: true), (0.023, 0.12))
        case .solid:
            // 고체 시약: 낮고 넓은 광구병에 가루가 담긴 모양.
            body.addChild(Self.part(.generateCylinder(height: 0.045, radius: 0.04), Self.clear(Self.tone(0.91, 0.89, 0.83), opacity: 0.7), 0, 0.0225, 0))
            body.addChild(Self.part(.generateBox(width: 0.05, height: 0.025, depth: 0.05), Self.solid(Self.white), 0, 0.0125 + 0.005, 0))
            body.addChild(Self.part(.generateCylinder(height: 0.012, radius: 0.04), Self.solid(Self.tone(0.30, 0.44, 0.47)), 0, 0.051, 0))
            return (body, (0.04, 0.057))
        case .ice:
            body.addChild(Self.part(.generateBox(width: 0.045, height: 0.04, depth: 0.045), Self.clear(Self.tone(0.83, 0.89, 0.92), opacity: 0.6), -0.02, 0.02, 0))
            body.addChild(Self.part(.generateBox(width: 0.04, height: 0.035, depth: 0.04), Self.clear(Self.tone(0.83, 0.89, 0.92), opacity: 0.6), 0.025, 0.0175, 0.01))
            return (body, (0.045, 0.04))
        case .metal:
            // 금속 조각·리본: 납작한 판.
            body.addChild(Self.part(.generateBox(width: 0.09, height: 0.006, depth: 0.03), neutral, 0, 0.003, 0))
            return (body, (0.045, 0.006))
        case .plain:
            body.addChild(Self.part(.generateBox(width: 0.12, height: 0.08, depth: 0.1), neutral, 0, 0.04, 0))
            return (body, (0.07, 0.08))
        }
    }

    private func install(_ item: LabBenchItem, in holder: Entity) {
        bodies[item.id]?.removeFromParent()
        let (body, size) = makeBody(item)
        holder.addChild(body)
        bodies[item.id] = body
        sizes[item.id] = size
        modelNames[item.id] = item.modelName
        gauges[item.id] = nil
        if item.modelName == "Burette", let m0 = body.findEntity(named: "Mark0"), let mf = body.findEntity(named: "MarkFull"),
           let edge = body.findEntity(named: "LiquidEdge") {
            let p0 = m0.position(relativeTo: holder), pf = mf.position(relativeTo: holder), pe = edge.position(relativeTo: holder)
            gauges[item.id] = Gauge(x: p0.x, z: p0.z, bottom: pe.y, top0: p0.y, topFull: pf.y, radius: max(abs(pe.x - p0.x) * 0.97, 0.003))
        }
        placeLabel(item.id)
    }

    private func makeHolder(_ item: LabBenchItem) -> Entity {
        let holder = Entity()
        root.addChild(holder)
        holders[item.id] = holder
        install(item, in: holder)
        let name = item.name.count > 14 ? String(item.name.prefix(13)) + "…" : item.name
        let anchor = Entity()
        let parts = Self.fill(anchor, name, pill: Self.white, text: Self.ink, scale: 0.017)
        holder.addChild(anchor)
        labels[item.id] = (anchor, parts.pill, parts.text)
        labelWidths[item.id] = Float(name.count) * 0.0155 + 0.03
        placeLabel(item.id)
        labelSelected[item.id] = false
        return holder
    }

    private func placeLabel(_ id: String) {
        labels[id]?.holder.position = [0, size(of: id).height + 0.05 + Float(labelTiers[id] ?? 0) * 0.05, 0]
    }

    /// 라벨이 서로 가리지 않게, 가로로 겹치는 항목끼리 높이 단계를 달리합니다(왼쪽부터 가장 낮은 빈 단계).
    private func arrangeLabels(_ placed: [Placed]) {
        var taken: [(x: Float, half: Float, tier: Int)] = []
        for item in placed.sorted(by: { ($0.x, $0.item.id) < ($1.x, $1.item.id) }) {
            let half = (labelWidths[item.item.id] ?? 0.2) / 2
            var tier = 0
            while taken.contains(where: { $0.tier == tier && abs($0.x - item.x) < $0.half + half + 0.03 }) { tier += 1 }
            taken.append((item.x, half, tier))
            if labelTiers[item.item.id] != tier {
                labelTiers[item.item.id] = tier
                placeLabel(item.item.id)
            }
        }
    }

    /// 아직 불러오지 않은 모델을 한 번씩 불러와, 그 모델을 쓰는 항목의 몸체를 바꿉니다.
    func loadModels(_ items: [LabBenchItem]) async {
        for name in Set(items.compactMap(\.modelName)).sorted() where !attempted.contains(name) {
            attempted.insert(name)
            let glass = EquipmentItem.catalog.flatMap(\.items).first { $0.id == name }?.glassParts ?? []
            // 구형 유리 재질(불투명도 0.07)은 흰 상판에서 보이지 않아, 불러온 뒤 4주차와 같은 유리 재질로 바꿉니다.
            guard let entity = await LabBenchScene.load(name) else { continue }
            for part in glass { if let node = entity.findEntity(named: part) { Self.setMaterial(Self.glass, on: node) } }
            models[name] = entity
            for placed in last?.placed ?? [] where placed.item.modelName == name {
                guard let holder = holders[placed.item.id] else { continue }
                install(placed.item, in: holder)
                shownVessels[placed.item.id] = nil
            }
            if let last { syncVessels(last.vessels) }
        }
    }

    // MARK: 용기

    /// 항목마다 담긴 용액(시험관 열, 비커 용액)을 그 항목 위치에 그립니다. 용기 목록이 바뀐 항목만 다시 만듭니다.
    private func syncVessels(_ vessels: [LabBenchVessel]) {
        for (id, holder) in holders {
            let list = vessels.filter { $0.itemID == id && $0.drawsLiquid }
            guard shownVessels[id] != list || (vesselGroups[id] == nil && !list.isEmpty) else { continue }
            shownVessels[id] = list
            vesselGroups[id]?.removeFromParent()
            vesselGroups[id] = nil
            guard !list.isEmpty else { continue }
            let group = Entity()
            let size = size(of: id)
            for (index, vessel) in list.enumerated() {
                let offset = Float(index) - Float(list.count - 1) / 2
                group.addChild(Self.vessel(vessel, size: size, count: list.count, offset: offset,
                                           gauge: gauges[id], conical: modelNames[id] == "Erlenmeyer250mL"))
            }
            holder.addChild(group)
            vesselGroups[id] = group
        }
    }

    private static func vessel(_ vessel: LabBenchVessel, size: (radius: Float, height: Float), count: Int,
                               offset: Float, gauge: Gauge?, conical: Bool) -> Entity {
        // 탁함은 용액 색을 흰색 쪽으로 섞어 더 불투명하게 그립니다. 미리보기는 더 옅게 그립니다.
        let tint = vessel.cloudy ? vessel.color.mixed(with: .init(255, 255, 255), 0.3) : vessel.color
        // 탁도가 있으면 맑음(0.35)에서 우윳빛(0.95)까지 불투명도를 올립니다(3주차 혼합 후 시간 경과).
        // 밑에 표시(×)가 있는 용기는 맑을 때 표시가 비쳐 보이도록 더 투명하게 시작해 완전히 가릴 때까지 올립니다.
        let alpha = vessel.turbidity.map { vessel.mark == nil ? 0.35 + 0.6 * $0 : 0.2 + 0.78 * $0 } ?? (vessel.cloudy ? 0.95 : 0.75)
        let opacity = alpha * (vessel.preview ? 0.55 : 1)
        if vessel.shape == .burette {
            // 뷰렛: 눈금 0(위)에서 용량(아래) 사이의 메니스커스부터 액체 끝까지.
            let cell = Entity()
            guard let gauge else { return cell }
            let used = Float(min(max(vessel.level ?? 0, 0), 1))
            let length = max(gauge.top0 + (gauge.topFull - gauge.top0) * used - gauge.bottom, 0.002)
            cell.addChild(part(.generateCylinder(height: length, radius: gauge.radius), clear(rgba(tint), opacity: Float(opacity)),
                               gauge.x, gauge.bottom + length / 2, gauge.z))
            return cell
        }
        if conical, vessel.shape == .beaker {
            // 삼각플라스크: 몸통이 목 쪽으로 좁아지므로 원뿔대로 그립니다.
            let body = size.height * 0.7, neck = size.radius * 0.2, bottom = size.radius * 0.88
            let height = body * 0.9 * Float(min(max(vessel.level ?? 0.6, 0.05), 1))
            let top = max(bottom - (bottom - neck) * height / body, neck)
            let cell = Entity()
            cell.position = [0, 0.006, 0]
            cell.addChild(part(LabBenchScene.frustum(height: height, bottom: bottom, top: top), clear(rgba(tint), opacity: Float(opacity))))
            if vessel.precipitate { cell.addChild(part(.generateCylinder(height: 0.012, radius: bottom), solid(white), 0, 0.006, 0)) }
            if let visibility = vessel.mark { cell.addChild(mark(radius: bottom, visibility: visibility, y: -0.006)) }
            return cell
        }
        let tube = vessel.shape == .testTube
        let radius: Float = tube ? 0.013 : size.radius * (count > 1 ? 0.4 : 0.6)
        let full: Float = tube ? 0.075 : size.height * 0.55
        let height = full * Float(min(max(vessel.level ?? 0.6, 0.05), 1))
        let base: Float = tube ? size.height * 0.3 : 0.01
        let spacing: Float = tube ? 0.034 : size.radius * 0.95
        let cell = Entity()
        cell.position = [offset * spacing, base, 0]
        cell.addChild(part(.generateCylinder(height: height, radius: radius), clear(rgba(tint), opacity: Float(opacity)), 0, height / 2, 0))
        if tube {
            cell.addChild(part(.generateCylinder(height: full, radius: radius + 0.002), clear(white, opacity: 0.25), 0, full / 2, 0))
        }
        if vessel.precipitate {
            cell.addChild(part(.generateCylinder(height: 0.012, radius: radius), solid(white), 0, 0.006, 0))
        }
        if !tube, let visibility = vessel.mark { cell.addChild(mark(radius: radius, visibility: visibility, y: -base)) }
        return cell
    }

    /// 용기 밑에 깔린 표시(×) 종이. ×는 불투명하게 그리고, 위의 용액이 탁해지며 가립니다(완전히 탁해지면 그리지 않음).
    /// 같은 내용을 용기 상태 글자로도 전합니다.
    private static func mark(radius: Float, visibility: Double, y: Float) -> Entity {
        let paper = Entity()
        paper.position = [0, y, 0]
        paper.addChild(part(.generateBox(width: radius * 2.6, height: 0.002, depth: radius * 2.6), solid(white), 0, 0.001, 0))
        guard visibility > 0.02 else { return paper }
        for angle in [Float.pi / 4, -Float.pi / 4] {
            let bar = part(.generateBox(width: radius * 2.2, height: 0.002, depth: radius * 0.3), solid(ink), 0, 0.003, 0)
            bar.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
            paper.addChild(bar)
        }
        return paper
    }

    // MARK: 상태 반영

    func apply(_ now: Snapshot) {
        guard !root.children.isEmpty, now != last else { return }
        let before = last
        last = now
        let animated = !now.reduceMotion

        if before?.aspect != now.aspect {
            camera.camera.fieldOfViewInDegrees = BenchCamera.fovDegrees(aspect: now.aspect)
        }
        let probe = Entity()
        probe.look(at: now.camera.target, from: now.camera.position, relativeTo: nil)
        if animated, let before, before.cameraMoves != now.cameraMoves {
            camera.move(to: probe.transform, relativeTo: nil, duration: 0.45, timingFunction: .easeInOut)
        } else if before?.camera != now.camera {
            camera.stopAllAnimations()
            camera.transform = probe.transform
        }

        let ids = Set(now.placed.map(\.item.id))
        for id in holders.keys where !ids.contains(id) {
            holders[id]?.removeFromParent()
            holders[id] = nil; bodies[id] = nil; labels[id] = nil; labelSelected[id] = nil; labelWidths[id] = nil; labelTiers[id] = nil
            vesselGroups[id] = nil; shownVessels[id] = nil; sizes[id] = nil; gauges[id] = nil; modelNames[id] = nil
        }
        for placed in now.placed {
            let id = placed.item.id
            let holder = holders[id] ?? makeHolder(placed.item)
            let position = SIMD3<Float>(placed.x, 0, placed.z)
            if holder.position != position { holder.position = position }
            let selected = now.selection == id
            if labelSelected[id] != selected {
                labelSelected[id] = selected
                labels[id]?.pill.model?.materials = [Self.flat(selected ? Self.accent : Self.white)]
                labels[id]?.text.model?.materials = [Self.flat(selected ? Self.white : Self.ink)]
            }
        }
        syncVessels(now.vessels)
        arrangeLabels(now.placed)

        if let id = now.selection, let placed = now.placed.first(where: { $0.item.id == id }) {
            ring.isEnabled = true
            ring.scale = .init(repeating: max(size(of: id).radius * 1.2, 0.06))
            ring.position = [placed.x, 0.003, placed.z]
        } else {
            ring.isEnabled = false
        }

        // 조작 대상: 점선 고리와 "조작 대상" 글자(색이 아닌 형태·글자로도 구분됩니다).
        if let id = now.target, let placed = now.placed.first(where: { $0.item.id == id }) {
            targetRing.isEnabled = true
            targetRing.scale = .init(repeating: max(size(of: id).radius * 1.45, 0.08))
            targetRing.position = [placed.x, 0.002, placed.z]
            tag.isEnabled = true
            tag.position = [placed.x, size(of: id).height + 0.1, placed.z]
        } else {
            targetRing.isEnabled = false
            tag.isEnabled = false
        }
    }
}
