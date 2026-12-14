// KHPBenchScene3D.swift
// RealityKit 실험대. 디자인 번들 lab-bench-3d.js의 치수를 기본 도형으로 옮겼습니다.
// 값은 모두 KHPBenchModel에서 읽고, 화면에 보이는 수치는 떠 있는 창이 글자로 제공합니다.

import RealityKit
import SwiftUI

struct KHPBenchScene3D: View {
    let model: KHPBenchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scene = BenchScene()
    @State private var gesture: Gesture?
    @State private var pinchRadius: Float?

    private enum Gesture {
        case orbit(last: CGSize)
        case item(String, offset: SIMD2<Float>, movable: Bool)
    }

    var body: some View {
        GeometryReader { proxy in
            let snapshot = BenchScene.Snapshot(model, reduceMotion: reduceMotion,
                                               aspect: Float(proxy.size.width / max(proxy.size.height, 1)))
            RealityView { content in
                content.camera = .virtual
                // 장면을 실제로 쓸 수 있을 때만 붙입니다. 준비에 실패하면 대체 화면으로 넘깁니다.
                do {
                    try scene.build()
                    content.add(scene.root)
                    scene.apply(snapshot)
                } catch {
                    model.sceneFailed = true
                }
            } update: { _ in
                scene.apply(snapshot)
            }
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

    private func drag(in size: CGSize) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard pinchRadius == nil else { return }
                switch gesture {
                case nil:
                    let ray = model.camera.ray(through: value.startLocation, in: size)
                    let hit = BenchPlacement.pick(ray, items: BenchItem.placed.map {
                        ($0.id, model.positions[$0.id] ?? .zero, $0.place!.footprint, $0.place!.height)
                    })
                    if let hit, let position = model.positions[hit] {
                        let point = BenchPlacement.tabletop(ray) ?? position
                        gesture = .item(hit, offset: position - point, movable: model.canMoveItems)
                    } else {
                        gesture = .orbit(last: .zero)
                    }
                case .orbit(let last):
                    model.camera.orbit(dx: Float(value.translation.width - last.width),
                                       dy: Float(value.translation.height - last.height))
                    gesture = .orbit(last: value.translation)
                case .item(let id, let offset, let movable):
                    guard movable, moved(value),
                          let point = BenchPlacement.tabletop(model.camera.ray(through: value.location, in: size))
                    else { return }
                    model.dragging = id
                    model.selection = id
                    model.drag(id, to: point + offset)
                }
            }
            .onEnded { value in
                defer { gesture = nil }
                switch gesture {
                case .item(let id, _, let movable):
                    if model.dragging == id {
                        model.dragging = nil
                        model.drop(id)
                    } else if moved(value), !movable {
                        model.blockedMove()
                    } else {
                        model.tap(id)
                    }
                case .orbit:
                    if !moved(value) { model.tap(nil) }
                case nil:
                    break
                }
            }
    }

    private func moved(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) + abs(value.translation.height) > 4
    }
}

#if os(macOS)
/// 실험대 위에 포인터가 있을 때만 휠을 확대·축소로 받습니다. 떠 있는 창 위에서는 받지 않습니다.
struct ScrollWheel: NSViewRepresentable {
    let zoom: (CGFloat) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view] event in
            guard let view, let window = view.window, event.window === window,
                  view.bounds.contains(view.convert(event.locationInWindow, from: nil)),
                  BenchHover.overBench else { return event }
            context.coordinator.zoom(event.scrollingDeltaY)
            return nil
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.zoom = zoom
    }

    func makeCoordinator() -> Coordinator { Coordinator(zoom: zoom) }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.monitor.map(NSEvent.removeMonitor)
    }

    final class Coordinator {
        var zoom: (CGFloat) -> Void
        var monitor: Any?
        init(zoom: @escaping (CGFloat) -> Void) { self.zoom = zoom }
    }
}
#endif

/// 포인터가 떠 있는 창 위에 있으면 실험대의 휠 확대를 막습니다.
@MainActor enum BenchHover {
    static var windows = 0
    static var overBench: Bool { windows == 0 }
}

