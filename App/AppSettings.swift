import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "시스템"
        case .light: "라이트"
        case .dark: "다크"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct AppSettings: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(RecordSyncAccount.self) private var syncAccount
    @AppStorage("app.appearance") private var appearance = AppAppearance.system
    @AppStorage("simulation.dropML") private var dropML = 0.05
    @AppStorage("simulation.maximumFlow") private var maximumFlow = 4.0
    let simulationAvailable: Bool

    var body: some View {
        Form {
            Section("화면") {
                if typeSize.isAccessibilitySize {
                    ForEach(AppAppearance.allCases, id: \.self) { mode in
                        Button { appearance = mode } label: {
                            HStack {
                                Text(mode.title)
                                Spacer()
                                if appearance == mode { Image("check").accessibilityHidden(true) }
                            }
                            .frame(minHeight: DS.Layout.minimumTarget)
                        }
                        .accessibilityAddTraits(appearance == mode ? .isSelected : [])
                    }
                } else {
                    Picker("화면 모드", selection: $appearance) {
                        ForEach(AppAppearance.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings-theme")
                }
            }

            if syncAccount.enabled {
                Section("기록") {
                    NavigationLink {
                        RecordSyncSettings()
                    } label: {
                        Label("개인 기록 동기화", image: "refresh-cw")
                    }
                }
            }

            if simulationAvailable {
                Section("적정 시뮬레이터") {
                    Stepper("한 방울 \(simNumber(dropML)) mL", value: $dropML, in: 0.01...0.20, step: 0.01)
                    Stepper("최대 유량 \(simNumber(maximumFlow, 1)) mL/s",
                            value: $maximumFlow, in: 0.5...8, step: 0.5)
                }
            }

            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Section("앱 정보") {
                    LabeledContent("버전", value: version)
                }
            }
        }
        .navigationTitle("설정")
        .symbolRenderingMode(.hierarchical)
        .accessibilityIdentifier("destination-settings")
    }
}
