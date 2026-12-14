import Foundation
import simd

nonisolated extension LabRoomLayout.FloorRect {
    init(center: SIMD3<Float>, size: SIMD3<Float>) {
        let point = SIMD2(center.x, center.z), half = SIMD2(size.x, size.z) / 2
        self.init(min: point - half, max: point + half)
    }

    func distance(to point: SIMD2<Float>) -> Float {
        simd_distance(point, simd_clamp(point, min, max))
    }

    func crosses(from start: SIMD2<Float>, to end: SIMD2<Float>) -> Bool {
        let center = (min + max) / 2, size = max - min, delta = end - start
        let entry = LabRoomGeometry.intersect(origin: [start.x, 0, start.y], direction: [delta.x, 0, delta.y],
                                              center: [center.x, 0, center.y], size: [size.x, 1, size.y])
        return entry.map { $0 <= 1 } ?? false
    }
}

nonisolated enum LabInteraction {
    typealias Box = LabRoomGeometry.PartBox
    static let reach: Float = 1.5

    struct Barrier {
        var doorID: String?
        var rect: LabRoomLayout.FloorRect
    }

    static func barriers(_ layout: LabRoomLayout, open: Set<String>) -> [Barrier] {
        layout.walls.flatMap { $0.solids.map { Barrier(rect: $0) } } + layout.doors.flatMap { door in
            door.leaves.filter { !open.contains("room/\($0.node)") }.map { Barrier(doorID: door.id, rect: $0.closedRect) }
        }
    }

    static func visible(_ box: Box, from position: SIMD2<Float>, barriers: [Barrier]) -> Bool {
        let center = SIMD2(box.center.x, box.center.z)
        return !barriers.contains { $0.doorID != box.key && $0.rect.crosses(from: position, to: center) }
    }

    static func target(for walker: LabWalker, boxes: [Box], barriers: [Barrier], previous: String?) -> String? {
        let forward = SIMD2(sin(walker.yaw), -cos(walker.yaw))
        var retained: String?
        var hit: (key: String, depth: Float)?
        var fallback: (key: String, cosine: Float, distance: Float)?
        for box in boxes {
            let keep = box.key == previous
            let distance = LabRoomLayout.FloorRect(center: box.center, size: box.size).distance(to: walker.position)
            guard distance <= (keep ? 1.8 : reach) else { continue }
            let offset = SIMD2(box.center.x, box.center.z) - walker.position
            let length = simd_length(offset)
            let cosine = length > 0 ? simd_dot(offset / length, forward) : 1
            guard cosine >= cos((keep ? 55 : 45) * Float.pi / 180),
                  visible(box, from: walker.position, barriers: barriers) else { continue }
            if keep { retained = box.key }
            if let depth = LabRoomGeometry.intersect(origin: walker.eye, direction: walker.lookDirection,
                                                     center: box.center, size: box.size), depth < hit?.depth ?? .infinity {
                hit = (box.key, depth)
            }
            if let best = fallback, best.cosine > cosine || (best.cosine == cosine && best.distance <= distance) { continue }
            fallback = (box.key, cosine, distance)
        }
        return hit?.key ?? retained ?? fallback?.key
    }

    static func toggledLeaves(_ door: LabRoomLayout.Door, open: Set<String>) -> [String] {
        let keys = door.leaves.map { "room/\($0.node)" }
        let closed = keys.filter { !open.contains($0) }
        return closed.isEmpty ? keys : closed
    }

    static func occupiesDoor(_ door: LabRoomLayout.Door, position: SIMD2<Float>) -> Bool {
        door.leaves.contains { $0.closedRect.distance(to: position) < LabWalker.radius }
    }

    static func trackpadLook(delta: SIMD2<Float>, precise: Bool, momentum: Bool, inverted: Bool) -> SIMD2<Float> {
        guard precise, !momentum else { return .zero }
        // 자연스러운 스크롤의 콘텐츠 이동은 화면 드래그 좌표(오른쪽 +x, 아래 +y)입니다.
        return inverted ? delta : -delta
    }
}
