import Foundation
import simd

/// 한 프레임의 보행 입력.
nonisolated struct LabInput {
    /// 이동(오른쪽, 앞). 각 -1~1.
    var move = SIMD2<Float>()
    /// 키보드 회전(오른쪽, 위). 각 -1~1.
    var turn = SIMD2<Float>()
    /// 드래그 변화량(pt, 화면 좌표: 오른쪽 +x, 아래 +y).
    var drag = SIMD2<Float>()
    var isFast = false
}

/// 1인칭 보행자. 위치는 바닥 평면(x = RK x, y = RK z), yaw 0은 -Z를 보고 커지면 오른쪽으로 돕니다.
nonisolated struct LabWalker {
    static let radius: Float = 0.25
    static let walkSpeed: Float = 1.4, fastSpeed: Float = 2.2
    /// 속도 변화 상한(m/s²).
    static let acceleration: Float = 2.2 / 0.15
    static let yawRate: Float = 90 * .pi / 180, pitchRate: Float = 60 * .pi / 180
    static let radiansPerPoint: Float = 0.004
    static let pitchLimit: Float = 80 * .pi / 180
    static let maxFrame: Float = 0.05
    static let standingEye: Float = 1.60, crouchedEye: Float = 1.10
    static let storageKey = "labSpace.walker"

    var position: SIMD2<Float>
    private(set) var yaw: Float
    private(set) var pitch: Float
    var isCrouched: Bool
    private(set) var velocity = SIMD2<Float>()

    init(position: SIMD2<Float>, yaw: Float = 0, pitch: Float = 0, isCrouched: Bool = false) {
        self.position = position
        self.yaw = yaw.remainder(dividingBy: 2 * .pi)
        self.pitch = min(max(pitch, -Self.pitchLimit), Self.pitchLimit)
        self.isCrouched = isCrouched
    }

    init(spawn: LabRoomLayout.Walk.Spawn) {
        self.init(position: spawn.position, yaw: atan2(spawn.facing.x, -spawn.facing.y))
    }

    /// 레이아웃 카메라의 눈 아래 바닥 점과 바라보는 방향. 눈높이는 카메라 값이 아니라 서 있는 높이입니다.
    init(camera: LabRoomLayout.Camera) {
        let look = camera.target - camera.position
        self.init(position: [camera.position.x, camera.position.z], yaw: atan2(look.x, -look.z),
                  pitch: atan2(look.y, hypot(look.x, look.z)))
    }

    var eye: SIMD3<Float> { [position.x, isCrouched ? Self.crouchedEye : Self.standingEye, position.y] }

    var lookDirection: SIMD3<Float> { [sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)] }

    mutating func step(_ input: LabInput, dt: Float, obstacles: [LabRoomLayout.FloorRect], bounds: LabRoomLayout.FloorRect) {
        let dt = min(max(dt, 0), Self.maxFrame)
        yaw = (yaw + input.turn.x * Self.yawRate * dt + input.drag.x * Self.radiansPerPoint)
            .remainder(dividingBy: 2 * .pi)
        pitch = min(max(pitch + input.turn.y * Self.pitchRate * dt - input.drag.y * Self.radiansPerPoint,
                        -Self.pitchLimit), Self.pitchLimit)

        let forward = SIMD2(sin(yaw), -cos(yaw)), right = SIMD2(cos(yaw), sin(yaw))
        let move = input.move / max(simd_length(input.move), 1)
        let goal = (right * move.x + forward * move.y) * (input.isFast ? Self.fastSpeed : Self.walkSpeed)
        let change = goal - velocity, limit = Self.acceleration * dt
        velocity = simd_length(change) <= limit ? goal : velocity + simd_normalize(change) * limit
        position = Self.resolve(position + velocity * dt, obstacles: obstacles, bounds: bounds)
    }

    /// 겹친 사각형 밖으로 몸(원)을 밀어내고 경계 안으로 자릅니다.
    private static func resolve(_ point: SIMD2<Float>, obstacles: [LabRoomLayout.FloorRect],
                                bounds: LabRoomLayout.FloorRect) -> SIMD2<Float> {
        var point = point
        for _ in 0..<4 {
            // 깊이 겹친 것부터 밉니다. 이어진 벽 조각의 모서리가 먼저 밀면 이음매에서 걸립니다.
            let overlapping = obstacles.filter { gap(point, $0) < radius }.sorted { gap(point, $0) < gap(point, $1) }
            for rect in overlapping {
                let nearest = simd_clamp(point, rect.min, rect.max)
                let distance = simd_distance(point, nearest)
                guard distance < radius else { continue }
                if distance > 0 {
                    point = nearest + (point - nearest) / distance * radius
                } else {
                    // 중심이 사각형 안: 가장 얕은 쪽으로.
                    let low = point - rect.min, high = rect.max - point
                    let depth = min(low.x, low.y, high.x, high.y)
                    if depth == low.x { point.x = rect.min.x - radius }
                    else if depth == high.x { point.x = rect.max.x + radius }
                    else if depth == low.y { point.y = rect.min.y - radius }
                    else { point.y = rect.max.y + radius }
                }
            }
        }
        return simd_clamp(point, bounds.min + radius, bounds.max - radius)
    }

    private static func gap(_ point: SIMD2<Float>, _ rect: LabRoomLayout.FloorRect) -> Float {
        simd_distance(point, simd_clamp(point, rect.min, rect.max))
    }

    /// 그 자리에 설 수 없으면 true(경계 밖, 장애물과 겹침, 유한하지 않은 값).
    static func collides(_ point: SIMD2<Float>, obstacles: [LabRoomLayout.FloorRect], bounds: LabRoomLayout.FloorRect) -> Bool {
        // 벽에 붙은 위치가 Float 오차로 겹침 판정을 받지 않게 0.1 mm를 둡니다.
        let reach = radius - 0.0001
        guard all(point .>= bounds.min + reach), all(point .<= bounds.max - reach) else { return true }
        return obstacles.contains { gap(point, $0) < reach }
    }

    /// 벽 조각, 닫힌 문짝, 바닥·이동식·벽 장비의 바닥 투영. openParts의 키는 "room/<문짝 node>"입니다.
    static func obstacles(in layout: LabRoomLayout, openParts: Set<String>) -> [LabRoomLayout.FloorRect] {
        let doors = layout.doors.flatMap(\.leaves).filter { !openParts.contains("room/\($0.node)") }.map(\.closedRect)
        let equipment = layout.equipment.filter { ["floor", "floor_movable", "wall"].contains($0.mount) }.map {
            let center = SIMD2($0.boxCenter.x, $0.boxCenter.z), half = SIMD2($0.boxSize.x, $0.boxSize.z) / 2
            return LabRoomLayout.FloorRect(min: center - half, max: center + half)
        }
        return layout.walls.flatMap(\.solids) + doors + equipment
    }

    // MARK: - 저장

    /// [x, z, yaw, pitch, 낮춤(0·1)]. 이 Mac의 저장소에만 씁니다.
    func save(to defaults: UserDefaults) {
        defaults.set([position.x, position.y, yaw, pitch, isCrouched ? 1 : 0].map(Double.init), forKey: Self.storageKey)
    }

    /// 저장값이 없거나 쓸 수 없으면 처음 위치. 장애물은 앱 시작 때의 문 상태(모두 닫힘)입니다.
    static func restore(from defaults: UserDefaults, layout: LabRoomLayout) -> LabWalker {
        let values = (defaults.array(forKey: storageKey) as? [Double])?.map { Float($0) } ?? []
        guard values.count == 5, values.allSatisfy(\.isFinite),
              !collides([values[0], values[1]], obstacles: obstacles(in: layout, openParts: []), bounds: layout.walk.bounds)
        else { return LabWalker(spawn: layout.walk.spawn) }
        return LabWalker(position: [values[0], values[1]], yaw: values[2], pitch: values[3], isCrouched: values[4] != 0)
    }
}
