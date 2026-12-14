import SwiftUI

@main
struct LabSpaceApp: App {
    #if DEBUG
    private var testAppearance: ColorScheme? {
        switch ProcessInfo.processInfo.environment["LAB_SPACE_APPEARANCE"] {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            LabRoomScreen()
                #if DEBUG
                .preferredColorScheme(testAppearance)
                #endif
        }
        .commands { LabRoomCommands() }
    }
}

/// 실험실 화면이 메뉴에 내보내는 명령. 화면이 준비되지 않았거나 적정 중이면 없습니다.
/// 클로저는 비교할 수 없어, ==가 없으면 화면을 다시 그릴 때마다 메뉴가 다시 만들어져 열린 메뉴의 항목이 옮겨집니다.
/// ==에는 메뉴 제목과 클로저가 값으로 붙잡는 것을 모두 넣습니다.
struct LabRoomActions: Equatable {
    let isWalking: Bool
    let reduceMotion: Bool
    /// 창마다 다릅니다. 같은 모드의 다른 창으로 옮기면 명령도 바뀌어야 합니다.
    let stage: ObjectIdentifier
    let hasTarget: Bool
    let guidance: LabWalkGuidance
    let toggleMap: () -> Void
    let interact: () -> Void
    let useBench: () -> Void
    let toggleMode: () -> Void
    let toggleHelp: () -> Void
    let goToSpawn: () -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.isWalking == b.isWalking && a.reduceMotion == b.reduceMotion && a.stage == b.stage && a.hasTarget == b.hasTarget
    }
}

extension FocusedValues {
    @Entry var labRoomActions: LabRoomActions?
}

/// 글자 키는 LabWalkKeys가 받으므로 제목에만 적습니다.
private struct LabRoomCommands: Commands {
    @FocusedValue(\.labRoomActions) private var room

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(LabWalkController.modeTitle(isWalking: room?.isWalking == true)) { room?.toggleMode() }
                .disabled(room == nil)
            Button("지도 (M)") { room?.toggleMap() }
                .disabled(room == nil)
            Button("단축키 보기 (H)") { room?.toggleHelp() }
                .disabled(room == nil)
        }
        CommandMenu("조작") {
            Button("열기·닫기 (F)") { room?.interact() }
                .disabled(room?.hasTarget != true || room?.guidance.focus?.key == nil)
            Button("적정 시작 (E)") { room?.useBench() }
                .disabled(room?.hasTarget != true || room?.guidance.focus?.nearBench != true)
        }
        CommandMenu("이동") {
            Button("처음 위치로") { room?.goToSpawn() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(room == nil)
        }
    }
}
