import ChemCore
import RealityKit
import SwiftUI
#if canImport(UIKit)
import UIKit
typealias BenchColor = UIColor
func benchColor(_ color: IndicatorColor) -> BenchColor {
    UIColor(red: color.red, green: color.green, blue: color.blue, alpha: color.opacity)
}
#else
import AppKit
typealias BenchColor = NSColor
func benchColor(_ color: IndicatorColor) -> BenchColor {
    NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.opacity)
}
#endif

func liquidFraction(volume: Double, capacity: Double) -> Double {
    guard capacity > 0 else { return 0 }
    return min(max(volume / capacity, 0), 1)
}

/// 실험대의 색 상태. 부피(총 적가량) → 색은 화면별 화학 모델이 정한다.
struct BenchLook: Equatable {
    /// 무색 용액을 보이게 하는 연한 기본색(물리 재질 전용).
    static let colorless = IndicatorColor(red: 0.0, green: 0.53, blue: 0.69, opacity: 0.16)
    var titrant = BenchLook.colorless
    var flask: IndicatorColor
    /// 방울이 떨어진 자리에 잠시 보이는 국소 색. nil이면 표시하지 않는다.
    var flash: IndicatorColor?
    var flashSeconds = 1.82
}

/// 실험대 3D 장면. 노드 참조만 보관하고, 매 프레임에는 위치·스케일·회전만 바꾼다.
@MainActor final class LabBenchScene {
    let root = Entity()
    private var stopcock = Entity()
    private var stopcockBase = simd_quatf()
    private var buretteLiquid = ModelEntity()
    private var flaskLiquid = Entity()
    private var drop = ModelEntity()
    private var disc = ModelEntity()
    private let marks = Entity()
    private var mark0Y: Float = 0.74, markFullY: Float = 0.34
    private var liquidBottomY: Float = 0.30, nozzleY: Float = 0.24
    private var liquidMesh: ModelEntity?
    private var liquidMM = -1
    private var flaskBaseY: Float = 0, liquidFullHeight: Float = 0.114
    private var detailedFlask = false
    private var marksCapacity = 0.0
    private var lastFlaskColor: IndicatorColor?
    private var lastDiscColor: IndicatorColor?
    private var lastTitrant: IndicatorColor?
    private var ready = false

    // 유리·용액 기본색은 3D 재질 전용 물리색이라 DesignTokens 대신 여기에 둔다.
    private static let colorless = BenchLook.colorless

