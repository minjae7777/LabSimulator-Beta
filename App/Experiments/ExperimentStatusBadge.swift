import SwiftUI

struct ExperimentStatusBadge: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let status: ExperimentSchedule.Status

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                Text(status.rawValue)
            } else {
                Label(status.rawValue, image: icon)
                    .symbolRenderingMode(.hierarchical)
            }
        }
            .dsFont(DS.TypeScale.tag)
            .padding(.vertical, DS.Space.tagY)
            .padding(.horizontal, DS.Space.s2)
            .foregroundStyle(emphasized ? DS.Palette.accent700 : DS.Palette.text)
            .background(emphasized ? DS.Palette.accentTint : DS.Palette.surface,
                        in: .rect(cornerRadius: DS.Radius.md))
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
    }

    private var icon: String {
        switch status {
        case .completed: "check"
        case .today: "calendar"
        case .rehearsed: "flask-conical"
        case .planned: "clock"
        }
    }

    private var emphasized: Bool { status == .today || status == .rehearsed }
}
