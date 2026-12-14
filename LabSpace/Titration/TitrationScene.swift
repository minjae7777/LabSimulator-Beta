import AppKit
import RealityKit

@MainActor
final class TitrationScene {
    static let benchID = "E56a"
    // App/Resources/Models 아래 같은 이름의 USDZ 복사본. 지지대와 뷰렛의 저작 원점을 공유합니다.
    enum Instrument: String, CaseIterable {
        case stand = "BuretteStand", burette = "Burette", flask = "Erlenmeyer250mL"
    }

    let root = Entity()
    let buretteLiquid: ModelEntity
    let flaskLiquid = ModelEntity()
    let drop: ModelEntity
    let nozzle: SIMD3<Float>
    let mouth: SIMD3<Float>
    let mark0: SIMD3<Float>
    let markFullY: Float
    let bottomY: Float
    private var dropTask: Task<Void, Never>?

    var camera: BenchCamera {
        let center = root.position + [0, 0.37, 0]
        return LabRoomGeometry.benchCamera(position: center + [0.35, 0.20, 1.55], target: center)
    }

    struct MissingNode: LocalizedError {
        let name: String
        var errorDescription: String? { "적정 기구에서 \(name) 노드를 찾지 못했습니다." }
    }

    init(bench: LabRoomLayout.Equipment) async throws {
        // bench_blender/bench_spec.json worktop. 앞쪽 가장자리에서 0.30 m 안쪽입니다.
        root.position = bench.boxCenter + [0, bench.boxSize.y / 2, bench.boxSize.z / 2 - 0.30]
        func model(_ instrument: Instrument) async throws -> Entity {
            try await Entity(named: instrument.rawValue, in: .main)
        }
        func node(_ name: String, in model: Entity) throws -> Entity {
            guard let found = model.findEntity(named: name) else { throw MissingNode(name: name) }
            return found
        }

        let stand = try await model(.stand)
        let burette = try await model(.burette)
        let flask = try await model(.flask)
        for entity in [stand, burette, flask] { root.addChild(entity) }
        // App/Simulator/LabBench3D.swift:60–112 — 저작 모델의 지지·눈금·액체 기준점.
        _ = try node("StandClamp", in: stand)
        for name in ["Stopcock", "Graduations"] { _ = try node(name, in: burette) }
        for name in ["GlassTube", "ValveHousing", "Nozzle"] {
            Self.applyGlass(to: try node(name, in: burette))
        }
        Self.applyGlass(to: try node("GlassBody", in: flask))
        nozzle = try node("NozzleTip", in: burette).position(relativeTo: root)
        let target = try node("DropPoint", in: flask)
        let originalMouth = target.position(relativeTo: root)
        flask.position += [nozzle.x - originalMouth.x, 0, nozzle.z - originalMouth.z]
        mouth = target.position(relativeTo: root)
        mark0 = try node("Mark0", in: burette).position(relativeTo: root)
        markFullY = try node("MarkFull", in: burette).position(relativeTo: root).y
        let edge = try node("LiquidEdge", in: burette).position(relativeTo: root)
        bottomY = edge.y
        let radius = simd_length(SIMD2(edge.x - mark0.x, edge.z - mark0.z)) * 0.97
        let material = Self.material(SampleBand.titrant)
        buretteLiquid = ModelEntity(mesh: .generateCylinder(height: 1, radius: radius), materials: [material])
        root.addChild(buretteLiquid)
        buretteLiquid.position = [mark0.x, bottomY, mark0.z]
        buretteLiquid.isEnabled = false
        let anchor = try node("FlaskLiquid", in: flask)
        anchor.addChild(flaskLiquid)
        // 저작 플라스크는 Z-up 자식 좌표를 씁니다. 액면 메시의 +Y를 상판 법선에 맞춥니다.
        flaskLiquid.orientation = Transform(matrix: anchor.transformMatrix(relativeTo: root)).rotation.inverse
        drop = ModelEntity(mesh: .generateSphere(radius: 0.0023), materials: [material])
        root.addChild(drop)
        drop.isEnabled = false
    }

    // App/Simulator/LabBench3D.swift:147–181. 플라스크 수위는 50 mm 범위의 시각 근사값입니다.
    func update(_ run: TitrationRun, dispense: Bool, reduceMotion: Bool) {
        let fraction = Float(run.readingCS) / Float(TitrationRun.capacityCS)
        let height = mark0.y + (markFullY - mark0.y) * fraction - bottomY
        buretteLiquid.scale.y = height
        buretteLiquid.position.y = bottomY + height / 2
        buretteLiquid.isEnabled = run.initialCS != nil

        let level = 0.35 * TitrationRun.waterML / 50 + 0.22 * run.volumeML / 50
        let h = 0.050 * Float(level)
        flaskLiquid.model = ModelComponent(mesh: Self.frustum(height: h, bottom: 0.036, top: 0.038 - 0.24 * h),
                                           materials: [Self.material(run.band.rgba)])
        stopDrop()
        guard dispense && !reduceMotion else { return }
        drop.position = nozzle
        drop.isEnabled = true
        drop.move(to: Transform(translation: mouth), relativeTo: root, duration: 0.3, timingFunction: .easeIn)
        dropTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { self?.drop.isEnabled = false }
        }
    }

    func stopDrop() {
        dropTask?.cancel()
        drop.stopAllAnimations()
        drop.isEnabled = false
    }

    private static func material(_ rgba: SIMD4<Float>) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: NSColor(srgbRed: CGFloat(rgba.x), green: CGFloat(rgba.y),
                                                 blue: CGFloat(rgba.z), alpha: 1))
        material.blending = .transparent(opacity: .init(floatLiteral: rgba.w))
        material.roughness = 0.1
        return material
    }

    // App/Simulator/LabBench3D.swift:278–292,308–314 — 유리가 안쪽 용액을 가리지 않게 합니다.
    private static func applyGlass(to entity: Entity) {
        var glass = material(SampleBand.glass)
        glass.roughness = 0.09
        glass.specular = 0.35
        glass.writesDepth = false
        glass.faceCulling = .back
        func apply(_ part: Entity) {
            if var model = part.components[ModelComponent.self] {
                model.materials = Array(repeating: glass, count: max(1, model.materials.count))
                part.components.set(model)
            }
            part.children.forEach(apply)
        }
        apply(entity)
    }

    // App/Simulator/LabBench3D.swift:347–382 frustum — 바닥과 액면을 포함하는 회전체.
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
}