    func load(capacity: Double, flaskURL: URL? = nil) async {
        let bench = await Self.load("Bench", needs: []) ?? Self.fallbackBench()
        if bench.findEntity(named: "Stand") == nil,
           let stand = await Self.load("BuretteStand", needs: ["StandClamp"]) {
            bench.findEntity(named: "FallbackStand")?.removeFromParent()
            bench.addChild(stand)
        }
        let detailedBurette = capacity == 25
            ? await Self.load("Burette", needs: ["Stopcock", "Mark0", "MarkFull", "LiquidEdge", "NozzleTip", "Graduations"])
            : nil
        let burette = detailedBurette ?? Self.fallbackBurette()
        let authoredFlask = await Self.load("Erlenmeyer250mL", needs: ["FlaskLiquid", "DropPoint"],
                                            glassParts: ["GlassBody"], remoteURL: flaskURL)
        let flask = authoredFlask ?? Self.fallbackFlask()
        for entity in [bench, burette, flask] {
            root.addChild(entity)
        }
        guard let stop = root.findEntity(named: "Stopcock"), let m0 = root.findEntity(named: "Mark0"),
              let mf = root.findEntity(named: "MarkFull"), let liquid = root.findEntity(named: "FlaskLiquid"),
              root.findEntity(named: "DropPoint") != nil else { return }
        stopcock = stop
        stopcockBase = stop.orientation
        stop.components.set(InputTargetComponent())
        stop.components.set(CollisionComponent(shapes: [.generateSphere(radius: 0.03)]))
        flaskLiquid = liquid
        mark0Y = m0.position(relativeTo: root).y
        markFullY = mf.position(relativeTo: root).y
        liquidMesh = liquid.findEntity(named: "LiquidMesh") as? ModelEntity
        flaskBaseY = liquid.position(relativeTo: root).y
        liquidFullHeight = max(liquid.visualBounds(relativeTo: root).extents.y, 0.01)
        if authoredFlask != nil {
            detailedFlask = true
            liquidFullHeight = 0.050
            let mesh = ModelEntity()
            liquid.addChild(mesh)
            liquidMesh = mesh
        }
        let axis = m0.position(relativeTo: root)
        let edge = burette.findEntity(named: "LiquidEdge")?.position(relativeTo: root)
        let nozzle = burette.findEntity(named: "NozzleTip")?.position(relativeTo: root)
        liquidBottomY = edge?.y ?? stop.position(relativeTo: root).y + 0.02
        nozzleY = nozzle?.y ?? stop.position(relativeTo: root).y - 0.04
        let liquidRadius = edge.map { abs($0.x - axis.x) * 0.97 } ?? 0.0105

        if detailedBurette != nil {
            marksCapacity = capacity
            for name in ["GlassTube", "Nozzle", "ValveHousing"] {
                if let part = burette.findEntity(named: name) {
                    Self.setMaterial(Self.glass(), on: part)
                }
            }
        }
        buretteLiquid = ModelEntity(mesh: .generateCylinder(height: 1, radius: liquidRadius),
                                    materials: [Self.liquidMaterial(Self.colorless)])
        buretteLiquid.position.x = axis.x
        buretteLiquid.position.z = axis.z
        let dropRadius: Float = detailedBurette == nil ? 0.004 : 0.0023
        drop = ModelEntity(mesh: .generateSphere(radius: dropRadius), materials: [Self.liquidMaterial(Self.colorless)])
        drop.position = [nozzle?.x ?? axis.x, nozzleY, nozzle?.z ?? axis.z]
        drop.isEnabled = false
        disc = ModelEntity(mesh: .generateCylinder(height: 0.001, radius: 0.025),
                           materials: [Self.liquidMaterial(Self.colorless)])
        disc.position.x = drop.position.x
        disc.position.z = drop.position.z
        disc.isEnabled = false
        marks.position = [axis.x, 0, axis.z]
        for part in [buretteLiquid, drop, disc, marks] as [Entity] { root.addChild(part) }

        let light = Entity()
        light.components.set(DirectionalLightComponent(color: .white, intensity: 2500, isRealWorldProxy: false))
        light.components.set(DirectionalLightComponent.Shadow(shadowProjection: .automatic(maximumDistance: 12), depthBias: 1))
        light.look(at: .zero, from: [0.6, 1.2, 0.9], relativeTo: nil)
        root.addChild(light)
        for entity in [bench, burette, flask] { entity.components.set(GroundingShadowComponent(castsShadow: true)) }
        ready = true
    }

    func update(flow: BuretteFlow, look: (Double) -> BenchLook, dropML: Double, capacity: Double,
                maximumFlow: Double, sampleML: Double, at time: Date) {
        guard ready else { return }
        if capacity != marksCapacity { buildMarks(capacity: capacity) }
        let volume = flow.volume(at: time, limit: capacity)
        let total = flow.totalVolume(at: time, capacity: capacity)
        let meniscus = mark0Y + (markFullY - mark0Y) * Float(liquidFraction(volume: volume, capacity: capacity))
        let length = max(meniscus - liquidBottomY, 0.0005)
        buretteLiquid.scale = [1, length, 1]
        buretteLiquid.position.y = liquidBottomY + length / 2

        let angle = maximumFlow > 0 ? Float(flow.rate / maximumFlow) * .pi / 3 : 0
        stopcock.orientation = stopcockBase * simd_quatf(angle: angle, axis: [0, 0, 1])

        let look = look(total)
        // shortcut: 수위는 연습용 근사치, 정량 판독이 필요할 때 플라스크 형상으로 보정.
        let level = Float(min(0.95, 0.35 * sampleML / 50 + 0.22 * min(total, 50) / 50))
        let height = liquidFullHeight * level
        if let liquidMesh {
            // 원뿔대 메시를 1 mm 단위로 양자화해 수위가 바뀔 때만 재생성한다.
            let mm = Int((height * 1000).rounded())
            if mm != liquidMM {
                liquidMM = mm
                let h = Float(mm) / 1000
                // shortcut: the detailed flask's lower section is treated as a tapered wall until its fill profile is calibrated.
                let bottom = detailedFlask ? 0.036 : Self.innerRadius(at: 0)
                let top = detailedFlask ? 0.038 - 0.24 * h : Self.innerRadius(at: h)
                let mesh = Self.frustum(height: h, bottom: bottom, top: top)
                let materials = liquidMesh.model?.materials ?? [Self.liquidMaterial(Self.colorless)]
                liquidMesh.model = ModelComponent(mesh: mesh, materials: materials)
            }
        } else {
            flaskLiquid.scale.y = level
        }
        let surface = flaskBaseY + height
        apply(look)

        let age = flow.dropAge(at: time, dropML: dropML, limit: capacity)
        drop.isEnabled = (0..<0.18).contains(age)
        if drop.isEnabled { drop.position.y = nozzleY + (surface - nozzleY) * Float(age / 0.18) }
        let flashEnd = 0.18 + look.flashSeconds
        let flash = look.flash.flatMap { (0.18...flashEnd).contains(age) ? $0 : nil }
        disc.isEnabled = flash != nil
        if let flash {
            disc.position.y = surface + 0.001
            disc.components.set(OpacityComponent(opacity: Float(0.5 * (flashEnd - age) / look.flashSeconds)))
            if flash != lastDiscColor {
                lastDiscColor = flash
                Self.setMaterial(Self.liquidMaterial(Self.opaque(flash)), on: disc)
            }
        }
    }

