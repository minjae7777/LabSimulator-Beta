// LabSimulatorApp.swift
// 멀티플랫폼 단일 타깃 (iOS · iPadOS · macOS 네이티브). Mac Catalyst는 쓰지 않습니다.

import SwiftUI
import SwiftData

@main
struct LabSimulatorApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var syncAccount: RecordSyncAccount
    private let testContainer: ModelContainer?
    private static let models: [any PersistentModel.Type] = [
        ExperimentProgress.self, MeasurementSession.self, Measurement.self, SimulationRun.self
    ]

    init() {
        FontRegistry.registerBundledFonts()
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["LAB_UI_TEST_APPEARANCE"] != nil || env["LAB_UI_TEST_PROJECT_LIBRARY"] != nil
            || env["LAB_UI_TEST_SEED_WEEKS"] != nil {
            _syncAccount = State(initialValue: RecordSyncAccount(client: nil))
            let container: ModelContainer
            if let name = env["LAB_UI_TEST_STORE"].flatMap(UUID.init(uuidString:)) {
                let url = URL.temporaryDirectory.appending(path: "LabSimulator-UI-\(name.uuidString).store")
                container = try! ModelContainer(for: Schema(Self.models), configurations: ModelConfiguration(url: url))
            } else {
                container = try! ModelContainer(for: Schema(Self.models),
                                                configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            }
            UITestSeed.insertProgress(weeks: UITestSeed.weeks(env), into: ModelContext(container))
            testContainer = container
            return
        }
        #endif
        _syncAccount = State(initialValue: RecordSyncAccount())
        testContainer = nil
    }

    private var testAppearance: AppAppearance? {
        #if DEBUG
        ProcessInfo.processInfo.environment["LAB_UI_TEST_APPEARANCE"].flatMap(AppAppearance.init(rawValue:))
        #else
        nil
        #endif
    }

    private var appStorage: UserDefaults {
        #if DEBUG
        if let testID = ProcessInfo.processInfo.environment["LAB_UI_TEST_PROJECT_LIBRARY"],
           let defaults = UserDefaults(suiteName: "LabSimulator.UI.\(testID)") {
            return defaults
        }
        #endif
        return .standard
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let testContainer {
                    appContent.modelContainer(testContainer)
                } else {
                    appContent.modelContainer(for: Self.models)
                }
            }
            .modifier(AppAppearanceModifier(testOverride: testAppearance?.colorScheme))
            .defaultAppStorage(appStorage)
            #if os(macOS)
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1440, height: 900)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .keyboardShortcut("n", modifiers: [.command, .shift])
        .commands {
            LabNavigationCommands()
            AnalysisCommands()
            LocalProjectCommands()
        }
        #endif
    }

    private var appContent: some View {
        RecordSyncScope(account: syncAccount)
        .task(id: scenePhase == .active ? ObjectIdentifier(syncAccount.content) : nil) {
            let cache = syncAccount.content
            guard scenePhase == .active, cache.enabled else { return }
            while !Task.isCancelled {
                await cache.refresh()
                do { try await Task.sleep(for: .seconds(15)) }
                catch { return }
            }
        }
        #if DEBUG && os(iOS)
        .modifier(AnalysisWindowTestWidth())
        #endif
        #if os(macOS)
        .frame(minWidth: 1024, minHeight: 680)
        #endif
    }
}


#if DEBUG && os(iOS)
private struct AnalysisWindowTestWidth: ViewModifier {
    func body(content: Content) -> some View {
        if let value = ProcessInfo.processInfo.environment["LAB_UI_TEST_PORTRAIT_WIDTH"].flatMap(Double.init) {
            GeometryReader { geometry in
                content
                    .frame(width: geometry.size.width < geometry.size.height ? value : geometry.size.width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            content
        }
    }
}
#endif

#if DEBUG
/// DEBUG UI 테스트 전용: 지정한 주차의 기록(ExperimentProgress)만 미리 넣습니다. 값은 비워 둡니다.
enum UITestSeed {
    static func parse(_ text: String?) -> Set<Int> {
        Set((text ?? "").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { (2...13).contains($0) })
    }

    static func weeks(_ env: [String: String]) -> Set<Int> {
        parse(env["LAB_UI_TEST_SEED_WEEKS"]).union(env["LAB_UI_TEST_BENCH"] == nil ? [] : [4])
    }

    static func insertProgress(weeks: Set<Int>, into context: ModelContext) {
        let existing = Set(((try? context.fetch(FetchDescriptor<ExperimentProgress>())) ?? []).map(\.week))
        for week in weeks.subtracting(existing) { context.insert(ExperimentProgress(week: week)) }
        try? context.save()
    }
}
#endif
