import SwiftUI
import simd

nonisolated struct LabMapProjection {
    let scale: CGFloat
    let origin: CGPoint

    init(bounds: LabRoomLayout.FloorRect, size: CGSize) {
        let span = bounds.max - bounds.min
        scale = min(size.width / CGFloat(span.x), size.height / CGFloat(span.y))
        let mid = (bounds.min + bounds.max) / 2
        origin = CGPoint(x: size.width / 2 - CGFloat(mid.x) * scale, y: size.height / 2 - CGFloat(mid.y) * scale)
    }

    func point(_ position: SIMD2<Float>) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(position.x) * scale, y: origin.y + CGFloat(position.y) * scale)
    }

    func rect(_ floor: LabRoomLayout.FloorRect) -> CGRect {
        let lo = point(floor.min), hi = point(floor.max)
        return CGRect(x: lo.x, y: lo.y, width: hi.x - lo.x, height: hi.y - lo.y)
    }

    func equipment(at point: CGPoint, in layout: LabRoomLayout) -> LabRoomLayout.Equipment? {
        layout.equipment.last { rect(.init(center: $0.boxCenter, size: $0.boxSize)).contains(point) }
    }

    static func room(at point: SIMD2<Float>, in layout: LabRoomLayout) -> String? {
        if layout.walk.corridor.distance(to: point) == 0 { return "복도" }
        return layout.rooms.first { $0.floor.distance(to: point) == 0 }?.name
    }

    static func direction(yaw: Float) -> String {
        let sector = Int((yaw.remainder(dividingBy: 2 * .pi) / (.pi / 4)).rounded())
        return ["북", "북동", "동", "남동", "남", "남서", "서", "북서"][(sector + 8) % 8]
    }
}

struct LabRoomMap: View {
    let layout: LabRoomLayout
    let walker: LabWalker
    let room: String?
    let walking: Bool
    let openParts: Set<String>
    let selection: String?
    let close: () -> Void
    @State private var hovered: String?

    private var location: String {
        "\(walking ? "현재 위치" : "보행 위치"): \(room ?? "문틀") · \(LabMapProjection.direction(yaw: walker.yaw))쪽을 봄"
    }

    private var doorSummary: String {
        layout.doors.map { door in
            let count = door.leaves.filter { openParts.contains("room/\($0.node)") }.count
            let state = count == 0 ? "닫힘" : (count == door.leaves.count ? "열림" : "일부 열림")
            return "\(door.id) \(state)"
        }.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("지도").font(.headline)
                Text(location)
                Spacer()
                Button("닫기", action: close).accessibilityLabel("지도 닫기")
            }
            GeometryReader { proxy in
                let map = LabMapProjection(bounds: layout.walk.bounds, size: proxy.size)
                Canvas { context, _ in draw(in: context, map: map) }
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): hovered = map.equipment(at: point, in: layout)?.id
                        case .ended: hovered = nil
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel("실험실 지도. \(location). 문: \(doorSummary)")
                    .accessibilityIdentifier("lab-room-map")
            }
            HStack(spacing: 12) {
                Text("▲ 나   ▪ 장비   ━ 닫힌 문   ┄ 열린 문")
                Spacer()
                if let item = layout.equipment.first(where: { $0.id == hovered }) {
                    Text("\(item.name) · \(item.id) · \(layout.roomName(item.room) ?? item.room)")
                }
            }
            .lineLimit(1)
        }
        .font(.callout)
        .padding(12)
        .labPanel()
        .overlay { RoundedRectangle(cornerRadius: 4).stroke(.separator) }
    }

    private func draw(in context: GraphicsContext, map: LabMapProjection) {
        let wallColor = Color(nsColor: .labelColor)
        let floorColor = Color(nsColor: .controlBackgroundColor)
        let corridor = map.rect(layout.walk.corridor)
        context.fill(Path(corridor), with: .color(.secondary.opacity(0.12)))
        for room in layout.rooms { context.fill(Path(map.rect(room.floor)), with: .color(floorColor)) }
        for wall in layout.walls {
            for solid in wall.solids { context.fill(Path(map.rect(solid)), with: .color(wallColor)) }
        }
        for item in layout.equipment {
            let rect = map.rect(.init(center: item.boxCenter, size: item.boxSize))
            context.fill(Path(rect), with: .color(.secondary.opacity(item.model == nil ? 0.22 : 0.65)))
            if item.id == selection { context.stroke(Path(rect), with: .color(.accentColor), lineWidth: 2) }
        }
        for door in layout.doors {
            var opening = CGRect.null
            for leaf in door.leaves {
                let rect = map.rect(leaf.closedRect)
                opening = opening.union(rect)
                if openParts.contains("room/\(leaf.node)") {
                    context.stroke(Path(rect), with: .color(wallColor), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                } else {
                    context.fill(Path(rect), with: .color(wallColor))
                }
            }
            context.draw(Text(door.id).font(.caption2.bold()), at: CGPoint(x: opening.midX, y: opening.minY - 1), anchor: .bottom)
        }
        func label(_ name: String, in rect: CGRect) {
            let weight: Font.Weight = name == room ? .bold : .regular
            context.draw(Text(name).font(.callout.weight(weight)), at: CGPoint(x: rect.midX, y: rect.midY))
        }
        label("복도", in: corridor)
        for room in layout.rooms { label(room.name, in: map.rect(room.floor)) }

        let location = map.point(walker.position)
        var marker = context
        marker.translateBy(x: location.x, y: location.y)
        marker.rotate(by: .radians(Double(walker.yaw)))
        var arrow = Path()
        arrow.move(to: CGPoint(x: 0, y: -7))
        arrow.addLine(to: CGPoint(x: 6, y: 7))
        arrow.addLine(to: CGPoint(x: -6, y: 7))
        arrow.closeSubpath()
        marker.fill(arrow, with: .color(.accentColor))
        marker.stroke(arrow, with: .color(wallColor), lineWidth: 1)

        let start = CGPoint(x: corridor.minX + 6, y: corridor.maxY - 6)
        var scale = Path()
        scale.move(to: start)
        scale.addLine(to: CGPoint(x: start.x + 5 * map.scale, y: start.y))
        for m in [0, 1, 5] {
            let x = start.x + CGFloat(m) * map.scale
            scale.move(to: CGPoint(x: x, y: start.y - 3))
            scale.addLine(to: CGPoint(x: x, y: start.y + 2))
            if m > 0 { context.draw(Text("\(m) m").font(.caption2), at: CGPoint(x: x, y: start.y - 3), anchor: .bottom) }
        }
        context.stroke(scale, with: .color(wallColor), lineWidth: 1)
    }
}