    /// 뷰렛·플라스크 용액 색. 값이 바뀔 때만 재질을 바꾼다.
    func apply(_ look: BenchLook) {
        guard ready else { return }
        if look.titrant != lastTitrant {
            lastTitrant = look.titrant
            Self.setMaterial(Self.liquidMaterial(look.titrant), on: buretteLiquid)
            Self.setMaterial(Self.liquidMaterial(Self.opaque(look.titrant)), on: drop)
        }
        if look.flask != lastFlaskColor {
            lastFlaskColor = look.flask
            Self.setMaterial(Self.liquidMaterial(Self.over(look.flask, Self.colorless)), on: flaskLiquid)
        }
    }

    // MARK: 눈금

    private func buildMarks(capacity: Double) {
        marksCapacity = capacity
        for child in Array(marks.children) { child.removeFromParent() }
        let line = MeshResource.generateBox(width: 1, height: 0.0008, depth: 0.001)
        let ink = SimpleMaterial(color: .darkGray, isMetallic: false)
        for tick in 0...Int(capacity) {
            let y = mark0Y + (markFullY - mark0Y) * Float(Double(tick) / capacity)
            let major = tick.isMultiple(of: 5)
            let width: Float = major ? 0.03 : 0.015
            let mark = ModelEntity(mesh: line, materials: [ink])
            mark.scale.x = width
            mark.position = [0.0125 + width / 2, y, 0.004]
            marks.addChild(mark)
            guard major else { continue }
            let text = ModelEntity(mesh: .generateText("\(tick)", extrusionDepth: 0.0005,
                                                       font: .systemFont(ofSize: 0.014)), materials: [ink])
            text.position = [0.0125 + width + 0.006, y - 0.006, 0.004]
            marks.addChild(text)
        }
    }

    // MARK: 재질

