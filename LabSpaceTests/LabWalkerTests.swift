import Foundation
import RealityKit
import Testing
import simd
@testable import LabSpace

struct LabWalkerTests {
    private func expect(_ rect: LabRoomLayout.FloorRect, _ min: SIMD2<Float>, _ max: SIMD2<Float>,
                        _ comment: Comment) {
        #expect(simd_distance(rect.min, min) <= 0.001 && simd_distance(rect.max, max) <= 0.001,
                "\(comment): \(rect.min)...\(rect.max)")
    }

    @Test func walkDataMatchesExpectedValues() throws {
        let layout = try LabRoomLayout.load()

        let south = try #require(layout.walls.first { $0.id == "W_ext_S" })
        try #require(south.solids.count == 3)
        for (solid, x) in zip(south.solids, [[-0.2, 0.6], [1.6, 17.4], [18.9, 22.0]] as [SIMD2<Float>]) {
            expect(solid, [x[0], 0], [x[1], 0.2], "W_ext_S")
        }

        let entrance = try #require(layout.doors.first { $0.id == "D1" })
        try #require(entrance.leaves.count == 2)
        expect(entrance.leaves[0].closedRect, [17.4, 0], [18.15, 0.2], "D1 1")
        expect(entrance.leaves[1].closedRect, [18.15, 0], [18.9, 0.2], "D1 2")

        expect(layout.walk.bounds, [-0.2, -9.8], [22.0, 2.6], "bounds")
        #expect(simd_distance(layout.walk.spawn.position, [18.15, 1.4]) <= 0.001)
        #expect(simd_distance(layout.walk.spawn.facing, [0, -1]) <= 0.001)
    }

    @Test func roomAndCorridorFloorsMatchSpecification() throws {
        let layout = try LabRoomLayout.load()
        let floors = Dictionary(uniqueKeysWithValues: layout.rooms.map { ($0.id, $0.floor) })
        expect(try #require(floors["main"]), [0, -9.6], [14.4, 0], "주 실험실")
        expect(try #require(floors["ante"]), [14.6, -4.7], [21.8, 0], "전실")
        expect(try #require(floors["anal"]), [14.6, -9.6], [21.8, -4.9], "기기분석실")
        expect(layout.walk.corridor, [-0.2, 0.2], [22, 2.6], "복도")
    }

    @Test func wallSolidsAndOpeningsFillEachWall() throws {
        let layout = try LabRoomLayout.load()
        for wall in layout.walls {
            let along = wall.boxSize.x > wall.boxSize.z ? 0 : 1
            let doors = layout.doors.filter { wall.doors.contains($0.id) }
            #expect(doors.count == wall.doors.count, "\(wall.id)")
            let rects = wall.solids + doors.flatMap { $0.leaves.map(\.closedRect) }
            let total = rects.reduce(Float(0)) { $0 + $1.max[along] - $1.min[along] }
            #expect(abs(total - wall.boxSize[along * 2]) <= 0.001, "\(wall.id) \(total)")
        }
    }

    @Test func spawnIsInsideBoundsAndClear() throws {
        let layout = try LabRoomLayout.load()
        let spawn = layout.walk.spawn.position, bounds = layout.walk.bounds
        let radius = LabWalker.radius
        #expect(radius == 0.25)
        #expect(all(spawn .>= bounds.min + radius) && all(spawn .<= bounds.max - radius))
        let obstacles = LabWalker.obstacles(in: layout, openParts: [])
        #expect(!LabWalker.collides(spawn, obstacles: obstacles, bounds: bounds))
        // 벽 조각 12 + 문짝 7 + 바닥 26 · 이동식 1 · 벽 6 (상판 장비 제외). 열린 문짝은 빠집니다.
        #expect(obstacles.count == 52)
        #expect(LabWalker.obstacles(in: layout, openParts: ["room/D1_hinge_1"]).count == 51)
    }

    // MARK: - 보행 로직

    private let field = LabRoomLayout.FloorRect(min: [-100, -100], max: [100, 100])

    private func walk(_ walker: inout LabWalker, _ input: LabInput, seconds: Float,
                      obstacles: [LabRoomLayout.FloorRect] = [], bounds: LabRoomLayout.FloorRect? = nil) {
        for _ in 0..<Int((seconds * 60).rounded()) {
            walker.step(input, dt: 1 / 60, obstacles: obstacles, bounds: bounds ?? field)
        }
    }

    @Test func speedReachesAndStopsWithinLimit() {
        let forward = LabInput(move: [0, 1])
        var walker = LabWalker(position: .zero)
        walker.step(forward, dt: 1 / 60, obstacles: [], bounds: field)
        #expect(simd_length(walker.velocity) <= 2.2 / 0.15 / 60 + 0.001)
        walk(&walker, forward, seconds: 8.0 / 60)
        #expect(abs(simd_length(walker.velocity) - 1.4) <= 0.001)
        let before = walker.position
        walk(&walker, forward, seconds: 1)
        #expect(abs(simd_distance(walker.position, before) - 1.4) <= 0.001)
        walk(&walker, LabInput(), seconds: 0.15)
        #expect(simd_length(walker.velocity) == 0)

        var fast = LabWalker(position: .zero)
        walk(&fast, LabInput(move: [0, 1], isFast: true), seconds: 0.15)
        #expect(abs(simd_length(fast.velocity) - 2.2) <= 0.001)
        walk(&fast, LabInput(), seconds: 0.15)
        #expect(simd_length(fast.velocity) <= 0.001)

        var diagonal = LabWalker(position: .zero)
        for _ in 0..<60 {
            diagonal.step(LabInput(move: [1, 1]), dt: 1 / 60, obstacles: [], bounds: field)
            #expect(simd_length(diagonal.velocity) <= 1.4 + 0.001)
        }
        #expect(abs(simd_length(diagonal.velocity) - 1.4) <= 0.001)

        // 긴 프레임은 0.05초로 자릅니다.
        walk(&fast, LabInput(move: [0, 1], isFast: true), seconds: 1)
        let start = fast.position
        fast.step(LabInput(move: [0, 1], isFast: true), dt: 1, obstacles: [], bounds: field)
        #expect(abs(simd_distance(fast.position, start) - 0.11) <= 0.001)
    }

    @Test func movementFollowsYaw() {
        var walker = LabWalker(position: .zero)
        walk(&walker, LabInput(move: [0, 1]), seconds: 1)
        #expect(walker.position.y < -1 && abs(walker.position.x) <= 0.001)
        walker = LabWalker(position: .zero)
        walk(&walker, LabInput(move: [1, 0]), seconds: 1)
        #expect(walker.position.x > 1 && abs(walker.position.y) <= 0.001)
        walker = LabWalker(position: .zero, yaw: .pi / 2)
        walk(&walker, LabInput(move: [0, 1]), seconds: 1)
        #expect(walker.position.x > 1 && abs(walker.position.y) <= 0.001)
    }

    @Test func rotationDirectionAmountLimitAndWrap() {
        var walker = LabWalker(position: .zero)
        // 오른쪽·위로 끌기(화면 좌표에서 위는 -y).
        walker.step(LabInput(drag: [10, -5]), dt: 1 / 60, obstacles: [], bounds: field)
        #expect(abs(walker.yaw - 0.04) <= 0.0001 && abs(walker.pitch - 0.02) <= 0.0001)
        #expect(walker.lookDirection.x > 0 && walker.lookDirection.y > 0 && walker.lookDirection.z < 0)

        walker = LabWalker(position: .zero)
        walk(&walker, LabInput(turn: [1, 0]), seconds: 0.5)
        #expect(abs(walker.yaw - .pi / 4) <= 0.001)
        walk(&walker, LabInput(turn: [0, 1]), seconds: 0.5)
        #expect(abs(walker.pitch - .pi / 6) <= 0.001)
        walk(&walker, LabInput(turn: [-1, -1]), seconds: 0.5)
        #expect(abs(walker.yaw) <= 0.001 && abs(walker.pitch) <= 0.001)

        let limit: Float = 80 * .pi / 180
        walker.step(LabInput(drag: [0, -10000]), dt: 1 / 60, obstacles: [], bounds: field)
        #expect(abs(walker.pitch - limit) <= 0.0001)
        walker.step(LabInput(drag: [0, 10000]), dt: 1 / 60, obstacles: [], bounds: field)
        #expect(abs(walker.pitch + limit) <= 0.0001)

        walker = LabWalker(position: .zero, yaw: 3.1)
        walker.step(LabInput(drag: [100, 0]), dt: 1 / 60, obstacles: [], bounds: field)
        #expect(abs(walker.yaw - (3.5 - 2 * .pi)) <= 0.0001)
        walker.step(LabInput(drag: [-100, 0]), dt: 1 / 60, obstacles: [], bounds: field)
        #expect(abs(walker.yaw - 3.1) <= 0.0001)
    }

    @Test func wallStopsAndSlides() {
        let wall = [LabRoomLayout.FloorRect(min: [-50, -2.2], max: [50, -2])]
        var walker = LabWalker(position: .zero)
        walk(&walker, LabInput(move: [0, 1]), seconds: 3, obstacles: wall)
        #expect(abs(walker.position.y - -1.75) <= 0.001 && abs(walker.position.x) <= 0.001)

        walker = LabWalker(position: .zero, yaw: .pi / 4)
        for _ in 0..<240 {
            walker.step(LabInput(move: [0, 1]), dt: 1 / 60, obstacles: wall, bounds: field)
            #expect(walker.position.y >= -1.75 - 0.001)
        }
        let before = walker.position
        walk(&walker, LabInput(move: [0, 1]), seconds: 1, obstacles: wall)
        #expect(abs(walker.position.x - before.x - 1.4 * sin(.pi / 4)) <= 0.001)
        #expect(abs(walker.position.y - -1.75) <= 0.001)

        // 빠른 걸음과 긴 프레임으로도 0.2 m 벽을 뚫지 않습니다.
        walker = LabWalker(position: .zero)
        for _ in 0..<100 {
            walker.step(LabInput(move: [0, 1], isFast: true), dt: 1, obstacles: wall, bounds: field)
            #expect(walker.position.y >= -1.75 - 0.001)
        }

        // 중심이 사각형 안이면 가장 얕은 쪽으로 밀려납니다.
        walker = LabWalker(position: [0, -2.05])
        walker.step(LabInput(), dt: 1 / 60, obstacles: wall, bounds: field)
        #expect(simd_distance(walker.position, [0, -1.75]) <= 0.001)
    }

    @Test func entranceDoorBlocksUntilALeafOpens() throws {
        let layout = try LabRoomLayout.load()
        let bounds = layout.walk.bounds
        let leaves = try #require(layout.doors.first { $0.id == "D1" }).leaves
        let keys = leaves.map { "room/\($0.node)" }
        func endZ(x: Float, open: [String]) -> Float {
            var walker = LabWalker(position: [x, layout.walk.spawn.position.y])
            walk(&walker, LabInput(move: [0, 1]), seconds: 2,
                 obstacles: LabWalker.obstacles(in: layout, openParts: Set(open)), bounds: bounds)
            return walker.position.y
        }
        let spawnX = layout.walk.spawn.position.x
        let centers = leaves.map { ($0.closedRect.min.x + $0.closedRect.max.x) / 2 }
        // 닫힘: 바깥면(z 0.2)에서 반지름 앞에 멈춥니다.
        for x in centers + [spawnX] { #expect(abs(endZ(x: x, open: []) - 0.45) <= 0.001, "x \(x)") }
        for (x, key) in zip(centers, keys) { #expect(endZ(x: x, open: [key]) < -1, "\(key)") }
        #expect(endZ(x: spawnX, open: keys) < -1)
    }

    @Test func slidesAcrossSeamsBetweenWallPieces() throws {
        let layout = try LabRoomLayout.load()
        let obstacles = LabWalker.obstacles(in: layout, openParts: [])
        // 닫힌 D1에 거의 정면(10° 비낌)으로 밀면서 이음매(x 17.4 · 18.15)를 양방향으로 지납니다.
        let angle: Float = 10 * .pi / 180
        for (start, yaw) in [(18.4, -angle), (17.9, angle), (17.65, -angle), (17.15, angle)] as [(Float, Float)] {
            var walker = LabWalker(position: [start, 0.45], yaw: yaw)
            walk(&walker, LabInput(move: [0, 1]), seconds: 3, obstacles: obstacles, bounds: layout.walk.bounds)
            let expected = start + 1.4 * sin(yaw) * 3
            #expect(abs(walker.position.x - expected) <= 0.1 && abs(walker.position.y - 0.45) <= 0.001,
                    "start \(start): \(walker.position), expected x \(expected)")
        }
    }

    @Test func boundsStopAtCorridorEnd() throws {
        let layout = try LabRoomLayout.load()
        var walker = LabWalker(position: layout.walk.spawn.position, yaw: .pi)
        walk(&walker, LabInput(move: [0, 1]), seconds: 3,
             obstacles: LabWalker.obstacles(in: layout, openParts: []), bounds: layout.walk.bounds)
        #expect(abs(walker.position.y - 2.35) <= 0.001)
    }

    @Test func crouchChangesEyeHeight() {
        var walker = LabWalker(position: [1, 2])
        #expect(walker.eye == [1, 1.60, 2])
        walker.isCrouched.toggle()
        #expect(walker.eye == [1, 1.10, 2])
        walker.isCrouched.toggle()
        #expect(walker.eye == [1, 1.60, 2])
    }

    @Test func roomsConnectOnlyThroughOpenDoors() throws {
        let layout = try LabRoomLayout.load()
        let bounds = layout.walk.bounds, spawn = layout.walk.spawn.position
        let targets: [SIMD2<Float>] = [[18.15, -1.0], [12.8, -0.9], [21.3, -5.4], [20.9, -5.9]]
        // 처음 위치를 원점으로 한 0.1 m 격자의 너비 우선 탐색.
        func reachable(openParts: Set<String>) -> [SIMD2<Float>] {
            let obstacles = LabWalker.obstacles(in: layout, openParts: openParts)
            var seen: Set<SIMD2<Int32>> = [.zero], queue: [SIMD2<Int32>] = [.zero], points = [spawn]
            var head = 0
            while head < queue.count {
                let cell = queue[head]
                head += 1
                for step in [[1, 0], [-1, 0], [0, 1], [0, -1]] as [SIMD2<Int32>] {
                    let next = cell &+ step
                    guard !seen.contains(next) else { continue }
                    let point = spawn + SIMD2(Float(next.x), Float(next.y)) * 0.1
                    guard !LabWalker.collides(point, obstacles: obstacles, bounds: bounds) else { continue }
                    seen.insert(next)
                    queue.append(next)
                    points.append(point)
                }
            }
            return points
        }
        let allOpen = Set(layout.doors.flatMap(\.leaves).map { "room/\($0.node)" })
        let open = reachable(openParts: allOpen), closed = reachable(openParts: [])
        let obstacles = LabWalker.obstacles(in: layout, openParts: allOpen)
        for target in targets {
            #expect(!LabWalker.collides(target, obstacles: obstacles, bounds: bounds), "\(target)")
            #expect(open.contains { simd_distance($0, target) <= 0.1 }, "open \(target)")
            #expect(!closed.contains { simd_distance($0, target) <= 0.1 }, "closed \(target)")
        }
        print("LABROOM_WALK_CELLS open=\(open.count) closed=\(closed.count)")
    }

    @Test func savedStateRestoresOrFallsBackToSpawn() throws {
        let layout = try LabRoomLayout.load()
        let suite = "LabWalkerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let spawn = LabWalker(spawn: layout.walk.spawn)
        #expect(spawn.position == layout.walk.spawn.position && abs(spawn.yaw) <= 0.0001 && spawn.pitch == 0)

        func expectRestored(_ expected: LabWalker, _ comment: Comment) {
            let restored = LabWalker.restore(from: defaults, layout: layout)
            #expect(restored.position == expected.position && restored.yaw == expected.yaw
                    && restored.pitch == expected.pitch && restored.isCrouched == expected.isCrouched, comment)
        }
        expectRestored(spawn, "저장값 없음")

        let saved = LabWalker(position: [17, 1.2], yaw: -2, pitch: 0.5, isCrouched: true)
        saved.save(to: defaults)
        expectRestored(saved, "저장 → 복원")

        // 벽에 붙어 선 자리도 그대로 복원됩니다.
        var leaning = LabWalker(position: [10, 1.4], yaw: 0.3)
        walk(&leaning, LabInput(move: [0, 1]), seconds: 3,
             obstacles: LabWalker.obstacles(in: layout, openParts: []), bounds: layout.walk.bounds)
        #expect(abs(leaning.position.y - 0.45) <= 0.001)
        leaning.save(to: defaults)
        expectRestored(leaning, "벽에 붙은 위치")

        for (position, comment) in [([10, 0.1], "벽 안"), ([18.15, 0.1], "닫힌 문"), ([30, 1.4], "경계 밖"),
                                    ([.nan, 1.4], "NaN"), ([.infinity, 1.4], "무한")] as [(SIMD2<Float>, Comment)] {
            LabWalker(position: position).save(to: defaults)
            expectRestored(spawn, comment)
        }
        defaults.set([17, 1.2, Double.nan, 0, 0], forKey: LabWalker.storageKey)
        expectRestored(spawn, "yaw NaN")
        defaults.set("broken", forKey: LabWalker.storageKey)
        expectRestored(spawn, "형식 오류")
    }

    @Test func layoutCameraStartReproducesEyeAndTarget() throws {
        let layout = try LabRoomLayout.load()
        for name in ["CAM_main_eye", "CAM_anal_eye"] {
            let camera = try #require(layout.cameras.first { $0.name == name })
            let walker = LabWalker(camera: camera)
            #expect(simd_distance(walker.eye, camera.position) <= 0.001, "\(name)")
            let target = walker.eye + walker.lookDirection * simd_distance(camera.target, camera.position)
            #expect(simd_distance(target, camera.target) <= 0.001, "\(name) \(target)")
        }
    }

    @MainActor
    @Test func walkToOrbitTransitionMovesPoseAndFovTogether() {
        let stage = LabRoomStage()
        func apply(_ camera: BenchCamera?, aspect: Float = 1.5) {
            stage.apply(camera: camera, aspect: aspect, selection: nil, openParts: [], reduceMotion: false)
        }
        let walking = LabCameraPose(transform: .init(translation: [18, 1.6, 1.4]), fov: 60)
        apply(nil)
        stage.cameraPose = walking
        let orbit = BenchCamera()
        stage.nextCameraDuration = 0.5
        apply(orbit)
        // 적용 직후에는 출발 자세 그대로입니다.
        #expect(stage.cameraPose.fov == 60)
        #expect(stage.cameraPose.transform.translation == walking.transform.translation)

        stage.advanceCameraTransition(0.25)
        let halfway = (walking.transform.translation + orbit.position) / 2
        #expect(abs(stage.cameraPose.fov - 46) <= 0.001)
        #expect(simd_distance(stage.cameraPose.transform.translation, halfway) <= 0.001)
        // 창 크기가 바뀌어도 진행은 유지하고 새 화각에서 끝납니다.
        apply(orbit, aspect: 0.8)
        #expect(abs(stage.cameraPose.fov - 46) <= 0.001)
        stage.advanceCameraTransition(0.25)
        #expect(stage.cameraPose.fov == BenchCamera.fovDegrees(aspect: 0.8))
        #expect(simd_distance(stage.cameraPose.transform.translation, orbit.position) <= 0.001)

        // 전환 중 시점이 바뀌면 바로 그 시점과 화각이 되고, 남은 전환은 없습니다.
        apply(nil)
        stage.cameraPose = walking
        stage.nextCameraDuration = 0.5
        apply(orbit)
        stage.advanceCameraTransition(0.1)
        var other = orbit
        other.theta = 1
        apply(other)
        stage.advanceCameraTransition(0.1)
        #expect(stage.cameraPose.fov == BenchCamera.fovDegrees(aspect: 1.5))
        #expect(simd_distance(stage.cameraPose.transform.translation, other.position) <= 0.001)

        // 동작 줄이기(전환 시간 없음)는 즉시입니다.
        apply(nil)
        stage.cameraPose = walking
        apply(orbit)
        #expect(stage.cameraPose.fov == BenchCamera.fovDegrees(aspect: 1.5))
        #expect(simd_distance(stage.cameraPose.transform.translation, orbit.position) <= 0.001)
    }
}
