import SwiftUI

struct LabInteractionRow: Equatable {
    let key: String
    let action: String
    let name: String
    var blocked = false
}

struct LabInteractionCard: View {
    let rows: [LabInteractionRow]

    private var secondaryText: Color { Color(nsColor: .labelColor).opacity(0.82) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows, id: \.key) { row in
                HStack(spacing: 10) {
                    Text(row.key)
                        .font(.system(.headline, design: .monospaced).bold())
                        .frame(width: 28, height: 28)
                        .overlay { RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 1) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.action).font(.headline)
                            .foregroundStyle(row.blocked ? secondaryText : Color.primary)
                        Text(row.name).font(.callout).foregroundStyle(secondaryText).lineLimit(1)
                    }
                }
            }
        }
        .padding(10)
        .frame(minWidth: 220, maxWidth: 360, alignment: .leading)
        .labPanel()
        .accessibilityRepresentation {
            Text(verbatim: rows.map(\.action).joined(separator: ", "))
                .accessibilityLabel(rows.map { "\($0.key), \($0.action), \($0.name)" }.joined(separator: ". "))
                .accessibilityValue(Text(verbatim: rows.map(\.action).joined(separator: ", ")))
                .accessibilityIdentifier("lab-room-prompt")
        }
    }
}