    private static func liquidMaterial(_ color: IndicatorColor) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: color.red, green: color.green, blue: color.blue)))
        material.roughness = 0.1
        material.blending = .transparent(opacity: .init(floatLiteral: Float(color.opacity)))
        return material
    }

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
        material.roughness = 0.09
        material.specular = .init(floatLiteral: 0.35)
        material.faceCulling = .back
        material.blending = .transparent(opacity: .init(floatLiteral: 0.07))
        // 반투명 유리가 깊이를 기록하면 안쪽 용액이 가려진다.
        material.writesDepth = false
        return material
    }

    private static func opaque(_ color: IndicatorColor) -> IndicatorColor {
        IndicatorColor(red: color.red, green: color.green, blue: color.blue)
    }

    private static func over(_ top: IndicatorColor, _ bottom: IndicatorColor) -> IndicatorColor {
        let alpha = top.opacity + bottom.opacity * (1 - top.opacity)
        guard alpha > 0 else { return top }
        func mix(_ a: Double, _ b: Double) -> Double { (a * top.opacity + b * bottom.opacity * (1 - top.opacity)) / alpha }
        return IndicatorColor(red: mix(top.red, bottom.red), green: mix(top.green, bottom.green),
                              blue: mix(top.blue, bottom.blue), opacity: alpha)
    }

    private static func setMaterial(_ material: PhysicallyBasedMaterial, on entity: Entity) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = Array(repeating: material, count: max(model.materials.count, 1))
            entity.components.set(model)
        }
        for child in entity.children { setMaterial(material, on: child) }
    }

    // MARK: 로드와 대체 도형

    static func load(_ name: String, needs: [String] = [], glassParts: [String] = [],
                     remoteURL: URL? = nil) async -> Entity? {
        let remote = remoteURL.flatMap { name == FlaskReleaseCache.modelID ? $0 : nil }
        let downloaded: Entity?
        if let remote {
            downloaded = try? await FlaskReleaseCache.loadModel(at: remote)
        } else {
            downloaded = nil
        }
        do {
            let entity: Entity
            if let downloaded { entity = downloaded }
            else { entity = try await Entity(named: name, in: .main) }
            guard needs.allSatisfy({ entity.findEntity(named: $0) != nil }) else { return nil }
            for name in glassParts {
                if let part = entity.findEntity(named: name) { setMaterial(glass(), on: part) }
            }
            return entity
        } catch {
            #if DEBUG
            print("LabBench3D: \(name) 로드 실패, 대체 도형 사용 (\(error.localizedDescription))")
            #endif
            return nil
        }
    }

    private static func part(_ name: String, _ mesh: MeshResource, _ material: some RealityKit.Material, at position: SIMD3<Float>) -> ModelEntity {
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.name = name
        entity.position = position
        return entity
    }

    private static func fallbackBench() -> Entity {
        let bench = Entity()
        bench.addChild(part("BenchTop", .generateBox(width: 1.1, height: 0.04, depth: 0.55),
                            solid(0.8, metallic: 0, roughness: 0.9), at: [0, -0.02, 0]))
        let metal = solid(0.6, metallic: 1, roughness: 0.35)
        let stand = Entity()
        stand.name = "FallbackStand"
        stand.addChild(part("StandBase", .generateBox(width: 0.3, height: 0.02, depth: 0.2), metal, at: [-0.08, 0.01, 0]))
        stand.addChild(part("StandRod", .generateCylinder(height: 0.85, radius: 0.006), metal, at: [-0.16, 0.435, 0]))
        stand.addChild(part("StandClamp", .generateBox(width: 0.17, height: 0.012, depth: 0.012), metal, at: [-0.08, 0.5, 0]))
        bench.addChild(stand)
        return bench
    }

    private static func fallbackBurette() -> Entity {
        let burette = Entity()
        let metal = solid(0.6, metallic: 1, roughness: 0.35)
        burette.addChild(part("Tube", .generateCylinder(height: 0.55, radius: 0.012), glass(), at: [0, 0.545, 0]))
        let stop = part("Stopcock", .generateBox(width: 0.05, height: 0.012, depth: 0.012), metal, at: [0, 0.28, 0])
        burette.addChild(stop)
        burette.addChild(part("Tip", .generateCylinder(height: 0.04, radius: 0.004), glass(), at: [0, 0.24, 0]))
        for (name, y) in [("Mark0", Float(0.74)), ("MarkFull", Float(0.34))] {
            let mark = Entity()
            mark.name = name
            mark.position = [0, y, 0]
            burette.addChild(mark)
        }
        return burette
    }

    /// 대체 플라스크 몸체(바닥 반지름 0.07, 높이 0.12, 목 반지름 0.016)의 내벽 반지름. 액체 바닥은 y=0.003.
    private static func innerRadius(at height: Float) -> Float {
        0.07 - 0.054 * (height + 0.003) / 0.12 - 0.002
    }

    /// 위·아래 원판을 포함한 원뿔대. 바닥이 y=0, 위가 y=height.
    static func frustum(height: Float, bottom: Float, top: Float, segments: Int = 48) -> MeshResource {
        let height = max(height, 0.001)
        var positions = [SIMD3<Float>](), normals = [SIMD3<Float>](), indices = [UInt32]()
        let slope = (bottom - top) / height
        for i in 0...segments {
            let angle = Float(i) / Float(segments) * 2 * .pi
            let c = cos(angle), s = sin(angle)
            let normal = simd_normalize(SIMD3<Float>(c, slope, s))
            positions += [[bottom * c, 0, bottom * s], [top * c, height, top * s]]
            normals += [normal, normal]
        }
        for i in 0..<segments {
            let b = UInt32(i * 2)
            indices += [b, b + 1, b + 2, b + 1, b + 3, b + 2]
        }
        for (y, radius, up) in [(Float(0), bottom, false), (height, top, true)] {
            let center = UInt32(positions.count)
            positions.append([0, y, 0])
            normals.append([0, up ? 1 : -1, 0])
            for i in 0...segments {
                let angle = Float(i) / Float(segments) * 2 * .pi
                positions.append([radius * cos(angle), y, radius * sin(angle)])
                normals.append([0, up ? 1 : -1, 0])
            }
            for i in 0..<UInt32(segments) {
                indices += up ? [center, center + i + 2, center + i + 1] : [center, center + i + 1, center + i + 2]
            }
        }
        var descriptor = MeshDescriptor(name: "frustum")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [descriptor])) ?? .generateBox(size: 0.01)
    }

    private static func fallbackFlask() -> Entity {
        let flask = Entity()
        flask.addChild(part("FlaskBody", frustum(height: 0.12, bottom: 0.07, top: 0.016), glass(), at: [0, 0, 0]))
        flask.addChild(part("FlaskNeck", .generateCylinder(height: 0.05, radius: 0.016), glass(), at: [0, 0.145, 0]))
        // FlaskLiquid: 바닥 피벗. 자식 메시를 절반 높이만큼 올려 두어 Y 스케일이 바닥 기준이 된다.
        let liquid = Entity()
        liquid.name = "FlaskLiquid"
        liquid.position.y = 0.003
        liquid.addChild(part("LiquidMesh", frustum(height: 0.114, bottom: innerRadius(at: 0), top: innerRadius(at: 0.114)),
                             liquidMaterial(colorless), at: .zero))
        flask.addChild(liquid)
        let dropPoint = Entity()
        dropPoint.name = "DropPoint"
        dropPoint.position.y = 0.17
        flask.addChild(dropPoint)
        return flask
    }
}

