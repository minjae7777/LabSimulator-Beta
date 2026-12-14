import ChemCore
import SwiftUI

struct BuretteFlow {
    private(set) var restingML = 0.0
    private(set) var rate = 0.0
    private(set) var anchor = Date.distantPast
    private(set) var lastDrop = Date.distantPast
    private(set) var refilled = false

    func totalVolume(at time: Date, capacity: Double) -> Double {
        (refilled ? capacity : 0) + volume(at: time, limit: capacity)
    }

    @discardableResult
    mutating func refill(at time: Date, capacity: Double) -> Bool {
        guard !refilled, volume(at: time, limit: capacity) == capacity else { return false }
        restingML = 0
        rate = 0
        anchor = time
        lastDrop = .distantPast
        refilled = true
        return true
    }

    func volume(at time: Date, limit: Double) -> Double {
        min(limit, restingML + rate * max(0, time.timeIntervalSince(anchor)))
    }

    mutating func setRate(_ newRate: Double, at time: Date, limit: Double) {
        let volume = volume(at: time, limit: limit)
        if volume > restingML { lastDrop = time }
        restingML = volume
        rate = volume < limit ? newRate : 0
        anchor = time
    }

    mutating func addDrop(_ amount: Double, at time: Date, limit: Double) {
        setRate(0, at: time, limit: limit)
        guard restingML < limit else { return }
        restingML = min(limit, restingML + amount)
        lastDrop = time
    }

    mutating func stir(at time: Date, limit: Double) {
        setRate(0, at: time, limit: limit)
        lastDrop = .distantPast
    }

    func dropAge(at time: Date, dropML: Double, limit: Double) -> TimeInterval {
        if rate > 0 && volume(at: time, limit: limit) < limit {
            return max(0, time.timeIntervalSince(anchor)).truncatingRemainder(dividingBy: dropML / rate)
        }
        return time.timeIntervalSince(lastDrop)
    }
}

struct TitrationBench: View {
    let flaskURL: URL?
    var sampleML = 50.0
    let flow: BuretteFlow
    let look: (Double) -> BenchLook
    let dropML: Double
    let capacity: Double
    let maximumFlow: Double
    let active: Bool
    let magnified: Bool
    let setRate: (Double) -> Void

    private let stopcock = CGPoint(x: 0.43, y: 0.58)

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { timeline in
                    ZStack {
                        LabBench3D(flaskURL: flaskURL, sampleML: sampleML, time: timeline.date, flow: flow, look: look,
                                   dropML: dropML, capacity: capacity, maximumFlow: maximumFlow, active: active,
                                   setRate: setRate)
                        .id(capacity)
                        if magnified {
                            Canvas { context, size in
                                drawLens(in: context, size: size, volume: flow.volume(at: timeline.date, limit: capacity))
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                }
                // 3D 꼭지를 대신하는 접근성 전용 요소. 위치는 근사값이다.
                Color.clear
                    .frame(width: 58, height: 58)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel("뷰렛 꼭지")
                    .accessibilityValue("\(simNumber(flow.rate, 1)) mL/s")
                    .accessibilityHint("값을 조절해 유량을 바꿉니다.")
                    .accessibilityAdjustableAction { direction in
                        guard active else { return }
                        switch direction {
                        case .increment: setRate(min(maximumFlow, flow.rate + maximumFlow / 5))
                        case .decrement: setRate(max(0, flow.rate - maximumFlow / 5))
                        @unknown default: break
                        }
                    }
                    .accessibilityIdentifier("sim-stopcock")
                    .position(x: geometry.size.width * stopcock.x, y: geometry.size.height * stopcock.y)
            }
        }
        .frame(height: DS.Layout.simBenchHeight)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    func drawLens(in context: GraphicsContext, size: CGSize, volume: Double) {
        let rect = CGRect(x: size.width * 0.68, y: size.height * 0.12,
                          width: size.width * 0.28, height: size.height * 0.37)
        let frame = Path(roundedRect: rect, cornerRadius: DS.Radius.lg)
        context.fill(frame, with: .color(DS.Palette.bg))
        context.stroke(frame, with: .color(DS.Palette.divider))
        var clip = context
        clip.clip(to: frame)
        let center = rect.midY
        let scale = rect.height / 0.8
        let tubeX = rect.minX + rect.width * 0.35
        let meniscus = Path { path in
            path.move(to: .init(x: rect.minX, y: center - 4))
            path.addQuadCurve(to: .init(x: tubeX, y: center - 4), control: .init(x: rect.minX + (tubeX - rect.minX) / 2, y: center + 4))
            path.addLine(to: .init(x: tubeX, y: rect.maxY))
            path.addLine(to: .init(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        clip.fill(meniscus, with: .color(DS.Palette.accentTint))
        clip.stroke(meniscus, with: .color(DS.Palette.accent700), lineWidth: 1)
        let nearest = Int((volume * 10).rounded())
        for tick in (nearest - 4)...(nearest + 4) where (0...Int(capacity * 10)).contains(tick) {
            let y = center + (Double(tick) / 10 - volume) * scale
            let major = tick.isMultiple(of: 5)
            let mark = Path { p in
                p.move(to: .init(x: tubeX, y: y))
                p.addLine(to: .init(x: tubeX + (major ? 15 : 7), y: y))
            }
            clip.stroke(mark, with: .color(DS.Palette.textLabel))
            if major {
                clip.draw(Text(simNumber(Double(tick) / 10, 1)).font(.system(size: 10)),
                          at: .init(x: tubeX + 17, y: y), anchor: .leading)
            }
        }
    }
}

func simNumber(_ value: Double, _ decimals: Int = 2) -> String {
    (try? formatFixed(value, decimals: decimals)) ?? "—"
}
