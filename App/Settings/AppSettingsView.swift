import SwiftUI

struct AppAppearanceModifier: ViewModifier {
    let testOverride: ColorScheme?
    @AppStorage("app.appearance") private var appearance = AppAppearance.system

    func body(content: Content) -> some View {
        content.preferredColorScheme(testOverride ?? appearance.colorScheme)
    }
}

struct AppSettingsView: View {
    let simulationAvailable: Bool

    @Environment(RecordSyncAccount.self) private var account
    @AppStorage("app.appearance") private var appearance = AppAppearance.system
    @AppStorage("workspace.showTemplates") private var showTemplates = true
    @AppStorage("simulation.dropML") private var dropML = 0.05
    @AppStorage("simulation.maximumFlow") private var maximumFlow = 4.0

    private enum Topic: String, CaseIterable, Identifiable {
        case appearance = "화면"
        case simulation = "적정 시뮬레이터"
        case records = "기록 및 동기화"
        case about = "앱 정보"

        var id: Self { self }
    }

    private var topics: [Topic] {
        Topic.allCases.filter { $0 != .simulation || simulationAvailable }
    }

    var body: some View {
        ScrollViewReader { scroll in
            #if os(macOS)
            HStack(alignment: .top, spacing: 0) {
                contentsIndex(scroll)
                    .padding(.top, DS.Space.s6 + DS.Space.s8)
                contents
            }
            .frame(maxWidth: 940)
            .padding(.horizontal, DS.Space.s4)
            .frame(maxWidth: .infinity, alignment: .top)
            #else
            contents
            #endif
        }
        .background(DS.Palette.workspace)
        .navigationTitle("설정")
        .accessibilityIdentifier("destination-settings")
    }

    private var contents: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                #if os(macOS)
                Text("설정")
                    .font(.system(size: 30, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                #endif
                ForEach(topics) { topic in
                    switch topic {
                    case .appearance: appearanceCard.id(topic)
                    case .simulation: simulationCard.id(topic)
                    case .records: recordsCard.id(topic)
                    case .about: aboutCard.id(topic)
                    }
                }
            }
            .padding(DS.Space.s6)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    #if os(macOS)
    private func contentsIndex(_ scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text("목차")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(topics) { topic in
                Button {
                    scroll.scrollTo(topic, anchor: .top)
                } label: {
                    Text(topic.rawValue)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, DS.Space.s1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.link)
            }
        }
        .frame(width: 150, alignment: .leading)
        .accessibilityIdentifier("settings-contents")
    }
    #endif

    private var appearanceCard: some View {
        card(Topic.appearance.rawValue, icon: "sun-moon") {
            Picker("테마", selection: $appearance) {
                ForEach(AppAppearance.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings-theme")
            Divider()
            Toggle("시작 화면에 실험 템플릿 표시", isOn: $showTemplates)
                .accessibilityIdentifier("settings-show-templates")
        }
    }

    private var simulationCard: some View {
        card(Topic.simulation.rawValue, icon: "droplet") {
            Text("지시약 비교와 산화·환원 적정에 적용합니다. KHP–NaOH 실험대는 회차에 저장된 조건을 사용합니다.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            quantity("한 방울 부피", value: $dropML, range: 0.01...0.20, step: 0.01,
                     decimals: 2, unit: "mL", id: "settings-drop")
            quantity("최대 유량", value: $maximumFlow, range: 0.5...8, step: 0.5,
                     decimals: 1, unit: "mL/s", id: "settings-flow")
            Divider()
            Button("적정 기본값 복원") {
                dropML = 0.05
                maximumFlow = 4.0
            }
            .disabled(dropML == 0.05 && maximumFlow == 4)
            .accessibilityIdentifier("settings-reset-titration")
        }
    }

    private func quantity(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                          step: Double, decimals: Int, unit: String, id: String) -> some View {
        let current = value.wrappedValue
        return LabeledContent(title) {
            HStack(spacing: DS.Space.s2) {
                Text("\(simNumber(current, decimals)) \(unit)")
                    .monospacedDigit()
                    .accessibilityIdentifier(id + "-value")
                Button("\(title) 줄이기", image: .minus) {
                    value.wrappedValue = max(range.lowerBound, ((current - step) / step).rounded() * step)
                }
                .disabled(current <= range.lowerBound)
                .accessibilityIdentifier(id + "-decrease")
                Button("\(title) 늘리기", image: .plus) {
                    value.wrappedValue = min(range.upperBound, ((current + step) / step).rounded() * step)
                }
                .disabled(current >= range.upperBound)
                .accessibilityIdentifier(id + "-increase")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
        }
    }

    private var recordsCard: some View {
        card(Topic.records.rawValue, icon: "hard-drive") {
            LabeledContent("프로젝트와 폴더", value: "이 기기에 저장")
            LabeledContent("새 프로젝트 및 실험대 기록", value: "이 기기에 저장")
            Divider()
            if account.enabled {
                NavigationLink("개인 기록 동기화") { RecordSyncSettings() }
                    .accessibilityIdentifier("settings-record-sync")
            } else {
                LabeledContent("계정 동기화", value: "이 빌드에서 사용 불가")
            }
        }
    }

    private var aboutCard: some View {
        card(Topic.about.rawValue, icon: "info") {
            LabeledContent("앱", value: "LabSimulator")
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
               let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                LabeledContent("버전", value: "\(version) (\(build))")
            }
        }
    }

    private func card(_ title: String, icon: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            Label {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            } icon: {
                Image(icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Palette.accent700)
                    .frame(width: 31, height: 31)
                    .background(DS.Palette.accentTint, in: .rect(cornerRadius: 7))
                    .accessibilityHidden(true)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.s4)
        .background(DS.Palette.workspacePanel, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(DS.Palette.divider)
                .allowsHitTesting(false)
        }
    }
}
