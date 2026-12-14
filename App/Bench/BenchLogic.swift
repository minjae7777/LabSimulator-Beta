// BenchLogic.swift
// 실험대 2단계의 순수 로직. 눈금은 정수 0.01 mL(cs)로만 계산합니다.

import ChemCore
import CoreGraphics
import Foundation
import simd

// MARK: - 적가

struct BenchDrip: Codable, Equatable {
    struct Line: Codable, Equatable, Identifiable {
        var id = UUID()
        var time: Date
        var text: String
        var bold = false
        var drops = 0
    }

    static let capCS = 5000, dropCS = 5, fastCS = 50, refillCS = 10, logLimit = 30

    private(set) var readingCS = 0
    private(set) var lastDelta = "—"
    private(set) var log: [Line] = []

    init(readingCS: Int = 0) { self.readingCS = readingCS }

    var remainingCS: Int { Self.capCS - readingCS }
    var isLimited: Bool { remainingCS < Self.dropCS }

    nonisolated static func text(_ cs: Int) -> String {
        String(format: "%d.%02d", cs / 100, cs % 100)
    }

    /// 50.00 mL를 넘으면 눈금·이력을 바꾸지 않고 false를 돌려줍니다.
    mutating func add(fast: Bool, sampleLabel: String? = nil, at time: Date = .now) -> Bool {
        let next = readingCS + (fast ? Self.fastCS : Self.dropCS)
        guard next <= Self.capCS else { return false }
        readingCS = next
        let value = Self.text(next)
        let tail = sampleLabel.map { ", \($0)" } ?? ""
        if fast {
            lastDelta = "빠르게 +0.50"
            append(.init(time: time, text: "빠르게 +0.50 → \(value)\(tail)"))
        } else if let last = log.first, last.drops > 0 {
            lastDelta = "+0.05"
            log[0].drops += 1
            log[0].time = time
            log[0].text = "+0.05 ×\(last.drops + 1) → \(value)\(tail)"
        } else {
            lastDelta = "+0.05"
            append(.init(time: time, text: "+0.05 → \(value)\(tail)", drops: 1))
        }
        return true
    }

    mutating func set(_ cs: Int, sampleLabel: String? = nil, at time: Date = .now) {
        readingCS = cs
        lastDelta = "숫자 입력"
        append(.init(time: time, text: "숫자 입력으로 맞춤 → \(Self.text(cs))" + (sampleLabel.map { ", \($0)" } ?? "")))
    }

    mutating func refill(at time: Date = .now) {
        readingCS = Self.refillCS
        lastDelta = "재충전"
    }

    mutating func note(_ text: String, bold: Bool = false, at time: Date = .now) {
        append(.init(time: time, text: text, bold: bold))
    }

    private mutating func append(_ line: Line) {
        log.insert(line, at: 0)
        if log.count > Self.logLimit { log.removeLast(log.count - Self.logLimit) }
    }

    /// 재충전 전후를 같은 축으로 본 누적 소비 부피. 초기 눈금이 없으면 nil.
    static func addedCS(reading: Int, initial: Int?, intermediate: Int?, refill: Int?) -> Int? {
        guard let initial else { return nil }
        if let intermediate, let refill { return (intermediate - initial) + (reading - refill) }
        return reading - initial
    }
}

enum BenchDirectEntry {
    enum Failure: Error, Equatable {
        case notNumber, precision, overCap, belowCurrent(Int)

        var message: String {
            switch self {
            case .notNumber: "숫자를 입력하세요"
            case .precision: "뷰렛은 0.01 mL까지만 읽습니다"
            case .overCap: "50.00 mL를 넘을 수 없습니다"
            case .belowCurrent(let cs):
                "적가하면 눈금은 커집니다. \(BenchDrip.text(cs))보다 작은 값은 측정 기록에서 고치세요"
            }
        }
    }

    static func cs(_ raw: String) -> Int? {
        guard case .success(let value) = parse(raw, currentCS: 0) else { return nil }
        return value
    }

