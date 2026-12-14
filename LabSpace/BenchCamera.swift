// 출처: App/Bench/BenchLogic.swift의 BenchCamera 복사본(LabSimulator 원본과 별개로 유지)

import CoreGraphics
import Foundation
import simd

struct BenchCamera: Equatable {
    enum Preset: String, CaseIterable { case front, top, burette, flask }

    static let fovDegrees: Float = 32

    /// 세로 화각. 가로가 좁은 화면(세로 iPad 등)에서는 좌우가 잘리지 않게 넓힙니다.
    static func fovDegrees(aspect: Float) -> Float {
        guard aspect < 1.2 else { return fovDegrees }
        return atan(tan(fovDegrees * .pi / 360) * 1.2 / max(aspect, 0.1)) * 360 / .pi
    }
    static let radius: ClosedRange<Float> = 0.45...4.5, polar: ClosedRange<Float> = 0.18...1.52

    var theta: Float = 0
    var phi: Float = 1.12
    var radius: Float = 2.5
    var target = SIMD3<Float>(0, 0.36, 0)

    static func preset(_ preset: Preset, burette: SIMD2<Float>) -> BenchCamera {
        switch preset {
        case .front: .init()
        case .top: .init(theta: 0, phi: 0.22, radius: 2.9, target: .zero)
        case .burette: .init(theta: 0, phi: 1.5, radius: 0.62, target: [burette.x + 0.05, 0.64, burette.y])
        case .flask: .init(theta: 0.2, phi: 1.25, radius: 0.75, target: [burette.x + 0.05, 0.2, burette.y])
        }
    }

    var position: SIMD3<Float> {
        target + radius * SIMD3(sin(phi) * sin(theta), cos(phi), sin(phi) * cos(theta))
    }

    mutating func orbit(dx: Float, dy: Float) {
        theta -= dx * 0.006
        phi = min(max(phi - dy * 0.005, Self.polar.lowerBound), Self.polar.upperBound)
    }

    mutating func zoom(by factor: Float) {
        radius = min(max(radius * factor, Self.radius.lowerBound), Self.radius.upperBound)
    }

    /// 화면 점을 지나는 시선. 세로 화각 기준입니다.
    func ray(through point: CGPoint, in size: CGSize) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let aspect = Float(max(size.width, 1)) / Float(max(size.height, 1))
        return Self.ray(from: position, forward: simd_normalize(target - position),
                        fovDegrees: Self.fovDegrees(aspect: aspect), through: point, in: size)
    }

    /// 눈 위치·단위 시선·세로 화각의 카메라에서 화면 점을 지나는 시선. 보행 카메라도 씁니다.
    static func ray(from eye: SIMD3<Float>, forward: SIMD3<Float>, fovDegrees: Float,
                    through point: CGPoint, in size: CGSize) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let right = simd_normalize(simd_cross(forward, [0, 1, 0]))
        let up = simd_cross(right, forward)
        let height = Float(max(size.height, 1)), width = Float(max(size.width, 1))
        let half = tan(fovDegrees * .pi / 360)
        let ny = (1 - 2 * Float(point.y) / height) * half
        let nx = (2 * Float(point.x) / width - 1) * half * width / height
        return (eye, simd_normalize(forward + nx * right + ny * up))
    }
}
