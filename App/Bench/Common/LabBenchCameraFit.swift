// LabBenchCameraFit.swift
// 정면·위 시점의 거리와 주시점을 놓인 항목의 범위(없으면 상판 전체)에 맞추는 순수 계산. 화면용 값이며 SwiftUI·RealityKit에 의존하지 않습니다.

import Foundation

enum LabBenchCameraFit {
    /// 항목 주변 여백(m). 용기 폭과 그림자를 담습니다.
    static let margin = 0.16
    /// 맞출 때 가정하는 화면 가로세로비. 실제보다 좁게 잡아 가로 화면에서 여유가 남게 합니다.
    static let aspect = 1.5
    /// 정면 시점의 극각. 4주차 기본(1.12)보다 내려다봐 상판이 화면 위쪽까지 채우게 합니다(화면용 값).
    static let frontPolar: Float = 0.95

    /// 놓인 항목 좌표의 범위. 비어 있으면 상판 전체.
    static func bounds(_ points: [LabBenchPoint]) -> (x: ClosedRange<Double>, z: ClosedRange<Double>) {
        guard let first = points.first else { return (LabBenchLayout.xRange, LabBenchLayout.zRange) }
        let xs = points.map(\.x), zs = points.map(\.y)
        return ((xs.min() ?? first.x)...(xs.max() ?? first.x), (zs.min() ?? first.y)...(zs.max() ?? first.y))
    }

    static func camera(_ preset: BenchCamera.Preset, points: [LabBenchPoint]) -> BenchCamera {
        let box = bounds(points)
        let cx = (box.x.lowerBound + box.x.upperBound) / 2, cz = (box.z.lowerBound + box.z.upperBound) / 2
        let halfX = (box.x.upperBound - box.x.lowerBound) / 2 + margin
        let halfZ = (box.z.upperBound - box.z.lowerBound) / 2 + margin
        let tanV = tan(Double(BenchCamera.fovDegrees) * .pi / 360), tanH = tanV * aspect
        var camera = preset == .top ? BenchCamera.preset(.top, burette: .zero) : BenchCamera(theta: 0, phi: frontPolar, radius: 2.0, target: [0, 0.12, 0])
        let radius: Double
        if preset == .top {
            radius = max(halfX / tanH, halfZ / tanV) + 0.25
            camera.target = [Float(cx), 0, Float(cz)]
        } else {
            // 앞쪽 항목은 더 크게 보이므로 앞뒤 깊이의 절반을 더합니다.
            radius = halfX / tanH + halfZ * 0.7
            camera.target = [Float(cx), 0.12, Float(cz)]
        }
        camera.radius = Float(min(max(radius, 1.0), Double(BenchCamera.radius.upperBound)))
        return camera
    }
}