    static func parse(_ raw: String, currentCS: Int) -> Result<Int, Failure> {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard let match = text.wholeMatch(of: /([0-9]*)(?:\.([0-9]*))?/),
              !(match.1.isEmpty && (match.2 ?? "").isEmpty) else { return .failure(.notNumber) }
        let fraction = String(match.2 ?? "")
        guard fraction.count <= 2 else { return .failure(.precision) }
        let whole = match.1.drop { $0 == "0" }
        guard whole.count <= 2, let units = Int(whole.isEmpty ? "0" : String(whole)) else {
            return .failure(.overCap)
        }
        let value = units * 100 + (Int(fraction.padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0)
        guard value <= BenchDrip.capCS else { return .failure(.overCap) }
        guard value >= currentCS else { return .failure(.belowCurrent(currentCS)) }
        return .success(value)
    }
}

/// 한 회차의 뷰렛 준비 조작. 이 조작을 직접 수행해야 1·2단계가 완료로 표시됩니다.
struct BenchPrep: Codable, Equatable {
    var rinsed = false
    var filled = false
}

// MARK: - 시료 색

/// 회차 생성 때 고정하는 모의 조건. 실측 입력이나 보고서 평균을 참조하지 않습니다.
struct BenchRehearsal: Codable, Equatable {
    var massG = SimulationConditions.khpMass
    var waterML = SimulationScenario.standardization.defaultConditions.sampleML
    var titrantM = SimulationScenario.standardization.defaultConditions.baseMolarity
    var endpointPH = 8.2 // reagents.json 페놀프탈레인 변색 시작; 관찰색을 위한 앱 판정 기준
    var sampleEndpointCS: Int? // 격리 DEBUG 시안의 재현값도 해당 회차에만 귀속

    var equivalenceML: Double? { try? khpEquivalenceML(massG: massG, titrantM: titrantM) }

    var endpointCS: Int? {
        if let sampleEndpointCS { return sampleEndpointCS }
        guard let equivalenceML else { return nil }
        var lo = 0.0, hi = equivalenceML * 2
        guard let upperPH = try? khpPH(massG: massG, titrantM: titrantM, volumeML: hi, waterML: waterML),
              upperPH >= endpointPH else { return nil }
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            guard let pH = try? khpPH(massG: massG, titrantM: titrantM, volumeML: mid, waterML: waterML) else { return nil }
            if pH < endpointPH { lo = mid } else { hi = mid }
        }
        return Int(ceil(hi * 100))
    }

    var valid: Bool {
        massG.isFinite && (0.4...0.6).contains(massG)
            && waterML.isFinite && (1...1000).contains(waterML)
            && titrantM.isFinite && (0.01...1).contains(titrantM)
            && endpointPH.isFinite && (8.2...10).contains(endpointPH)
            && (sampleEndpointCS == nil || (1...10000).contains(sampleEndpointCS!))
    }

    var summary: String {
        "모의 · KHP \(massG.formatted()) g · 증류수 \(waterML.formatted()) mL · NaOH \(titrantM.formatted()) M · 페놀프탈레인 2–3방울"
    }
    // shortcut: 시간·교반·지시약 농도에 따른 반응속도는 모사하지 않음, 실물 보정 자료 확보 시 확장.
    static let observationNote = "모의 관찰색: pH 8.2 도달 부피 기준. 30초 유지는 교육용 표현이며 시간·교반은 계산하지 않습니다."
}

enum BenchSampleBand: Equatable {
    case colorless, fading, endpoint, over

    /// d = 누적 소비 부피 − 종말점. 종말점이나 초기 눈금이 없으면 nil.
    init?(addedCS: Int?, endpointCS: Int?) {
        guard let addedCS, let endpointCS else { return nil }
        let d = addedCS - endpointCS
        self = d < -15 ? .colorless : d < 0 ? .fading : d < 10 ? .endpoint : .over
    }

    var label: String {
        switch self {
        case .colorless: "무색"
        case .fading: "흔들면 사라지는 분홍"
        case .endpoint: "옅은 분홍 (30초 유지)"
        case .over: "진한 자홍 (과적정)"
        }
    }

    var rgba: (r: Double, g: Double, b: Double, a: Double) {
        switch self {
        case .colorless: (230 / 255, 236 / 255, 240 / 255, 0.55)
        case .fading: (255 / 255, 190 / 255, 225 / 255, 0.55)
        case .endpoint: (255 / 255, 150 / 255, 205 / 255, 0.75)
        case .over: (214 / 255, 40 / 255, 140 / 255, 0.85)
        }
    }
}

