import Foundation
import RealityKit
import Testing
import simd
@testable import LabSpace

@MainActor
struct LabSpaceModelTests {
    private func load(_ name: String) async throws -> (Entity, Duration) {
        let clock = ContinuousClock()
        var model: Entity?
        let elapsed = try await clock.measure { model = try await Entity(named: name, in: .main) }
        return (try #require(model, "\(name)"), elapsed)
    }

    @Test func layoutDecodes() throws {
        let layout = try LabRoomLayout.load()
        let placed = layout.equipment.filter { $0.model != nil }
        #expect(layout.equipment.count == 59)
        #expect(placed.count == 10)
        #expect(layout.equipment.count - placed.count == 49)
        #expect(Set(layout.equipment.map(\.id)).count == layout.equipment.count)
        #expect(layout.models.count == 8)
        #expect(layout.roomModels.count == 2)
        #expect(layout.cameras.count == 3)
    }

    @Test func equipmentModelsMatchEnvelopeAndNodes() async throws {
        let layout = try LabRoomLayout.load()
        for (name, spec) in layout.models.sorted(by: { $0.key < $1.key }) {
            let (model, elapsed) = try await load(name)
            for node in spec.requiredNodes {
                #expect(model.findEntity(named: node) != nil, "\(name)/\(node)")
            }
            let bounds = model.visualBounds(relativeTo: nil)
            print("LabSpace \(name) load time: \(elapsed) bounds min=\(bounds.min) max=\(bounds.max) extents=\(bounds.extents) envelope=\(spec.envelopeSize)")
            #expect(abs(bounds.extents.x - spec.envelopeSize.x) <= 0.01, "\(name) width")
            #expect(abs(bounds.extents.y - spec.envelopeSize.y) <= 0.01, "\(name) height")
            #expect(abs(bounds.extents.z - spec.envelopeSize.z) <= 0.01, "\(name) depth")
        }
    }

    @Test func roomModelsLoad() async throws {
        for name in try LabRoomLayout.load().roomModels {
            let (model, elapsed) = try await load(name)
            let bounds = model.visualBounds(relativeTo: nil)
            print("LabSpace \(name) load time: \(elapsed) bounds min=\(bounds.min) max=\(bounds.max) extents=\(bounds.extents)")
            #expect(bounds.extents.x > 0 && bounds.extents.y > 0 && bounds.extents.z > 0, "Empty model: \(name)")
        }
    }

    /// RealityKit이 오목 다각형을 스스로 삼각분할하면 개구부를 메웁니다(USDZ는 삼각형으로 내보내야 합니다).
    /// 처음 위치에서 -Z로 보면 벽 W_ext_S가 아니라 D1 개구부 안의 문짝과 그 관찰창이 먼저 보여야 합니다.
    @Test func shellOpeningsStayOpen() async throws {
        let (shell, _) = try await load("LabRoomShell")
        let eye = LabWalker(spawn: try LabRoomLayout.load().walk.spawn).eye
        let door = try #require(firstHit(shell, from: eye + [-0.15, 0, 0]))
        #expect(door.name == "D1_leaf_1" && abs(door.z - 0.125) <= 0.001, "\(door)")
        let window = try #require(firstHit(shell, from: eye + [-0.375, -0.15, 0]))
        #expect(window.name == "D1_leaf_1_vision" && abs(window.z - 0.105) <= 0.001, "\(window)")
    }

    /// origin에서 -Z로 쏜 광선이 처음 만나는 메시의 엔티티 이름과 z.
    private func firstHit(_ root: Entity, from origin: SIMD3<Float>) -> (name: String, z: Float)? {
        var hit: (name: String, z: Float)?
        var queue = [root]
        while let entity = queue.popLast() {
            queue.append(contentsOf: entity.children)
            guard let contents = entity.components[ModelComponent.self]?.mesh.contents else { continue }
            for instance in contents.instances {
                guard let model = contents.models[instance.model] else { continue }
                let matrix = entity.transformMatrix(relativeTo: nil) * instance.transform
                for part in model.parts {
                    let points = part.positions.elements.map { matrix * SIMD4<Float>($0, 1) }
                    let indices = part.triangleIndices?.elements ?? []
                    for i in stride(from: 0, to: indices.count, by: 3) {
                        let a = points[Int(indices[i])], b = points[Int(indices[i + 1])], c = points[Int(indices[i + 2])]
                        let area = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
                        guard abs(area) > 1e-9 else { continue }
                        let u = ((b.y - c.y) * (origin.x - c.x) + (c.x - b.x) * (origin.y - c.y)) / area
                        let v = ((c.y - a.y) * (origin.x - c.x) + (a.x - c.x) * (origin.y - c.y)) / area
                        guard u >= 0, v >= 0, u + v <= 1 else { continue }
                        let z = u * a.z + v * b.z + (1 - u - v) * c.z
                        if z < origin.z, z > hit?.z ?? -.infinity { hit = (entity.name, z) }
                    }
                }
            }
        }
        return hit
    }

    @Test func placedEquipmentLandsInItsBox() async throws {
        for item in try LabRoomLayout.load().equipment {
            guard let name = item.model else { continue }
            let (model, _) = try await load(name)
            let placed = model.clone(recursive: true)
            placed.position = item.origin
            placed.orientation = simd_quatf(angle: Float(item.yawDegrees) * .pi / 180, axis: [0, 1, 0])
            let bounds = placed.visualBounds(relativeTo: nil)
            let center = (bounds.min + bounds.max) / 2
            let dx = center.x - item.boxCenter.x
            let dz = center.z - item.boxCenter.z
            print("LabSpace placed \(item.id) \(name) yaw=\(item.yawDegrees) bounds min=\(bounds.min) max=\(bounds.max) boxCenter=\(item.boxCenter) dx=\(dx) dz=\(dz) minY=\(bounds.min.y)")
            #expect(abs(dx) <= 0.05, "\(item.id) \(name) x center")
            #expect(abs(dz) <= 0.05, "\(item.id) \(name) z center")
            #expect(abs(bounds.min.y) <= 0.01, "\(item.id) \(name) floor")
        }
    }

    /// 실모델에 ±90° 장비가 없어, FumeHood를 가상 박스에 rot +90/−90으로 배치해 규칙을 검증한다.
    /// labroom_spec.json model_3d.placement_rule: "장비 모델 원점 = 정면 왼쪽 바닥 모서리, 정면 -Y. 인스턴스 위치 =
    /// rot 0: (x0,y0,z0) / 180: (x1,y1,z0) / 90: (x1,y0,z0) / -90: (x0,y1,z0), Z 회전 = rot 도. (x0,y0,z0)=box_min, (x1,y1)=box_max".
    /// 좌표 변환 Blender(x,y,z) -> RealityKit(x, z, -y). Blender Z 회전 θ(반시계) = RealityKit +Y 회전 θ:
    /// RK +Y 회전 θ는 (X,Z) -> (X cosθ + Z sinθ, -X sinθ + Z cosθ), Blender (x,y) -> (x cosθ - y sinθ, x sinθ + y cosθ)에
    /// X=x, Z=-y를 넣으면 같은 식이 된다.
    /// θ=+90: (X,Z) -> (Z, -X)  =>  월드 X ∈ origin.x + [lb.min.z, lb.max.z], 월드 Z ∈ origin.z + [-lb.max.x, -lb.min.x]
    /// θ=-90: (X,Z) -> (-Z, X)  =>  월드 X ∈ origin.x + [-lb.max.z, -lb.min.z], 월드 Z ∈ origin.z + [lb.min.x, lb.max.x]
    /// ±90이면 박스의 X폭 = 모델 깊이(D), 박스의 Y깊이 = 모델 폭(W). 박스는 Blender box_min=(2,3), 크기 D x W.
    @Test func rotatedEquipmentLandsInSyntheticBox() async throws {
        let hood = try LabRoomLayout.load().equipment.first { $0.model == "FumeHood" }
        let item = try #require(hood)
        let (model, _) = try await load("FumeHood")
        let lb = model.visualBounds(relativeTo: nil)
        let width = item.boxSize.x, depth = item.boxSize.z
        let boxMin = SIMD2<Float>(2, 3)
        let boxMax = boxMin + SIMD2<Float>(depth, width)
        let boxCenter = (boxMin + boxMax) / 2
        // (rot, Blender 원점 (x, y)) = 규칙 표의 ±90 행.
        let cases: [(Int, SIMD2<Float>)] = [(90, [boxMax.x, boxMin.y]), (-90, [boxMin.x, boxMax.y])]
        for (rot, base) in cases {
            let placed = model.clone(recursive: true)
            placed.position = [base.x, 0, -base.y]
            placed.orientation = simd_quatf(angle: Float(rot) * .pi / 180, axis: [0, 1, 0])
            let b = placed.visualBounds(relativeTo: nil)
            let center = (b.min + b.max) / 2
            let dx = center.x - boxCenter.x
            let dz = center.z - (-boxCenter.y)
            let xr: ClosedRange<Float> = rot == 90 ? (lb.min.z...lb.max.z) : (-lb.max.z ... -lb.min.z)
            let zr: ClosedRange<Float> = rot == 90 ? (-lb.max.x ... -lb.min.x) : (lb.min.x...lb.max.x)
            let expMin = SIMD3<Float>(base.x + xr.lowerBound, 0, -base.y + zr.lowerBound)
            let expMax = SIMD3<Float>(base.x + xr.upperBound, lb.max.y, -base.y + zr.upperBound)
            print("LabSpace rot\(rot) FumeHood localBounds min=\(lb.min) max=\(lb.max) box(blender) min=\(boxMin) max=\(boxMax) boxCenterRK=(\(boxCenter.x), \(-boxCenter.y)) world min=\(b.min) max=\(b.max) expected min=\(expMin) max=\(expMax) dx=\(dx) dz=\(dz) minY=\(b.min.y)")
            #expect(abs(dx) <= 0.05, "rot \(rot) x center")
            #expect(abs(dz) <= 0.05, "rot \(rot) z center")
            #expect(abs(b.min.y) <= 0.01, "rot \(rot) floor")
            #expect(simd_length(b.min - expMin) <= 0.01 && simd_length(b.max - expMax) <= 0.01, "rot \(rot) analytic bounds")
        }
    }
}
