import Foundation
import RealityKit
import Testing
import simd
@testable import LabSpace

struct LabRoomGeometryTests {
    private func box(_ id: String, center: SIMD3<Float>, size: SIMD3<Float>) -> LabRoomLayout.Equipment {
        .init(id: id, name: id, room: "main", mount: "floor", model: nil, origin: center,
              yawDegrees: 0, boxCenter: center, boxSize: size)
    }

    @Test func roomsDecode() throws {
        let layout = try LabRoomLayout.load()
        #expect(layout.rooms.map(\.id) == ["main", "ante", "anal"])
        #expect(layout.rooms.map(\.name) == ["주 실험실", "전실", "기기분석실"])
        for (room, height) in zip(layout.rooms, [3.3, 2.7, 2.7] as [Float]) {
            #expect(abs(room.ceilingHeight - height) <= 0.001, "\(room.id)")
        }
        #expect(layout.roomName("anal") == "기기분석실")
        #expect(layout.roomName("none") == nil)
        let ids = Set(layout.rooms.map(\.id))
        #expect(layout.equipment.allSatisfy { ids.contains($0.room) })
    }

    @MainActor
    @Test func cameraConversionReproducesPosition() throws {
        let layout = try LabRoomLayout.load()
        #expect(layout.cameras.count == 3)
        for c in layout.cameras {
            let camera = LabRoomGeometry.benchCamera(position: c.position, target: c.target)
            print("LabRoomGeometry \(c.name): phi \(camera.phi) radius \(camera.radius) target.y \(camera.target.y) (원본 target.y \(c.target.y), polarMax=\(BenchCamera.polar.upperBound))")
            #expect(abs(camera.target.x - c.target.x) <= 0.001 && abs(camera.target.z - c.target.z) <= 0.001, "\(c.name)")
            #expect(simd_length(camera.position - c.position) <= 0.001, "\(c.name)")
            #expect(BenchCamera.polar.contains(camera.phi), "\(c.name) phi=\(camera.phi)")
            // 첫 드래그(orbit)가 눈 위치를 튀게 하지 않아야 합니다.
            var dragged = camera
            dragged.orbit(dx: 0, dy: 0)
            #expect(simd_length(dragged.position - c.position) <= 0.001, "\(c.name) orbit 후 이동 \(simd_length(dragged.position - c.position)) m")
        }
    }

    @Test func intersectHitsMissesAndHandlesParallel() {
        let center: SIMD3<Float> = [0, 1, 5], size: SIMD3<Float> = [2, 2, 2]
        // 정면 +Z: 박스 앞면 z=4까지 4m.
        let hit = LabRoomGeometry.intersect(origin: [0, 1, 0], direction: [0, 0, 1], center: center, size: size)
        #expect(hit == 4)
        // 박스 뒤쪽으로 쏜 광선, 옆으로 빗나간 광선.
        #expect(LabRoomGeometry.intersect(origin: [0, 1, 0], direction: [0, 0, -1], center: center, size: size) == nil)
        #expect(LabRoomGeometry.intersect(origin: [3, 1, 0], direction: [0, 0, 1], center: center, size: size) == nil)
        // 축 평행(x, y 성분 0)이면서 slab 밖이면 NaN 없이 nil, 안이면 통과.
        let outside = LabRoomGeometry.intersect(origin: [0, 3, 0], direction: [0, 0, 1], center: center, size: size)
        #expect(outside == nil)
        let inside = LabRoomGeometry.intersect(origin: [0.5, 1.5, 0], direction: [0, 0, 1], center: center, size: size)
        #expect(inside == 4)
        // 박스 안에서 시작하면 0.
        #expect(LabRoomGeometry.intersect(origin: center, direction: [0, 0, 1], center: center, size: size) == 0)
    }