// MARK: - 창 배치

enum BenchWindowID: String, CaseIterable, Codable, Identifiable {
    case design, cabinet, props, steps, zoom, table, trend, ph

    var id: String { rawValue }

    var title: String {
        switch self {
        case .design: "실험 설계"
        case .cabinet: "기구장 · 시약장"
        case .props: "선택한 항목"
        case .steps: "절차 · 실제 이력"
        case .zoom: "뷰렛 확대 눈금"
        case .table: "측정 기록"
        case .trend: "회차별 NaOH 농도"
        case .ph: "pH 적정 곡선"
        }
    }

    var width: CGFloat {
        switch self {
        case .design, .cabinet, .zoom: 330
        case .props, .steps: 300
        case .table: 520
        case .trend, .ph: 440
        }
    }

    var priority: Int {
        switch self {
        case .design, .zoom, .table: 1
        case .steps, .trend: 2
        case .cabinet, .props, .ph: 3
        }
    }

    var shortcut: Int { Self.allCases.firstIndex(of: self)! + 1 }

    /// 메뉴와 단축키(⌥1–⌥8)에 노출하는 창.
    static let exposed = allCases
}

enum BenchPreset: String, CaseIterable {
    case design, rehearsal, record, analysis

    var label: String {
        switch self {
        case .design: "설계"
        case .rehearsal: "처음 실험"
        case .record: "반복 기록"
        case .analysis: "분석"
        }
    }

    /// 음수 좌표는 실험대의 오른쪽·아래 끝 기준입니다.
    var windows: [(id: BenchWindowID, x: CGFloat, y: CGFloat, collapsed: Bool)] {
        #if os(macOS)
        // 기록 도크로 캔버스가 낮아져도 설계와 분석 창은 나란히 열립니다.
        switch self {
        case .design: return [(.design, 16, 16, false), (.cabinet, 362, 16, false), (.props, -316, 16, false)]
        case .rehearsal: return [(.steps, 16, 16, false), (.zoom, -346, 16, false)]
        case .analysis: return [(.table, 16, 16, false), (.trend, 16, 16, false), (.ph, -456, 16, false)]
        default: break
        }
        #endif
        return switch self {
        case .design: [(.design, 16, 16, false), (.cabinet, 16, -380, false), (.props, -316, 16, false)]
        case .rehearsal: [(.steps, 16, 16, false), (.zoom, -346, 16, false), (.props, -316, -300, true)]
        case .record: [(.steps, 16, 16, true), (.zoom, -346, 16, false), (.table, 16, -300, false)]
        case .analysis: [(.table, 16, 16, false), (.trend, -456, 16, false), (.ph, -456, -330, false)]
        }
    }

    static let exposed = allCases
}

struct BenchWindowState: Equatable {
    var open = false
    var collapsed = false
    var userExpanded = false
    var origin = CGPoint.zero
    var z = 0
}

enum BenchWindowLayout {
    static let inset: CGFloat = 8, titleBar: CGFloat = 34, narrowWidth: CGFloat = 980

    static func width(_ id: BenchWindowID, bench: CGSize) -> CGFloat {
        max(120, min(id.width, bench.width - 24))
    }

    /// 프리셋 좌표를 실험대 안의 왼쪽 위 좌표로 바꿉니다. 제목줄은 항상 실험대 안에 남습니다.
    static func origin(_ raw: CGPoint, width: CGFloat, bench: CGSize) -> CGPoint {
        let x = raw.x < 0 ? bench.width + raw.x : raw.x
        let y = raw.y < 0 ? bench.height + raw.y : raw.y
        return CGPoint(x: min(max(inset, x), max(inset, bench.width - width - inset)),
                       y: min(max(inset, y), max(inset, bench.height - titleBar - inset)))
    }

    static func bodyHeight(originY: CGFloat, bench: CGSize) -> CGFloat {
        max(0, bench.height - originY - titleBar - inset)
    }

    static func collapsed(_ state: BenchWindowState, id: BenchWindowID, benchWidth: CGFloat) -> Bool {
        state.collapsed || (benchWidth < narrowWidth && id.priority >= 2 && !state.userExpanded)
    }
}

// MARK: - 배너

enum BenchMode: String, CaseIterable {
    case design, rehearsal, record, analysis