// MARK: - 장면

@MainActor
final class BenchScene {
    struct Snapshot: Equatable {
        var positions: [String: SIMD2<Float>]
        var selection: String?, dragging: String?
        var showTargets: Bool
        var readingCS: Int
        var band: BenchSampleBand?
        var camera: BenchCamera
        var cameraMoves: Int, arrangeMoves: Int, drops: Int
        var reduceMotion: Bool
        var aspect: Float

        init(_ model: KHPBenchModel, reduceMotion: Bool, aspect: Float) {
            self.aspect = aspect
            positions = model.positions
            selection = model.selection
            dragging = model.dragging
            showTargets = model.mode == .design
            readingCS = model.drip.readingCS
            band = model.band
            camera = model.camera
            cameraMoves = model.cameraMoves
            arrangeMoves = model.arrangeMoves
            drops = model.drops
            self.reduceMotion = reduceMotion
        }
    }

    struct PreparationError: Error {}

    static let y0: Float = 0.92, y50: Float = 0.40, liquidFloor: Float = 0.335
    #if DEBUG
    /// 검증용: 도형 생성 실패를 주입합니다. 실패 뒤의 처리는 운영과 같은 경로를 탑니다.
    static var failsPreparation = false
    #endif

    let root = Entity()
    private let camera = PerspectiveCamera()
    private var items: [String: Entity] = [:]
    private var labels: [String: (pill: ModelEntity, text: ModelEntity)] = [:]
    private var targets: [String: ModelEntity] = [:]
    private let ring = ModelEntity()
    private let liquid = ModelEntity()
    private let flaskLiquid = ModelEntity()
    private let cock = ModelEntity()
    private let drop = ModelEntity()
    private var last: Snapshot?
    private var dropRun = 0

    // MARK: 재질과 도형

    private static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> SimpleMaterial.Color {
        .init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
              blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    private static func solid(_ hex: UInt32, rough: Float = 0.55, metal: Bool = false) -> RealityKit.Material {
        SimpleMaterial(color: color(hex), roughness: .float(rough), isMetallic: metal)
    }

    private static func clear(_ tint: SimpleMaterial.Color, opacity: Float, rough: Float = 0.2) -> RealityKit.Material {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint)
        material.roughness = .init(floatLiteral: rough)
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        material.faceCulling = .none
        return material
    }

