import RealityKit
import simd

/// 기준 자세와 두 끝점은 모두 배치된 장비 루트의 좌표계에 있습니다.
struct LabRoomPartMotion {
    let part: LabRoomLayout.Part
    let initial: Transform
    let initiallyOpen: Bool

    init?(part: LabRoomLayout.Part, initial: Transform) {
        self.part = part
        self.initial = initial
        let value: Float
        let tolerance: Float
        switch part.motion {
        case .slide:
            value = simd_dot(initial.translation, part.axis)
            tolerance = 0.001
        case .rotate:
            // 밸브의 저작 X축은 영점에서 장비의 +X와 같습니다. Y-up 변환도 이 축을 보존합니다.
            let zero: SIMD3<Float> = [1, 0, 0]
            let current = initial.rotation.act(zero)
            guard abs(simd_dot(current, part.axis)) < sin(.pi / 180) else { return nil }
            value = atan2(simd_dot(part.axis, simd_cross(zero, current)), simd_dot(zero, current)) * 180 / .pi
            tolerance = 1
        }
        if abs(value - part.closed) <= tolerance { initiallyOpen = false }
        else if abs(value - part.open) <= tolerance { initiallyOpen = true }
        else { return nil }
    }

    func transform(open: Bool) -> Transform {
        var target = initial
        let delta = (open ? part.open : part.closed) - (initiallyOpen ? part.open : part.closed)
        switch part.motion {
        case .slide: target.translation += part.axis * delta
        case .rotate: target.rotation = simd_quatf(angle: delta * .pi / 180, axis: part.axis) * initial.rotation
        }
        return target
    }
}