/// 실험대 RealityView. 꼭지 드래그와 카메라 궤도 조작을 담당한다.
struct LabBench3D: View {
    let flaskURL: URL?
    let sampleML: Double
    let time: Date
    let flow: BuretteFlow
    let look: (Double) -> BenchLook
    let dropML: Double
    let capacity: Double
    let maximumFlow: Double
    let active: Bool
    let setRate: (Double) -> Void

    // 기본 가상 카메라는 원점을 보므로 관심 중심(y≈0.45)을 원점에 두고 키운다. x는 오른쪽 확대 렌즈를 피해 왼쪽으로.
    private static let sceneScale: Float = 2.3
    private static let sceneOffsetX: Float = -0.3
    @State private var benchScene: LabBenchScene?
    @State private var dragStart: Double?

    var body: some View {
        RealityView { content in
            let scene = LabBenchScene()
            await scene.load(capacity: capacity, flaskURL: flaskURL)
            scene.update(flow: flow, look: look, dropML: dropML, capacity: capacity, maximumFlow: maximumFlow, sampleML: sampleML, at: time)
            // 기본 카메라 앞에 장면 루트를 두어 시점을 맞춘다.
            scene.root.scale = [Self.sceneScale, Self.sceneScale, Self.sceneScale]
            scene.root.position = [Self.sceneOffsetX, -0.43 * Self.sceneScale, 0]
            content.add(scene.root)
            benchScene = scene
        } update: { _ in
            benchScene?.update(flow: flow, look: look, dropML: dropML, capacity: capacity, maximumFlow: maximumFlow, sampleML: sampleML, at: time)
        }
        .realityViewCameraControls(dragStart == nil ? .orbit : .none)
        .gesture(DragGesture()
            .targetedToEntity(where: .has(InputTargetComponent.self))
            .onChanged { drag in
                guard active, maximumFlow > 0 else { return }
                let start = dragStart ?? flow.rate / maximumFlow * .pi / 3
                dragStart = start
                let angle = start + atan2(drag.translation.width, 34)
                setRate(min(max(angle / (.pi / 3), 0), 1) * maximumFlow)
            }
            .onEnded { _ in
                dragStart = nil
                setRate(0)
            })
        .accessibilityHidden(true)
    }
}