    var label: String {
        switch self {
        case .design: "설계"
        case .rehearsal: "리허설"
        case .record: "측정 기록"
        case .analysis: "분석"
        }
    }

    var preset: BenchPreset { BenchPreset(rawValue: rawValue)! }
    var allowsDrip: Bool { self == .rehearsal || self == .record }

    static let exposed = allCases
}

enum BenchBanner: Equatable {
    case design(placed: Int), unplaced(placed: Int), analysis, limit, recorded(trial: Int), step(Int)

    static func resolve(mode: BenchMode, placed: Int, limited: Bool, recorded: Bool,
                        trial: Int, step: Int) -> BenchBanner {
        if mode == .design { return .design(placed: placed) }
        if mode == .analysis { return .analysis }
        if limited { return .limit }
        if recorded { return .recorded(trial: trial) }
        return .step(step)
    }

    /// 계획 7단계 가운데 지금 단계. 3 초기 눈금, 4 빠른 적가, 5 한 방울씩, 7 기록 완료.
    static func step(addedCS: Int?, recorded: Bool) -> Int {
        if recorded { return 7 }
        guard let addedCS else { return 3 }
        return addedCS < 2400 ? 4 : 5
    }
}

// MARK: - 카메라와 배치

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
        let eye = position
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, [0, 1, 0]))
        let up = simd_cross(right, forward)
        let height = Float(max(size.height, 1)), width = Float(max(size.width, 1))
        let half = tan(Self.fovDegrees(aspect: width / height) * .pi / 360)
        let ny = (1 - 2 * Float(point.y) / height) * half
        let nx = (2 * Float(point.x) / width - 1) * half * width / height
        return (eye, simd_normalize(forward + nx * right + ny * up))
    }
}

enum BenchPlacement {
    static let snap: Float = 0.09, placed: Float = 0.012
    static let xRange: ClosedRange<Float> = -1.2...1.2, zRange: ClosedRange<Float> = -0.58...0.58

    /// 시선이 상판(y = 0)과 만나는 점.
    static func tabletop(_ ray: (origin: SIMD3<Float>, direction: SIMD3<Float>)) -> SIMD2<Float>? {
        guard ray.direction.y < -1e-5 else { return nil }
        let hit = ray.origin + (-ray.origin.y / ray.direction.y) * ray.direction
        return [hit.x, hit.z]
    }

    static func clamped(_ point: SIMD2<Float>) -> SIMD2<Float> {
        [min(max(point.x, xRange.lowerBound), xRange.upperBound),
         min(max(point.y, zRange.lowerBound), zRange.upperBound)]
    }

    /// 놓을 때 목표에서 0.09 m 안이면 계획 위치에 맞춥니다.
    static func dropped(_ point: SIMD2<Float>, target: SIMD2<Float>) -> SIMD2<Float> {
        let point = clamped(point)
        return simd_distance(point, target) <= snap ? target : point
    }

    static func isPlaced(_ point: SIMD2<Float>, target: SIMD2<Float>) -> Bool {
        simd_distance(point, target) <= placed
    }

    /// 시선이 처음 닿는 기구. 각 기구는 바닥 반경과 높이의 상자로 봅니다.
    static func pick(_ ray: (origin: SIMD3<Float>, direction: SIMD3<Float>),
                     items: [(id: String, center: SIMD2<Float>, radius: Float, height: Float)]) -> String? {
        var best: (id: String, t: Float)?
        for item in items {
            let low = SIMD3<Float>(item.center.x - item.radius, 0, item.center.y - item.radius)
            let high = SIMD3<Float>(item.center.x + item.radius, item.height, item.center.y + item.radius)
            var near = -Float.infinity, far = Float.infinity
            for axis in 0..<3 {
                let d = ray.direction[axis]
                if abs(d) < 1e-7 {
                    if ray.origin[axis] < low[axis] || ray.origin[axis] > high[axis] { near = .infinity }
                    continue
                }
                let a = (low[axis] - ray.origin[axis]) / d, b = (high[axis] - ray.origin[axis]) / d
                near = max(near, min(a, b))
                far = min(far, max(a, b))
            }
            if near <= far, far >= 0, near < (best?.t ?? .infinity) { best = (item.id, max(near, 0)) }
        }
        return best?.id
    }
}