    private static func flat(_ hex: UInt32, opacity: Float = 1) -> RealityKit.Material {
        var material = UnlitMaterial(color: color(hex))
        material.faceCulling = .none
        if opacity < 1 { material.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        return material
    }

    private static let ink = solid(0x37352f), metal = solid(0xb4b0aa, rough: 0.3, metal: true)
    private static let warm = solid(0xe9e5e0), plastic = solid(0xf3f1ed, rough: 0.4), white = solid(0xffffff, rough: 0.8)
    private static let glass = clear(color(0xd4e2ea), opacity: 0.34, rough: 0.05)

    private static func part(_ mesh: MeshResource, _ material: RealityKit.Material,
                             _ x: Float = 0, _ y: Float = 0, _ z: Float = 0) -> ModelEntity {
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.position = [x, y, z]
        return entity
    }

    private static func box(_ w: Float, _ h: Float, _ d: Float) -> MeshResource {
        .generateBox(width: w, height: h, depth: d)
    }

    private static func cylinder(_ radius: Float, _ height: Float) -> MeshResource {
        .generateCylinder(height: height, radius: radius)
    }

    /// (반지름, 높이) 단면을 y축으로 돌린 회전체. arcs로 일부 각도만 만들 수 있습니다.
    static func lathe(_ profile: [SIMD2<Float>], segments: Int = 48,
                      arcs: [ClosedRange<Float>] = [0...(2 * .pi)]) throws -> MeshResource {
        #if DEBUG
        if failsPreparation { throw PreparationError() }
        #endif
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        let rows = UInt32(profile.count)
        for arc in arcs {
            let base = UInt32(positions.count)
            for step in 0...segments {
                let angle = arc.lowerBound + (arc.upperBound - arc.lowerBound) * Float(step) / Float(segments)
                positions += profile.map { [$0.x * cos(angle), $0.y, $0.x * sin(angle)] }
            }
            for step in 0..<UInt32(segments) {
                for row in 0..<(rows - 1) {
                    let a = base + step * rows + row, b = a + rows
                    indices += [a, a + 1, b, a + 1, b + 1, b]
                }
            }
        }
        var descriptor = MeshDescriptor(name: "lathe")
        descriptor.positions = MeshBuffer(positions)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }

    // MARK: 조립

    /// 여덟 기구와 액면·시료까지 모두 만들어졌을 때만 성공합니다.
    func build() throws {
        guard root.children.isEmpty else { return }
        do {
            try assemble()
            guard items.count == BenchItem.placed.count, liquid.model != nil, flaskLiquid.model != nil,
                  ring.model != nil else { throw PreparationError() }
        } catch {
            root.children.removeAll()
            items = [:]
            labels = [:]
            targets = [:]
            throw error
        }
    }

    var isReady: Bool { !root.children.isEmpty }
    var itemIDs: Set<String> { Set(items.keys) }

    private func assemble() throws {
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

        root.addChild(Self.part(Self.box(2.6, 0.05, 1.3), Self.white, 0, -0.025, 0))
        root.addChild(Self.part(Self.box(2.6, 0.5, 1.3), Self.solid(0xe3dfda), 0, -0.3, 0))

        for item in BenchItem.placed {
            let entity = Entity()
            for part in try Self.parts(item.id) { entity.addChild(part) }
            items[item.id] = entity
            root.addChild(entity)
            addLabel(item, to: entity)

            let arcs = (0..<28).map { index -> ClosedRange<Float> in
                let start = Float(index) * 2 * .pi / 28
                return start...(start + .pi / 28)
            }
            let target = ModelEntity(mesh: try Self.lathe([[1, 0], [1.06, 0]], segments: 3, arcs: arcs),
                                     materials: [Self.flat(0x615d59, opacity: 0.55)])
            target.scale = .init(repeating: item.place!.footprint)
            target.position = [item.place!.target.x, item.id == "flask" ? 0.016 : 0.002, item.place!.target.y]
            targets[item.id] = target
            root.addChild(target)
        }

        // 뷰렛에 딸린 움직이는 부분
        if let burette = items["burette"] {
            liquid.model = .init(mesh: Self.cylinder(0.0115, 1), materials: [Self.clear(Self.color(0xb7d0e4), opacity: 0.85)])
            cock.model = .init(mesh: Self.box(0.052, 0.008, 0.01), materials: [Self.ink])
            cock.position = [0.05, 0.325, 0.017]
            drop.model = .init(mesh: .generateSphere(radius: 0.0045), materials: [Self.clear(Self.color(0xb7d0e4), opacity: 0.9)])
            drop.isEnabled = false
            for part in [liquid, cock, drop] { burette.addChild(part) }
        }
        if let flask = items["flask"] {
            flaskLiquid.model = .init(
                mesh: try Self.lathe([[0, 0.003], [0.066, 0.003], [0.068, 0.02], [0.056, 0.055], [0, 0.055]]),
                materials: [Self.clear(Self.color(0xffffff), opacity: 0.6)])
            flask.addChild(flaskLiquid)
        }
        ring.model = .init(mesh: try Self.lathe([[1, 0], [1.07, 0]], segments: 64), materials: [Self.flat(0x0075de)])
        ring.isEnabled = false
        root.addChild(ring)
    }

    private static func parts(_ id: String) throws -> [ModelEntity] {
        switch id {
        case "burette":
            var parts = [
                part(box(0.32, 0.014, 0.22), ink, -0.03, 0.007, 0),
                part(cylinder(0.007, 1.05), metal, -0.13, 0.525, -0.06),
                part(box(0.19, 0.016, 0.022), metal, -0.04, 0.84, -0.03),
                part(box(0.19, 0.016, 0.022), metal, -0.04, 0.5, -0.03),
                part(cylinder(0.014, 0.62), glass, 0.05, 0.64, 0),
                part(try lathe([[0.0005, 0], [0.006, 0.075]], segments: 16), glass, 0.05, 0.2325, 0),
            ]
            let body = part(cylinder(0.007, 0.036), plastic, 0.05, 0.325, 0)
            body.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            parts.append(body)
            // 0–50 mL 눈금: 1 mL 간격, 5 mL마다 긴 눈금
            for mark in 0...50 {
                let major = mark % 5 == 0
                parts.append(part(box(major ? 0.013 : 0.006, 0.0017, 0.001), ink, 0.05 + (major ? 0.0035 : 0.007),
                                  y0 - Float(mark) / 50 * (y0 - y50), 0.0146))
            }
            return parts
        case "flask":
            return [part(try lathe([[0, 0], [0.068, 0], [0.072, 0.005], [0.071, 0.02], [0.022, 0.14],
                                [0.018, 0.15], [0.018, 0.195], [0.022, 0.2]]), glass)]
        case "balance":
            let display = part(box(0.16, 0.028, 0.04), ink, 0, 0.045, 0.125)
            display.orientation = simd_quatf(angle: -0.5, axis: [1, 0, 0])
            return [part(box(0.24, 0.05, 0.28), warm, 0, 0.025, 0), display,
                    part(cylinder(0.075, 0.006), metal, 0, 0.056, -0.02)]
        case "khp":
            return [part(cylinder(0.04, 0.08), white, 0, 0.04, 0), part(cylinder(0.0405, 0.034), warm, 0, 0.042, 0),
                    part(cylinder(0.042, 0.022), ink, 0, 0.091, 0)]
        case "naoh":
            return [part(cylinder(0.045, 0.15), plastic, 0, 0.075, 0),
                    part(try lathe([[0.045, 0], [0.02, 0.03]]), plastic, 0, 0.15, 0),
                    part(cylinder(0.018, 0.026), ink, 0, 0.193, 0)]
        case "ind":
            return [part(cylinder(0.02, 0.06), solid(0x6b4a33, rough: 0.3), 0, 0.03, 0),
                    part(cylinder(0.008, 0.03), ink, 0, 0.075, 0),
                    part(.generateSphere(radius: 0.011), ink, 0, 0.096, 0)]
        case "beaker":
            return [part(cylinder(0.045, 0.1), glass, 0, 0.05, 0),
                    part(cylinder(0.043, 0.026), clear(color(0xe4ecf1), opacity: 0.7), 0, 0.014, 0)]
        case "wash":
            let spout = part(cylinder(0.003, 0.08), ink, 0.028, 0.172, 0)
            spout.orientation = simd_quatf(angle: -0.9, axis: [0, 0, 1])
            return [part(try lathe([[0, 0], [0.038, 0], [0.035, 0.13], [0, 0.13]]), plastic),
                    part(cylinder(0.015, 0.02), ink, 0, 0.14, 0), spout]
        default:
            return []
        }
    }

    private func addLabel(_ item: BenchItem, to entity: Entity) {
        let font = MeshResource.Font(name: "AppleSDGothicNeo-SemiBold", size: 1) ?? .systemFont(ofSize: 1)
        let mesh = MeshResource.generateText(item.place!.label, extrusionDepth: 0.001, font: font)
        let scale: Float = 0.019
        let text = ModelEntity(mesh: mesh, materials: [Self.flat(0x37352f)])
        text.scale = .init(repeating: scale)
        text.position = [-mesh.bounds.center.x * scale, -mesh.bounds.center.y * scale, 0.001]
        let width = mesh.bounds.extents.x * scale + 0.03
        let pill = ModelEntity(mesh: .generatePlane(width: width, height: 0.04, cornerRadius: 0.02),
                               materials: [Self.flat(0xffffff)])
        let holder = Entity()
        holder.position = item.place!.labelOffset
        holder.components.set(BillboardComponent())
        holder.addChild(pill)
        holder.addChild(text)
        entity.addChild(holder)
        labels[item.id] = (pill, text)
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

        let burette = now.positions["burette"] ?? .zero
        for item in BenchItem.placed {
            guard let entity = items[item.id], let position = now.positions[item.id] else { continue }
            let onStand = item.id == "flask" && abs(position.x - (burette.x - 0.03)) < 0.16
                && abs(position.y - burette.y) < 0.11
            let place = SIMD3<Float>(position.x, onStand ? 0.014 : 0, position.y)
            if before?.positions[item.id] != position || item.id == "flask" {
                if animated, let before, before.arrangeMoves != now.arrangeMoves, now.dragging == nil {
                    entity.move(to: Transform(translation: place), relativeTo: nil, duration: 0.7,
                                timingFunction: .easeInOut)
                } else if entity.position != place {
                    entity.stopAllAnimations()
                    entity.position = place
                }
            }
            targets[item.id]?.isEnabled = now.showTargets
                && !BenchPlacement.isPlaced(position, target: item.place!.target)
            if before?.dragging != now.dragging {
                let active = now.dragging == item.id
                targets[item.id]?.model?.materials = [Self.flat(active ? 0x0075de : 0x615d59, opacity: active ? 1 : 0.55)]
            }
            if before?.selection != now.selection || before == nil {
                let selected = now.selection == item.id
                labels[item.id]?.pill.model?.materials = [Self.flat(selected ? 0x0075de : 0xffffff)]
                labels[item.id]?.text.model?.materials = [Self.flat(selected ? 0xffffff : 0x37352f)]
            }
        }

        if let id = now.selection, let item = BenchItem.find(id)?.place, let position = now.positions[id] {
            ring.isEnabled = true
            ring.scale = .init(repeating: item.footprint)
            ring.position = id == "burette" ? [position.x - 0.03, 0.015, position.y] : [position.x, 0.003, position.y]
        } else {
            ring.isEnabled = false
        }

        // 눈금 0 mL = y 0.92, 50 mL = y 0.40
        let top = Self.y0 - Float(now.readingCS) / 5000 * (Self.y0 - Self.y50)
        let height = max(0.001, top - Self.liquidFloor)
        liquid.scale = [1, height, 1]
        liquid.position = [0.05, Self.liquidFloor + height / 2, 0]

        if before == nil || before?.band != now.band {
            let rgba = now.band?.rgba
            let tint = rgba.map { SimpleMaterial.Color(red: $0.r, green: $0.g, blue: $0.b, alpha: 1) } ?? Self.color(0xffffff)
            flaskLiquid.model?.materials = [Self.clear(tint, opacity: Float(max(0.45, rgba?.a ?? 0.6)))]
        }

        if let before, before.drops != now.drops { playDrop(animated: animated) }
    }

    /// 방울이 떨어지고 꼭지가 잠깐 돌아갑니다. 동작 줄이기에서는 방울을 잠깐 보여 주기만 합니다.
    private func playDrop(animated: Bool) {
        dropRun += 1
        let run = dropRun
        drop.stopAllAnimations()
        drop.isEnabled = true
        drop.position = [0.05, animated ? 0.232 : 0.15, 0]
        cock.model?.materials = [Self.solid(0x0075de)]
        if animated {
            cock.orientation = simd_quatf(angle: 0.6, axis: [0, 1, 0])
            drop.move(to: Transform(translation: [0.05, 0.07, 0]), relativeTo: drop.parent, duration: 0.32,
                      timingFunction: .easeIn)
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(animated ? 320 : 200))
            guard let self, self.dropRun == run else { return }
            self.drop.isEnabled = false
            self.cock.orientation = .init(angle: 0, axis: [0, 1, 0])
            self.cock.model?.materials = [Self.ink]
        }
    }
}
