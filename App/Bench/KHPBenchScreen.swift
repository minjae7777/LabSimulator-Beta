// KHPBenchScreen.swift
// 4주차 실험대: Mac 리본·기록 도크와 iPad 도구 레일은 같은 세션을 사용합니다.

import SwiftData
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct KHPBenchScreen: View {
    let mode: BenchMode
    @Environment(\.modelContext) private var modelContext
    @Environment(\.activeExperimentProject) private var project
    @AppStorage("khpBench.sessionID") private var sessionID = ""
    #if os(macOS)
    @Binding var retainedModel: KHPBenchModel?
    private var model: KHPBenchModel? { retainedModel }
    #else
    @State private var model: KHPBenchModel?
    #endif

    var body: some View {
        Group {
            if let model { BenchContent(model: model) } else { BenchTone.app }
        }
        .task {
            guard model == nil else { return }
            let created = KHPBenchModel(container: modelContext.container, mode: mode)
            // 메모리 전용 저장소(UI 검증)에서는 실제 활성 세션 식별자를 건드리지 않습니다.
            if let id = project?.recordID.flatMap(UUID.init(uuidString:)), let project {
                created.start(stored: "", projectID: id, title: project.title) { _ in }
            } else if modelContext.container.configurations.allSatisfy(\.isStoredInMemoryOnly) {
                created.start(stored: "") { _ in }
            } else {
                created.start(stored: sessionID) { sessionID = $0 }
            }
            // 빈 실험대로 시작하면 길을 잃지 않게 설계 모드에서 엽니다.
            if mode.allowsDrip && !created.benchReady { created.setMode(.design) }
            #if DEBUG
            let environment = ProcessInfo.processInfo.environment
            BenchScene.failsPreparation = environment["LAB_UI_TEST_BENCH3D_FAIL"] == "1"
            if let scenario = environment["LAB_UI_TEST_BENCH_SCENARIO"].flatMap(BenchScenario.init) {
                created.load(scenario)
            }
            #endif
            #if os(macOS)
            retainedModel = created
            #else
            model = created
            #endif
        }
        .environment(\.colorScheme, .light)
        .navigationTitle(project?.title ?? "KHP–NaOH 실험대")
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }
}

private struct BenchContent: View {
    @Environment(\.activeExperimentProject) private var project
    @Bindable var model: KHPBenchModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @FocusState private var focused: Bool
    @State private var benchWidth: CGFloat = 1000
    #if os(macOS)
    @State private var keyMonitor: Any?
    @AppStorage("khpBench.macRibbonExpanded") private var ribbonExpanded = true
    @State private var keyboardWindowNumber: Int?
    @State private var workspaceHeight: CGFloat = 800
    #endif
    /// iPad에서 화면이 가로인지. Mac은 항상 false입니다.
    @State private var padLandscape = false
    @State private var portrait = false