    @Test func pickChoosesNearest() throws {
        let near = box("near", center: [0, 1, 5], size: [2, 2, 2])
        let far = box("far", center: [0, 1, 9], size: [2, 2, 2])
        let side = box("side", center: [10, 1, 5], size: [2, 2, 2])
        #expect(LabRoomGeometry.pick(origin: [0, 1, 0], direction: [0, 0, 1], equipment: [far, side, near])?.id == "near")
        #expect(LabRoomGeometry.pick(origin: [0, 1, 0], direction: [0, 1, 0], equipment: [far, near, side]) == nil)
        // 실제 배치: 장비 boxCenter를 향한 광선은 어떤 장비든 맞춘다(겹치면 더 가까운 쪽).
        let layout = try LabRoomLayout.load()
        let eye: SIMD3<Float> = [0, 1.6, 0]
        for e in layout.equipment {
            let direction = simd_normalize(e.boxCenter - eye)
            let picked = try #require(LabRoomGeometry.pick(origin: eye, direction: direction, equipment: layout.equipment), "\(e.id)")
            let tPicked = try #require(LabRoomGeometry.intersect(origin: eye, direction: direction, center: picked.boxCenter, size: picked.boxSize))
            let tE = try #require(LabRoomGeometry.intersect(origin: eye, direction: direction, center: e.boxCenter, size: e.boxSize))
            #expect(tPicked <= tE, "\(e.id)")
        }
    }

    @Test func wallsDecode() throws {
        let layout = try LabRoomLayout.load()
        #expect(layout.walls.count == 7)
        let exterior = layout.walls.filter { $0.kind == "exterior" }
        #expect(exterior.count == 4)
        #expect(exterior.allSatisfy { $0.axis != nil && $0.outerFace != nil && $0.outerSide != nil })
        #expect(layout.walls.filter { $0.kind != "exterior" }.allSatisfy { $0.axis == nil })
        #expect(layout.walls.first { $0.id == "W_ext_S" }?.doors == ["D1", "D5"])
        #expect(layout.walls.flatMap(\.doors).sorted() == ["D1", "D2", "D3", "D4", "D5"])
    }

    @Test func hiddenExteriorWallsFollowCamera() throws {
        let layout = try LabRoomLayout.load()
        let walls = layout.walls
        #expect(LabRoomGeometry.hiddenExteriorWalls(camera: [-4, 14, 12], walls: walls) == ["W_ext_S", "W_ext_W"])
        #expect(LabRoomGeometry.hiddenExteriorWalls(camera: [5, 1.6, -15], walls: walls) == ["W_ext_N"])
        for name in ["CAM_main_eye", "CAM_anal_eye"] {
            let camera = try #require(layout.cameras.first { $0.name == name })
            #expect(LabRoomGeometry.hiddenExteriorWalls(camera: camera.position, walls: walls).isEmpty, "\(name)")
        }
    }

    /// 벽 id·문짝 접두어 이름이 실제 셸 USDZ에서 발견되는지(숨김이 아무것도 안 숨기는 일이 없도록).
    @MainActor
    @Test func shellEntityNamesMatchWalls() async throws {
        let layout = try LabRoomLayout.load()
        let shell = try await Entity(named: "LabRoomShell", in: .main)
        var names: [String] = []
        func visit(_ entity: Entity) { names.append(entity.name); entity.children.forEach(visit) }
        visit(shell)
        for wall in layout.walls where wall.kind == "exterior" {
            let found = names.filter { $0 == wall.id }.count
            print("LabRoomShell \(wall.id): 벽 엔티티 \(found)개")
            #expect(found >= 1, "\(wall.id)")
        }
        let south = try #require(layout.walls.first { $0.id == "W_ext_S" })
        for door in south.doors {
            let found = names.filter { $0.hasPrefix("\(door)_leaf") }.count
            print("LabRoomShell \(door)_leaf*: \(found)개 (전체 엔티티 \(names.count))")
            #expect(found >= 1, "\(door)_leaf")
        }
    }
}
