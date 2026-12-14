// LabBenchLayout.swift
// 공통 실험대의 배치 계산(순수 로직). 상판 범위·좌표 맞춤은 4주차 BenchPlacement를 그대로 호출하고, 좌표는 Double로 둡니다.

import Foundation

struct LabBenchPoint: Codable, Equatable {
    var x: Double, y: Double
}

enum LabBenchLayout {
    /// 상판 범위(m). 4주차 BenchPlacement의 범위와 같습니다.
    static let xRange = Double(BenchPlacement.xRange.lowerBound)...Double(BenchPlacement.xRange.upperBound)
    static let zRange = Double(BenchPlacement.zRange.lowerBound)...Double(BenchPlacement.zRange.upperBound)
    /// 자동 배치의 열 간격·줄 간격과 가장자리 여백. 화면용 값이며 항목끼리 이보다 가까이 놓이지 않게 맞춥니다.
    static let columnGap = 0.28, rowGap = 0.26, edge = 0.1
    static let minimumGap = 0.22

    /// 상판 범위로 맞춥니다. 범위는 BenchPlacement의 값이며, 좌표는 Double 그대로 둡니다(Float 왕복으로 값이 흐려지지 않게).
    static func clamped(_ point: LabBenchPoint) -> LabBenchPoint {
        .init(x: min(max(point.x, xRange.lowerBound), xRange.upperBound), y: min(max(point.y, zRange.lowerBound), zRange.upperBound))
    }

    static func distance(_ a: LabBenchPoint, _ b: LabBenchPoint) -> Double { ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot() }

    /// 시약 줄(상판 뒤쪽)과 기구 줄(가운데 앞쪽)의 기준 앞뒤 좌표. 화면용 값입니다.
    static let reagentRow = zRange.lowerBound + 0.12, reagentGap = 0.23, reagentRowGap = 0.2, reagentsPerRow = 7
    static let equipmentRow = 0.22

    /// 정의가 준 선호 위치를 먼저 놓고(서로 겹쳐도 그대로 — 스탠드와 뷰렛처럼 일부러 겹치는 짝이 있습니다),
    /// 나머지 시약은 뒤쪽 시약 줄에, 나머지 기구는 가운데 앞쪽 줄에 정의 순서대로 놓습니다.
    /// 선호 위치가 없는 항목이 이미 놓인 항목과 minimumGap보다 가까우면 가장 가까운 빈 자리로 보정합니다.
    /// ponytail: 한 줄 7개를 넘는 시약은 다음 줄로 넘기며, 기구가 18개를 넘으면 빈 자리 탐색이 상판 가장자리까지 갑니다. 현재 정의의 최대는 시약 9·기구 14개.
    static func autoPositions(_ items: [LabBenchItem]) -> [String: LabBenchPoint] {
        var result: [String: LabBenchPoint] = [:]
        for item in items { if let preferred = item.preferred { result[item.id] = clamped(preferred) } }
        func place(_ id: String, near wanted: LabBenchPoint) {
            result[id] = nearestFree(to: clamped(wanted), avoiding: Array(result.values))
        }
        let reagents = items.filter { $0.kind == .reagent && $0.preferred == nil }
        let rows = (reagents.count + reagentsPerRow - 1) / reagentsPerRow
        let perRow = rows > 0 ? (reagents.count + rows - 1) / rows : 0
        for (index, item) in reagents.enumerated() {
            let row = index / perRow, column = index % perRow
            let inRow = min(perRow, reagents.count - row * perRow)
            // 둘째 줄부터는 반 칸 어긋나게 놓아 앞줄 병 사이로 보이게 합니다.
            let shift = row.isMultiple(of: 2) ? 0 : reagentGap / 2
            place(item.id, near: .init(x: (Double(column) - Double(inRow - 1) / 2) * reagentGap + shift, y: reagentRow + Double(row) * reagentRowGap))
        }
        let equipment = items.filter { $0.kind == .equipment && $0.preferred == nil }
        let columns = max(1, Int(((xRange.upperBound - xRange.lowerBound - 2 * edge) / columnGap).rounded(.down)) + 1)
        let equipmentRows = (equipment.count + columns - 1) / columns
        let equipmentPerRow = equipmentRows > 0 ? (equipment.count + equipmentRows - 1) / equipmentRows : 0
        for (index, item) in equipment.enumerated() {
            let row = index / equipmentPerRow, column = index % equipmentPerRow
            let inRow = min(equipmentPerRow, equipment.count - row * equipmentPerRow)
            place(item.id, near: .init(x: (Double(column) - Double(inRow - 1) / 2) * columnGap, y: equipmentRow - Double(row) * rowGap))
        }
        return result
    }

    /// 원하는 자리에서 가장 가까운 빈 자리(다른 점과 minimumGap 이상). 원하는 자리가 비어 있으면 그 자리입니다.
    static func nearestFree(to wanted: LabBenchPoint, avoiding others: [LabBenchPoint]) -> LabBenchPoint {
        func free(_ point: LabBenchPoint) -> Bool { others.allSatisfy { distance($0, point) >= minimumGap } }
        if free(wanted) { return wanted }
        let step = 0.06
        var best: (point: LabBenchPoint, distance: Double)?
        for z in stride(from: zRange.lowerBound + 0.1, through: zRange.upperBound - 0.1, by: step) {
            for x in stride(from: xRange.lowerBound + edge, through: xRange.upperBound - edge, by: step) {
                let point = LabBenchPoint(x: x, y: z)
                let d = distance(point, wanted)
                if free(point), d < (best?.distance ?? .infinity) { best = (point, d) }
            }
        }
        return best?.point ?? wanted
    }

    /// 다른 항목과 겹치지 않는 자리. 그 항목의 자동 배치 위치를 먼저 보고, 막혀 있으면 상판의 격자 칸을 훑습니다.
    static func freeSpot(for id: String, in items: [LabBenchItem], avoiding others: [LabBenchPoint]) -> LabBenchPoint {
        let auto = autoPositions(items)[id] ?? .init(x: 0, y: 0)
        func free(_ point: LabBenchPoint) -> Bool { others.allSatisfy { distance($0, point) >= minimumGap } }
        if free(auto) { return auto }
        let xs = stride(from: xRange.lowerBound + edge, through: xRange.upperBound - edge, by: columnGap)
        let zs = stride(from: zRange.lowerBound + 0.12, through: zRange.upperBound - 0.12, by: rowGap)
        for z in zs {
            for x in xs {
                let point = LabBenchPoint(x: x, y: z)
                if free(point) { return clamped(point) }
            }
        }
        return auto
    }
}
