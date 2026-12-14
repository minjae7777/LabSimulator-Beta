import ChemCore
import SwiftUI

struct TitrationErrorControls: View {
    @Binding var errors: TitrationErrors
    let showsBalance: Bool
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("오차 원인", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Toggle("종말점 초과", isOn: Binding(get: { errors.extraDrops > 0 },
                                                   set: { errors.extraDrops = $0 ? 1 : 0 }))
                    .accessibilityIdentifier("sim-error-extra")
                if errors.extraDrops > 0 {
                    Stepper("+\(errors.extraDrops) 방울", value: $errors.extraDrops, in: 1...20)
                }
                Toggle("메니스커스 시차", isOn: enabled(\.parallaxML, initial: 0.10))
                if errors.parallaxML != 0 {
                    Picker("시선", selection: Binding(get: { errors.parallaxML < 0 }, set: {
                        errors.parallaxML = abs(errors.parallaxML) * ($0 ? -1 : 1)
                    })) {
                        Text("위에서").tag(true)
                        Text("아래에서").tag(false)
                    }
                    Stepper("시차 \(simNumber(abs(errors.parallaxML))) mL",
                            value: Binding(get: { abs(errors.parallaxML) }, set: {
                                errors.parallaxML = $0 * (errors.parallaxML < 0 ? -1 : 1)
                            }), in: 0.01...1, step: 0.01)
                }
                Toggle("뷰렛 기포", isOn: enabled(\.bubbleML, initial: 0.15))
                if errors.bubbleML > 0 {
                    Stepper("기포 부피 \(simNumber(errors.bubbleML)) mL",
                            value: $errors.bubbleML, in: 0.01...1, step: 0.01)
                }
                if showsBalance {
                    Toggle("저울 분해능 · 0.1 g", isOn: $errors.roundedBalance)
                        .accessibilityIdentifier("sim-error-balance")
                }
            }
            .padding(.vertical, DS.Space.s1)
        }
        .padding(DS.Space.s2)
        .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
    }

    private func enabled(_ keyPath: WritableKeyPath<TitrationErrors, Double>, initial: Double) -> Binding<Bool> {
        Binding(get: { errors[keyPath: keyPath] != 0 }, set: { errors[keyPath: keyPath] = $0 ? initial : 0 })
    }
}