    var body: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            desktopBar
            if ribbonExpanded { ribbon }
            bench
            recordDock
            modeTabs
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(BenchTone.app)
                .overlay(alignment: .top) { BenchTone.line.frame(height: 1) }
            #else
            topBar
            HStack(spacing: 0) {
                rail
                bench
            }
            #endif
            statusBar
        }
        .background(BenchTone.app)
        .foregroundStyle(BenchTone.text)
        .focusable()
        .focused($focused)
        .onKeyPress(phases: .down, action: key)
        #if os(macOS)
        .onAppear {
            // 한글 입력 상태에서는 글자 키가 조합으로 넘어가 onKeyPress에 오지 않습니다.
            // V·M은 자판 위치(키 코드)로 받아 입력 소스와 무관하게 동작시킵니다.
            guard keyMonitor == nil else { return }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let tool: KHPBenchModel.Tool? = event.keyCode == 9 ? .select : event.keyCode == 46 ? .move : nil
                guard let tool, let keyboardWindowNumber, event.windowNumber == keyboardWindowNumber,
                      !model.typing, model.draft == nil,
                      event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                      !(event.window?.firstResponder is NSTextView) else { return event }
                model.tool = tool
                return nil
            }
        }
        .background {
            BenchKeyboardWindow { keyboardWindowNumber = $0 }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { workspaceHeight = $0 }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
        // macOS는 Backspace·Delete를 키 입력이 아니라 삭제 명령으로 보냅니다.
        .onDeleteCommand {
            if !model.typing, model.draft == nil, model.cell != nil, tableVisible {
                model.beginEdit(replacing: "")
            }
        }
        #endif
        .background { windowShortcuts }
        .onAppear { focused = true }
        .onChange(of: model.focusRequests) { focused = true }
        #if os(iOS)
        .onGeometryChange(for: Bool.self, of: { $0.size.width > $0.size.height }) {
            padLandscape = $0
            portrait = !$0
        }
        #endif
        .environment(\.benchTouch, padLandscape)
    }

    // MARK: 키보드

    private func key(_ press: KeyPress) -> KeyPress.Result {
        // macOS는 입력칸에서 친 키도 먼저 여기로 옵니다. 입력 중에는 단축키를 넘깁니다.
        guard !model.typing, model.draft == nil else { return .ignored }
        // ⌘V·⌘M 같은 조합 키는 시스템과 메뉴의 것입니다. ⌥숫자는 창 단축키 버튼이 받습니다.
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        // 측정 기록 창에서 칸을 골랐으면 표의 키가 먼저입니다. 표가 쓰지 않는 키(Space·V·M)는 실험대로 넘어갑니다.
        if model.cell != nil, tableVisible, tableKey(press) { return .handled }
        switch press.key {
        case .space where model.mode.allowsDrip: model.addDrop(fast: press.modifiers.contains(.shift))
        case .return where model.mode.allowsDrip: model.recordReading()
        case .escape: model.selection = nil
        case "v", "ㅍ": model.tool = .select
        case "m", "ㅡ": model.tool = .move
        default: return .ignored
        }
        return .handled
    }

    private func tableKey(_ press: KeyPress) -> Bool {
        switch press.key {
        case .upArrow: model.moveCell(rows: -1, columns: 0)
        case .downArrow: model.moveCell(rows: 1, columns: 0)
        case .leftArrow: model.moveCell(rows: 0, columns: -1)
        case .rightArrow: model.moveCell(rows: 0, columns: 1)
        case .tab: model.moveCell(rows: 0, columns: press.modifiers.contains(.shift) ? -1 : 1)
        case .return, KeyEquivalent("\u{F705}"): model.beginEdit() // F705 = F2
        case .delete, .deleteForward: model.beginEdit(replacing: "")
        case .escape: model.select(nil)
        default:
            guard press.modifiers.isDisjoint(with: [.command, .option, .control]),
                  let character = press.characters.first, press.characters.count == 1,
                  character.isASCII, character.isNumber || character == "." else { return false }
            model.beginEdit(replacing: String(character))
        }
        return true
    }

    private var tableVisible: Bool {
        let table = model.state(.table)
        return table.open && !table.collapsed
    }

    private var windowShortcuts: some View {
        ForEach(BenchWindowID.exposed) { id in
            Button(id.title) { model.toggle(id) }
                .keyboardShortcut(KeyEquivalent(Character("\(id.shortcut)")), modifiers: .option)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: 상단

    private var trialMenu: some View {
        Menu {
            ForEach(1...3, id: \.self) { number in
                Button { model.setTrial(number) } label: {
                    Label("\(number)회차", systemImage: number == model.trial ? "checkmark" : "")
                }
            }
        } label: {
            Text("\(model.trial)회차").benchFont(12, .semibold).foregroundStyle(BenchTone.accent)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(BenchTone.selected, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("활성 회차 \(model.trial)회차")
        .accessibilityIdentifier("bench-trial")
    }

    private var modeTabs: some View {
        HStack(spacing: 0) {
            ForEach(BenchMode.exposed, id: \.self) { mode in
                Button(mode.label) { model.setMode(mode) }
                    .buttonStyle(.plain)
                    .benchFont(13, model.mode == mode ? .semibold : .regular)
                    .padding(.horizontal, padLandscape ? 16 : 12).padding(.vertical, padLandscape ? 8 : 4)
                    .background(model.mode == mode ? Color.white : .clear, in: .rect(cornerRadius: 4))
                    .shadow(color: .black.opacity(model.mode == mode ? 0.08 : 0), radius: 1, y: 1)
                    .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
                    .accessibilityIdentifier("bench-mode-\(mode.rawValue)")
            }
        }
        .padding(2)
        .background(BenchTone.app, in: .rect(cornerRadius: 6))
        .fixedSize() // 좁은 폭에서 모드 이름이 세로로 꺾이지 않게 합니다. 제목이 먼저 줄어듭니다.
    }

    @ViewBuilder
    private var viewMenus: some View {
        #if DEBUG
        Menu("상황") {
            Section("검증 시나리오 · 격리 저장소") {
                ForEach(BenchScenario.allCases, id: \.self) { scenario in
                    Button(scenario.label) { model.load(scenario) }
                }
            }
        }
        .accessibilityIdentifier("bench-scenario")
        #endif
        Menu("레이아웃") {
            Section("저장된 레이아웃") {
                ForEach(BenchPreset.exposed, id: \.self) { preset in
                    Button { model.apply(preset) } label: {
                        Label(preset.label, systemImage: model.preset == preset ? "checkmark" : "")
                    }
                }
            }
            Button("모든 창 접기") { model.collapseAll() }
            Button("실험대만 보기") { model.closeAll() }
        }
        Menu("+ 보기 추가") {
            Section("보기 — 여러 개를 띄워 겹치거나 옮길 수 있습니다") {
                ForEach(BenchWindowID.exposed) { id in
                    Button { model.toggle(id) } label: {
                        Label("\(id.title)  ⌥\(id.shortcut)", systemImage: model.state(id).open ? "checkmark" : "")
                    }
                }
            }
        }
        .accessibilityIdentifier("bench-views")
    }

    #if os(macOS)
    private var desktopBar: some View {
        HStack(spacing: 10) {
            Text(project?.title ?? "KHP–NaOH 표준화")
                .benchFont(14, .semibold).lineLimit(1)
                .accessibilityIdentifier("bench-path")
            trialMenu
            Spacer()
            viewMenus
            Button {
                ribbonExpanded.toggle()
            } label: {
                Label(ribbonExpanded ? "리본 접기" : "리본 펼치기",
                      image: ribbonExpanded ? "chevron-up" : "chevron-down")
            }
            .accessibilityIdentifier("bench-ribbon-toggle")
        }
        .benchFont(13)
        .menuStyle(.button)
        .padding(.horizontal, 12).frame(height: 40)
        .background(.white)
        .overlay(alignment: .bottom) { BenchTone.line.frame(height: 1) }
    }

    private var ribbon: some View {
        HStack(spacing: 12) {
            ribbonGroup("적정") {
                ribbonButton("한 방울", icon: "droplet", id: "bench-ribbon-drop") { model.addDrop(fast: false) }
                    .disabled(!model.mode.allowsDrip || model.drip.isLimited)
                ribbonButton("눈금 확대", icon: "ruler", id: "bench-ribbon-zoom", selected: model.state(.zoom).open) {
                    model.toggle(.zoom)
                }
            }
            Divider()
            ribbonGroup("기록") {
                ribbonButton(model.hasInitial ? "종말 기록" : "초기 기록", icon: "circle-check",
                             id: "bench-ribbon-record") { model.recordReading() }
                    .disabled(!model.mode.allowsDrip)
                    .accessibilityHint("모의 눈금을 기록합니다")
                ribbonButton("조작 이력", icon: "list", id: "bench-ribbon-history") { model.open(.steps) }
                ribbonButton("기록 도크", icon: "table", id: "bench-ribbon-dock", selected: tableVisible) {
                    toggleDock()
                }
            }
            Divider()
            ribbonGroup("보기") {
                ribbonButton("선택", icon: "mouse-pointer", id: "bench-tool-선택",
                             selected: model.mode != .design && model.tool == .select) { model.tool = .select }
                ribbonButton("이동", icon: "hand", id: "bench-tool-이동",
                             selected: model.mode == .design || model.tool == .move) { model.tool = .move }
                ribbonButton("정면", icon: "box", id: "bench-tool-정면") { model.look(.front) }
                ribbonButton("위", icon: "layers", id: "bench-tool-위") { model.look(.top) }
                ribbonButton("뷰렛", icon: "scan", id: "bench-tool-눈금") { model.look(.burette) }
                ribbonButton("시료", icon: "circle-dot", id: "bench-tool-시료") { model.look(.flask) }
            }
            Divider()
            ribbonGroup("준비") {
                ribbonButton("기구", icon: "flask-conical", id: "bench-tool-기구") { model.showCabinet(.equipment) }
                ribbonButton("시약", icon: "test-tubes", id: "bench-tool-시약") { model.showCabinet(.reagent) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 68)
        .background(.white)
        .overlay(alignment: .bottom) { BenchTone.line.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bench-ribbon")
    }

    private func ribbonGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 3, content: content)
            Text(title).benchFont(10).foregroundStyle(BenchTone.muted)
        }
        .fixedSize()
    }

    private func ribbonButton(_ title: String, icon: String, id: String, selected: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(icon).accessibilityHidden(true).font(.system(size: 16)).symbolRenderingMode(.hierarchical)
                Text(title).benchFont(11, .medium).lineLimit(1)
            }
            .frame(width: 52, height: 39)
            .foregroundStyle(selected ? BenchTone.accent : BenchTone.text)
            .background(selected ? BenchTone.selected : .clear, in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func toggleDock() {
        if tableVisible {
            model.toggleCollapse(.table, benchWidth: benchWidth)
        } else {
            model.open(.table)
        }
    }

    private var recordDock: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: toggleDock) {
                    Label("측정 기록", image: tableVisible ? "chevron-down" : "chevron-right")
                }
                .accessibilityLabel(tableVisible ? "측정 기록 도크 접기" : "측정 기록 도크 펼치기")
                .accessibilityIdentifier("bench-dock-toggle")
                BenchOriginBadge(origin: .measured)
                Text("모의 기록과 별도로 저장").benchFont(12).foregroundStyle(BenchTone.muted)
                Spacer()
                if tableVisible {
                    Button { model.close(.table) } label: { Image("x") }
                        .accessibilityLabel("측정 기록 닫기")
                        .accessibilityIdentifier("bench-window-close-table")
                }
            }
            .padding(.horizontal, 12).frame(height: 32)
            .overlay(alignment: .bottom) { BenchTone.line.frame(height: 1) }
            if tableVisible {
                ScrollView {
                    BenchTableWindow(model: model, docked: true)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                }
                .defaultScrollAnchor(.top)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(252, workspaceHeight * 0.28))
                .accessibilityIdentifier("bench-dock-content")
            }
        }
        .benchFont(13)
        .background(.white)
        .overlay(alignment: .top) { BenchTone.line.frame(height: 1) }
    }
    #else
    private var topBar: some View {
        HStack(spacing: 12) {
            #if os(iOS)
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.plain)
                .accessibilityLabel("실험으로 돌아가기")
                .accessibilityIdentifier("bench-back")
            #endif
            Text("LabSimulator").benchFont(15, .bold).fixedSize()
            // 기본 프로젝트는 좁은 iPad 화면에서 실험 약칭을 표시합니다.
            let compact = sizeClass == .compact || portrait || benchWidth < BenchWindowLayout.narrowWidth
            let title = compact && (project == nil || project?.title == "표준용액의 제조와 표준화")
                ? "KHP–NaOH" : project?.title ?? "KHP–NaOH 표준화"
            Text(title).fontWeight(.semibold)
                .benchFont(13)
                .lineLimit(1)
                .accessibilityIdentifier("bench-path")
            trialMenu
            modeTabs

            Spacer(minLength: 0)
            viewMenus
        }
        .benchFont(13)
        .menuStyle(.button)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 16).padding(.trailing, 12)
        .frame(height: 48)
        .background(.white)
        .overlay(alignment: .bottom) { BenchTone.line.frame(height: 1) }
        .dynamicTypeSize(.large) // 높이가 고정인 막대는 기본 크기로 둡니다. 창 본문이 커집니다.
    }

    // MARK: 도구 레일

    private var rail: some View {
        VStack(spacing: 4) {
            railButton("선택", "cursorarrow", key: "V", on: model.mode != .design && model.tool == .select,
                       hint: "선택 (V)") { model.tool = .select }
            railButton("이동", "hand.draw", key: "M", on: model.mode == .design || model.tool == .move,
                       hint: "기구 이동 (M)") { model.tool = .move }
            Spacer().frame(height: 6)
            railButton("정면", "cube", hint: "정면 시점") { model.look(.front) }
            railButton("위", "square.3.layers.3d.top.filled", hint: "위에서 보기") { model.look(.top) }
            railButton("눈금", "ruler", hint: "뷰렛 눈금 가까이") { model.look(.burette) }
            railButton("시료", "drop", hint: "플라스크 가까이") { model.look(.flask) }
            Spacer().frame(height: 6)
            railButton("기구", "flask", hint: "기구장 (기구 탭 열기)") { model.showCabinet(.equipment) }
            railButton("시약", "testtube.2", hint: "시약장 (시약 탭 열기)") { model.showCabinet(.reagent) }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .frame(width: 56)
        .background(.white)
        .overlay(alignment: .trailing) { BenchTone.line.frame(width: 1) }
        .dynamicTypeSize(.large)
    }

    private func railButton(_ title: String, _ symbol: String, key: String? = nil, on: Bool = false,
                            hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 15)).symbolRenderingMode(.hierarchical)
                Text(key.map { "\(title) \($0)" } ?? title).font(.system(size: 9, weight: .medium))
            }
            .frame(width: 42, height: 42)
            .foregroundStyle(on ? BenchTone.accent : BenchTone.text)
            .background(on ? BenchTone.selected : .clear, in: .rect(cornerRadius: 6))
            .overlay { if on { RoundedRectangle(cornerRadius: 6).stroke(BenchTone.accent, lineWidth: 1.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(hint)
        .accessibilityLabel(hint)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("bench-tool-\(title)")
    }

    #endif

    // MARK: 실험대

    private var bench: some View {
        VStack(spacing: 0) {
            banner.frame(maxWidth: .infinity).padding(8).dynamicTypeSize(.large)
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    if model.sceneFailed {
                        ContentUnavailableView("3D 실험대를 불러오지 못했습니다", image: "box",
                                               description: Text("창의 눈금과 기록 조작은 그대로 쓸 수 있습니다"))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(BenchTone.bench)
                    } else {
                        KHPBenchScene3D(model: model)
                    }
                    #if os(macOS)
                    let windows = model.openWindows.filter { $0 != .table }
                    #else
                    let windows = model.openWindows
                    #endif
                    ForEach(windows) { id in
                        BenchWindowFrame(model: model, id: id, bench: proxy.size)
                    }
                    if let toast = model.toast {
                        Text(toast.text).benchFont(13, .medium).foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(BenchTone.text, in: .capsule)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 16)
                            .allowsHitTesting(false)
                            .zIndex(1e9) // 떠 있는 창보다 위
                            .accessibilityIdentifier("bench-toast")
                            .task(id: toast.id) {
                                try? await Task.sleep(for: .milliseconds(2600))
                                model.clearToast(toast.id)
                            }
                    }
                }
                .coordinateSpace(.named("bench"))
                .clipped()
                .onChange(of: proxy.size.width, initial: true) { benchWidth = proxy.size.width }
                .onChange(of: model.toast?.id) {
                    if let text = model.toast?.text { AccessibilityNotification.Announcement(text).post() }
                }
            }
        }
    }

    @ViewBuilder
    private var banner: some View {
        let content: (head: String, text: String, button: String?, warn: Bool, action: () -> Void) = {
            switch model.banner {
            case .design(let placed):
                let done = placed == BenchItem.placed.count
                return ("배치 \(placed)/8", done ? "모든 기구가 계획 위치에 있습니다" : "기구를 점선 원으로 옮기거나 자동 배치하세요",
                        done ? nil : "자동 배치", false, { model.arrange(onShelf: false) })
            case .unplaced(let placed):
                return ("배치 \(placed)/8", "기구를 모두 놓아야 적정을 시작할 수 있습니다", "실험 설계 열기", true, { model.setMode(.design) })
            case .analysis:
                return ("분석", "그래프의 점을 누르면 연결된 원본 기록이 강조됩니다", "측정 기록 보기", false,
                        { model.open(.table) })
            case .limit:
                return ("! 멈춤", "뷰렛 한도 — 확대 눈금 창에서 다음 행동을 고르세요", "창 열기", true, { model.open(.zoom) })
            case .recorded(let trial):
                return ("단계 7/7", "\(trial)회차 모의 종말 눈금 기록 완료 · \(model.recordedFinal ?? "") mL", nil, false, {})
            case .step(1):
                return ("단계 1/7", "뷰렛을 NaOH로 헹굽니다", "헹굼 수행", false, { model.rinse() })
            case .step(2):
                return ("단계 2/7", "NaOH를 채우고 꼭지 아래 기포를 뺍니다", "채우기·기포 제거", false, { model.fill() })
            case .step(3):
                return ("단계 3/7", "뷰렛 눈금을 맞추고 초기 눈금을 기록합니다", "초기 눈금 기록 · ⏎", false, { model.recordReading() })
            case .step(4):
                return ("단계 4/7", "24 mL 근처까지 빠르게 적가합니다", "빠르게 · ⇧Space", false, { model.addDrop(fast: true) })
            case .step(let step):
                return ("단계 \(step)/7", "한 방울씩 더하고 30초 동안 색을 봅니다", "한 방울 · Space", false, { model.addDrop(fast: false) })
            }
        }()
        HStack(spacing: 10) {
            Text(content.head).benchFont(12, .bold).foregroundStyle(content.warn ? BenchTone.warning : BenchTone.accent)
            Text(content.text).benchFont(13)
            if let button = content.button {
                Button(button, action: content.action)
                    .buttonStyle(.plain)
                    .benchFont(12, .semibold).foregroundStyle(.white)
                    .padding(.horizontal, padLandscape ? 14 : 10).padding(.vertical, padLandscape ? 15 : 4)
                    .background(BenchTone.accent, in: .capsule)
                    .accessibilityIdentifier("bench-banner-action")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(.white, in: .capsule)
        .overlay { Capsule().stroke(content.warn ? BenchTone.warning : BenchTone.line) }
        .shadow(color: .black.opacity(0.04), radius: 7, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bench-banner")
    }

    // MARK: 상태 바

    private var statusBar: some View {
        HStack(spacing: 18) {
            Text("선택 \(BenchItem.find(model.selection)?.name ?? "없음")")
            Text("눈금 \(BenchDrip.text(model.drip.readingCS)) mL").accessibilityIdentifier("bench-status-reading")
            Text("가한 부피 \(model.addedCS.map(BenchDrip.text) ?? "—") mL")
            Text(model.canMoveItems ? "끌어서 옮기기 · 빈 곳 끌기 회전 · 휠/핀치 확대"
                 : "클릭 선택 · 빈 곳 끌기 회전 · Space 한 방울 · ⏎ 기록 · ⌥1–8 창")
                .foregroundStyle(BenchTone.muted).lineLimit(1)
                .accessibilityIdentifier("bench-status-hint")
            Spacer(minLength: 0)
            Group {
                if model.saveFailed {
                    Text("! 저장 실패 · 이전 값 유지").foregroundStyle(BenchTone.warning)
                } else if let time = model.savedAt {
                    Text("저장됨 \(time.formatted(date: .omitted, time: .standard)) · 저장된 값 \(model.storedValueCount)")
                } else {
                    Text("아직 저장한 값 없음")
                }
            }
            .accessibilityIdentifier("bench-status-save")
            Text("이 기기에만 저장").foregroundStyle(BenchTone.muted)
        }
        .benchFont(12)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(.white)
        .overlay(alignment: .top) { BenchTone.line.frame(height: 1) }
        .dynamicTypeSize(.large)
    }
}

#if os(macOS)
private struct BenchKeyboardWindow: NSViewRepresentable {
    var update: (Int?) -> Void

    func makeNSView(context: Context) -> WindowReader {
        let view = WindowReader()
        view.update = update
        return view
    }

    func updateNSView(_ view: WindowReader, context: Context) { view.update = update }

    final class WindowReader: NSView {
        var update: ((Int?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                update?(window?.windowNumber)
            }
        }
    }
}
#endif
