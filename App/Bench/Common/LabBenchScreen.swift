// LabBenchScreen.swift
// 데이터 주도 공통 실험대(2D). 상단 바 · 도구 레일 · 실험대 · 상태 표시줄 골격과 창 배치 로직은 4주차 실험대(KHPBenchScreen)와 같고,
// 창의 틀은 LabBenchModel을 받는 것만 다릅니다.

import SwiftData
import SwiftUI

struct LabBenchScreen: View {
    let definition: LabBenchDefinition
    @Environment(\.modelContext) private var modelContext
    @Environment(\.activeExperimentProject) private var project
    @State private var model: LabBenchModel?

    var body: some View {
        Group {
            if let model { LabBenchContent(model: model) } else { BenchTone.app }
        }
        .task {
            guard model == nil else { return }
            #if DEBUG
            BenchScene.failsPreparation = ProcessInfo.processInfo.environment["LAB_UI_TEST_BENCH3D_FAIL"] == "1"
            #endif
            model = LabBenchModel(definition: definition, container: modelContext.container,
                                  projectID: project?.recordID.flatMap(UUID.init(uuidString:)),
                                  title: project?.title ?? definition.title)
        }
        .environment(\.colorScheme, .light)
        .navigationTitle(project?.title ?? definition.title)
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }
}

extension LabBenchColor {
    var swiftUI: Color { Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }
}

struct LabBenchContent: View {
    let model: LabBenchModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var padLandscape = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                rail
                bench
            }
            statusBar
        }
        .background(BenchTone.app)
        .foregroundStyle(BenchTone.text)
        #if os(iOS)
        .onGeometryChange(for: Bool.self, of: { $0.size.width > $0.size.height }) { padLandscape = $0 }
        #endif
        .environment(\.benchTouch, padLandscape)
        .onChange(of: reduceMotion, initial: true) { _, value in model.stepwiseMotion = value }
        // 화면을 떠나거나 앱이 비활성화되면 꼭지를 닫고 저장합니다.
        .onDisappear { model.pauseFlow() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.pauseFlow() } }
    }

    // MARK: 상단 바

    private var topBar: some View {
        let definition = model.definition
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                #if os(iOS)
                Button { dismiss() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("실험으로 돌아가기")
                    .accessibilityIdentifier("lab-bench-back")
                #endif
                Text(definition.title)
                    .benchFont(14, .semibold).lineLimit(2)
                    .accessibilityIdentifier("lab-bench-title")
                SourceBadge(source: definition.basis, needsConfirmation: false)
                    .accessibilityLabel("근거 \(definition.basis.badgeTitle ?? ""), \(definition.basisDetail)")
                Spacer(minLength: 0)
            }
            if definition.estimated {
                Text("교육용 추정값 · 실제 실험 조건이나 측정값이 아닙니다")
                    .benchFont(12, .semibold).foregroundStyle(BenchTone.warning)
                    .accessibilityIdentifier("lab-bench-estimated")
            }
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(.white)
        .overlay(alignment: .bottom) { BenchTone.line.frame(height: 1) }
    }

    // MARK: 도구 레일

    private var rail: some View {
        VStack(spacing: 4) {
            railButton(.cabinet, "보관함", "flask-conical", id: "lab-bench-cabinet")
            railButton(.steps, "절차", "list-ordered", id: "lab-bench-steps")
            railButton(.operate, "조작", "pointer", id: "lab-bench-operate")
            railButton(.record, "기록", "table", id: "lab-bench-record")
            Spacer().frame(height: 6)
            lookButton("정면", "box", .front, id: "lab-bench-view-front")
            lookButton("위", "layers", .top, id: "lab-bench-view-top")
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .frame(width: 56)
        .background(.white)
        .overlay(alignment: .trailing) { BenchTone.line.frame(width: 1) }
        .dynamicTypeSize(.large)
    }

    private func lookButton(_ title: String, _ symbol: String, _ preset: BenchCamera.Preset, id: String) -> some View {
        Button { model.look(preset) } label: {
            VStack(spacing: 2) {
                Image(symbol).font(.system(size: 15)).symbolRenderingMode(.hierarchical)
                Text(title).font(.system(size: 9, weight: .medium))
            }
            .frame(width: 42, height: padLandscape ? 44 : 42)
            .foregroundStyle(BenchTone.text)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) 시점으로 보기")
        .accessibilityIdentifier(id)
    }

    private func railButton(_ window: LabBenchWindow, _ title: String, _ symbol: String, id: String) -> some View {
        let on = model.windowState(window).open
        return Button { model.toggleWindow(window) } label: {
            VStack(spacing: 2) {
                Image(symbol).font(.system(size: 15)).symbolRenderingMode(.hierarchical)
                Text(title).font(.system(size: 9, weight: .medium))
            }
            .frame(width: 42, height: padLandscape ? 44 : 42)
            .foregroundStyle(on ? BenchTone.accent : BenchTone.text)
            .background(on ? BenchTone.selected : .clear, in: .rect(cornerRadius: 6))
            .overlay { if on { RoundedRectangle(cornerRadius: 6).stroke(BenchTone.accent, lineWidth: 1.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(window.title) 창 \(on ? "닫기" : "열기")")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    // MARK: 실험대

    private var bench: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                BenchTone.bench
                // 유량이 흐르거나 탁도가 올라가는 동안에만 시계가 돌며, 장면과 용기 상태가 그 시각의 값을 반영합니다.
                TimelineView(.animation(minimumInterval: 0.15, paused: !model.animating)) { timeline in
                    ZStack(alignment: .topLeading) {
                        if model.sceneFailed {
                            // 3D 장면을 준비하지 못하면 2D 실험대(썸네일 격자 + 용기)로 대신합니다.
                            surface(size: proxy.size, date: timeline.date)
                        } else {
                            LabBenchScene3D(model: model, date: timeline.date)
                            if model.state.placed.isEmpty { emptyPrompt.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
                            vesselStatus(date: timeline.date)
                        }
                    }
                    .onChange(of: timeline.date) { _, date in model.tick(at: date) }
                }
                ForEach(model.openWindows) { id in
                    LabBenchWindowFrame(model: model, id: id, bench: proxy.size)
                }
                if let toast = model.toast {
                    Text(toast.text).benchFont(13, .medium).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(BenchTone.text, in: .rect(cornerRadius: 16))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, model.sceneFailed || model.displayVessels.isEmpty ? 16 : 84)
                        .allowsHitTesting(false)
                        .zIndex(1e9)
                        .accessibilityIdentifier("lab-bench-toast")
                        .task(id: toast.id) {
                            try? await Task.sleep(for: .milliseconds(2600))
                            model.clearToast(toast.id)
                        }
                }
            }
            .coordinateSpace(.named("bench"))
            .clipped()
            .onChange(of: model.toast?.id) {
                if let text = model.toast?.text { AccessibilityNotification.Announcement(text).post() }
            }
        }
    }

    private func surface(size: CGSize, date: Date) -> some View {
        let vessels = model.vessels(at: date)
        // 용기는 열린 보관함(왼쪽)과 절차(오른쪽) 창 사이의 가운데 열에 둡니다. 남는 폭이 너무 좁으면 가리지 않는 배치를 포기합니다.
        var left: CGFloat = model.windowState(.cabinet).open ? BenchWindowID.cabinet.width + 16 : 0
        var right: CGFloat = model.windowState(.steps).open ? BenchWindowID.steps.width + 16 : 0
        if size.width - left - right < 200 { (left, right) = (0, 0) }
        return ScrollView {
            VStack(spacing: 24) {
                if model.state.placed.isEmpty {
                    emptyPrompt
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 12) {
                        ForEach(model.placedItems) { item in
                            Button { model.select(item.id) } label: {
                                VStack(spacing: 4) {
                                    LabBenchThumb(item: item).frame(width: 44, height: 44)
                                    Text(item.name).benchFont(11).multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(item.name), 실험대에 있음. 선택해 조작")
                            .accessibilityIdentifier("lab-bench-placed-\(item.id)")
                        }
                    }
                    .padding(.top, 72)
                }
                Spacer(minLength: 0)
                if !vessels.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(alignment: .bottom, spacing: 18) {
                            ForEach(vessels) { LabBenchVesselView(vessel: $0) }
                        }
                        .padding(.horizontal, 4)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .accessibilityIdentifier("lab-bench-vessels")
                }
            }
            .padding(16)
            .padding(.leading, left).padding(.trailing, right)
            .frame(maxWidth: .infinity, minHeight: size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var emptyPrompt: some View {
        VStack(spacing: 10) {
            Image("inbox").accessibilityHidden(true).font(.system(size: 34)).foregroundStyle(BenchTone.disabled)
            Text("보관함에서 기구를 놓으세요").benchFont(16, .semibold)
            Button("보관함 열기") { model.open(.cabinet) }
                .buttonStyle(BenchButton(kind: .primary))
                .frame(maxWidth: 200)
                .accessibilityIdentifier("lab-bench-empty-open")
        }
        .accessibilityElement(children: .contain)
        .padding(.top, 72)
    }

    /// 3D 장면과 별개로 용기의 색 이름·탁도·pH 같은 글자 정보를 항상 보여 줍니다.
    @ViewBuilder
    private func vesselStatus(date: Date) -> some View {
        let vessels = model.vessels(at: date)
        if !vessels.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                caption("용기 상태")
                ScrollView(.horizontal) {
                    LabBenchVesselStatusRow(vessels: vessels)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.92))
            .overlay(alignment: .top) { BenchTone.line.frame(height: 1) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .accessibilityIdentifier("lab-bench-vessels")
        }
    }

    // MARK: 상태 표시줄

    private var statusBar: some View {
        let progress = model.progress
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { statusItems(progress) }
            VStack(alignment: .leading, spacing: 2) { statusItems(progress) }
        }
        .benchFont(12)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .background(.white)
        .overlay(alignment: .top) { BenchTone.line.frame(height: 1) }
    }

    @ViewBuilder
    private func statusItems(_ progress: (current: Int, total: Int)) -> some View {
        Text(model.definition.hasProcedure ? "단계 \(progress.current)/\(progress.total)\(model.complete ? " · 필수 단계 완료" : "")" : "절차 없음")
            .accessibilityIdentifier("lab-bench-status-step")
        Text("실험대 \(model.state.placed.count)/\(model.definition.items.count)개")
        Group {
            if model.saveFailed {
                Text("! 저장 실패 · 이전 값 유지").foregroundStyle(BenchTone.warning)
            } else if let time = model.savedAt {
                Text("저장됨 \(time.formatted(date: .omitted, time: .standard))")
            } else {
                Text("아직 저장한 값 없음")
            }
        }
        .accessibilityIdentifier("lab-bench-status-save")
        Text("이 기기에만 저장 · 모의 기록").foregroundStyle(BenchTone.muted)
    }
}

// MARK: - 용기와 썸네일

/// 하단 "용기 상태" 줄의 내용(스크롤 밖). 색 이름·탁도·pH를 글자로 전합니다.
struct LabBenchVesselStatusRow: View {
    let vessels: [LabBenchVessel]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(vessels) { vessel in
                VStack(alignment: .leading, spacing: 2) {
                    Text(vessel.label).benchFont(12, .semibold)
                    Text("\(vessel.colorName) · \(vessel.turbidityText)").benchFont(11).foregroundStyle(BenchTone.muted)
                    if vessel.preview { Text("미리보기 · 아직 수행하지 않음").benchFont(11, .semibold).foregroundStyle(BenchTone.warning) }
                    if vessel.estimated { SourceBadge(source: .appDefault, needsConfirmation: false) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(vessel.label), \(vessel.colorName), \(vessel.turbidityText)\(vessel.estimated ? ", 앱 기본값 추정" : "")\(vessel.preview ? ", 미리보기 아직 수행하지 않음" : "")")
            }
        }
    }
}

private struct LabBenchThumb: View {
    let item: LabBenchItem

    var body: some View {
        Group {
            switch item.thumbnail {
            case .asset(let name): Image(name).resizable().scaledToFit()
            case .symbol(let name):
                Image(name).symbolRenderingMode(.hierarchical).resizable().scaledToFit()
                    .padding(8).foregroundStyle(BenchTone.muted)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct LabBenchVesselView: View {
    let vessel: LabBenchVessel

    var body: some View {
        let tube = vessel.shape != .beaker
        let shape = AnyShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: tube ? 18 : 8,
                                                    bottomTrailingRadius: tube ? 18 : 8, topTrailingRadius: 3))
        VStack(spacing: 4) {
            ZStack(alignment: .bottom) {
                vessel.color.swiftUI.opacity(vessel.cloudy ? 0.95 : 0.75)
                if vessel.cloudy { Color.white.opacity(0.3) }
                if vessel.precipitate { Color.white.opacity(0.95).frame(height: 16) }
            }
            .clipShape(shape)
            .overlay { shape.stroke(BenchTone.muted, lineWidth: 1.5) }
            .frame(width: tube ? 34 : 84, height: tube ? 104 : 84)
            Text(vessel.label).benchFont(12, .semibold).multilineTextAlignment(.center)
            Text("\(vessel.colorName) · \(vessel.turbidityText)")
                .benchFont(11).foregroundStyle(BenchTone.muted).multilineTextAlignment(.center)
            if vessel.preview {
                Text("미리보기 · 아직 수행하지 않음").benchFont(11, .semibold).foregroundStyle(BenchTone.warning)
            }
            if vessel.estimated { SourceBadge(source: .appDefault, needsConfirmation: false) }
        }
        .frame(minWidth: 92)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(vessel.label), \(vessel.colorName), \(vessel.turbidityText)\(vessel.estimated ? ", 앱 기본값 추정" : "")\(vessel.preview ? ", 미리보기 아직 수행하지 않음" : "")")
    }
}

// MARK: - 창 틀

private struct LabBenchWindowFrame: View {
    let model: LabBenchModel
    let id: LabBenchWindow
    let bench: CGSize
    @Environment(\.benchTouch) private var touch
    @State private var dragStart: CGPoint?
    @State private var contentHeight: CGFloat = 0
    @State private var hovered = false

    var body: some View {
        let barHeight = BenchWindowLayout.titleBar + (touch ? 10 : 0)
        let state = model.windowState(id)
        let width = BenchWindowLayout.width(id.layoutID, bench: bench)
        let origin = BenchWindowLayout.origin(state.origin, width: width, bench: bench)
        let collapsed = BenchWindowLayout.collapsed(state, id: id.layoutID, benchWidth: bench.width)

        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(id.title).benchFont(12, .semibold)
                Spacer(minLength: 0)
                titleButton(collapsed ? "plus" : "minus", collapsed ? "\(id.title) 펼치기" : "\(id.title) 접기") {
                    model.toggleCollapse(id, benchWidth: bench.width)
                }
                titleButton("x", "\(id.title) 닫기") { model.close(id) }
                    .accessibilityIdentifier("lab-bench-window-close-\(id.rawValue)")
            }
            .padding(.leading, 12).padding(.trailing, 5)
            .frame(height: barHeight)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("bench"))
                .onChanged { value in
                    let start = dragStart ?? origin
                    dragStart = start
                    model.front(id)
                    model.move(id, to: BenchWindowLayout.origin(
                        CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height),
                        width: width, bench: bench))
                }
                .onEnded { _ in dragStart = nil })
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)

            if !collapsed {
                BenchTone.line.frame(height: 1)
                ScrollView {
                    content.padding(12)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight, max(0, BenchWindowLayout.bodyHeight(originY: origin.y, bench: bench) - (barHeight - BenchWindowLayout.titleBar))))
            }
        }
        .frame(width: width)
        .background(.white, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(BenchTone.line) }
        .shadow(color: .black.opacity(0.05), radius: 26, y: 23)
        .shadow(color: .black.opacity(0.04), radius: 14, y: 14)
        .shadow(color: .black.opacity(0.02), radius: 4, y: 3)
        .simultaneousGesture(TapGesture().onEnded { model.front(id) })
        .onHover { inside in
            guard inside != hovered else { return }
            hovered = inside
            BenchHover.windows += inside ? 1 : -1
        }
        .onDisappear { if hovered { BenchHover.windows -= 1 } }
        .offset(x: origin.x, y: origin.y)
        .zIndex(Double(state.z))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(id.title)
        .accessibilityIdentifier(id.identifier)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func titleButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(symbol).font(.system(size: 13))
                .frame(width: touch ? 44 : 30, height: BenchWindowLayout.titleBar + (touch ? 10 : 0)).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(BenchTone.muted)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var content: some View {
        switch id {
        case .cabinet: LabBenchCabinetWindow(model: model)
        case .steps: LabBenchStepsWindow(model: model)
        case .operate: LabBenchOperateWindow(model: model)
        case .record: LabBenchRecordWindow(model: model)
        }
    }
}

// MARK: - 보관함

struct LabBenchCabinetWindow: View {
    let model: LabBenchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(model.state.placed.count)/\(model.definition.items.count) 놓음")
                    .benchFont(12, .semibold)
                Spacer()
                Button("모두 놓기") { model.placeAll() }
                    .buttonStyle(BenchButton(kind: .primary))
                    .fixedSize()
                    .disabled(model.state.placed.count == model.definition.items.count)
                    .accessibilityIdentifier("lab-bench-place-all")
            }
            group("기구", .equipment)
            group("시약", .reagent)
            if !model.definition.hasProcedure {
                Text("실험 유형을 지정하면 그 실험의 시약과 절차가 준비됩니다. 프로젝트 화면의 \"이름 · 폴더 · 유형 변경\"에서 지정합니다.")
                    .benchFont(12).foregroundStyle(BenchTone.muted)
                    .accessibilityIdentifier("lab-bench-free-guide")
            }
        }
    }

    private func group(_ title: String, _ kind: BenchItem.Kind) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            caption(title).padding(.bottom, 4)
            ForEach(model.definition.items.filter { $0.kind == kind }) { item in
                let placed = model.state.placed.contains(item.id)
                HStack(spacing: 6) {
                Button { model.toggle(item) } label: {
                    HStack(spacing: 10) {
                        LabBenchThumb(item: item).frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).benchFont(14, .semibold)
                            if let detail = item.detail { Text(detail).benchFont(12).foregroundStyle(BenchTone.muted) }
                            if let source = item.source { SourceBadge(source: source, needsConfirmation: item.needsConfirmation) }
                        }
                        Spacer(minLength: 0)
                        Text(placed ? "치우기" : "놓기").benchFont(12, .semibold)
                            .foregroundStyle(placed ? BenchTone.text : BenchTone.accent)
                    }
                    .padding(.vertical, 5)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.name), \(item.detail ?? ""), \(placed ? "실험대에 있음. 치우기" : "보관함에 있음. 실험대에 놓기")")
                .accessibilityIdentifier("lab-bench-item-\(item.id)")
                if placed {
                    Button("선택") { model.select(item.id) }
                        .buttonStyle(BenchButton())
                        .fixedSize()
                        .accessibilityLabel("\(item.name) 선택해 조작")
                        .accessibilityIdentifier("lab-bench-item-select-\(item.id)")
                }
                }
                Divider()
            }
        }
    }
}

// MARK: - 절차

struct LabBenchStepsWindow: View {
    let model: LabBenchModel
    @Environment(\.benchTouch) private var touch

    var body: some View {
        let definition = model.definition, state = model.state
        if !definition.hasProcedure {
            VStack(alignment: .leading, spacing: 6) {
                Text("절차 없음").benchFont(14, .semibold).accessibilityIdentifier("lab-bench-no-procedure")
                Text("기구를 놓고 옮겨 보는 자유 실험대입니다. 완료 기록은 만들지 않습니다.").benchFont(12).foregroundStyle(BenchTone.muted)
            }
        } else {
        ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                caption("계획")
                Text("단계 \(model.progress.current)/\(model.progress.total)").benchFont(12).foregroundStyle(BenchTone.muted)
            }
            ForEach(definition.steps) { step in
                row(step).id(step.id)
                if model.focusedStep?.id == step.id { detail(step) }
            }
            Divider().padding(.vertical, 4)
            Button("리허설 완료 기록") { model.finish() }
                .buttonStyle(BenchButton(kind: .dark))
                .disabled(!model.complete || state.recorded)
                .accessibilityIdentifier("lab-bench-finish")
            Text(state.recorded ? "완료를 기록했습니다 · 모의 기록이며 실측 기록과 별도입니다"
                 : model.complete ? "모든 필수 단계를 끝냈습니다" : "필수 단계를 모두 끝내면 기록할 수 있습니다")
                .benchFont(12).foregroundStyle(BenchTone.muted)
            Button("절차 다시 시작") { model.restart() }
                .buttonStyle(BenchButton())
                .disabled(state.done.isEmpty && !state.recorded)
                .accessibilityIdentifier("lab-bench-restart")
        }
        // 현재(포커스) 단계가 스크롤 밖에 남지 않게 애니메이션 없이 가운데로 옮깁니다. 처음 열 때는 레이아웃 뒤에 한 번 맞춥니다.
        .onChange(of: model.focusedStep?.id) { _, id in
            if let id { proxy.scrollTo(id, anchor: .center) }
        }
        .task {
            await Task.yield()
            if let id = model.focusedStep?.id { proxy.scrollTo(id, anchor: .center) }
        }
        }
        }
    }

    private func row(_ step: LabBenchStep) -> some View {
        let definition = model.definition
        let status = definition.status(of: step, in: model.state)
        let current = model.currentStep?.id == step.id
        let word = switch status {
        case .done: "완료"
        case .skipped: "미실시"
        case .pending: current ? "현재" : step.optional ? "선택" : "대기"
        }
        let symbol = switch status {
        case .done: "circle-check"
        case .skipped: "circle-minus"
        case .pending: current ? "circle-dot" : "circle"
        }
        return Button { model.focusedStepID = step.id } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(symbol).foregroundStyle(current ? BenchTone.accent : BenchTone.muted)
                Text(step.title).benchFont(13, current ? .semibold : .regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(word).benchFont(11, .semibold).foregroundStyle(BenchTone.muted)
            }
            .padding(.vertical, 4)
            .frame(minHeight: touch ? 44 : nil)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(step.title), \(word)")
        .accessibilityAddTraits(model.focusedStep?.id == step.id ? .isSelected : [])
        .accessibilityIdentifier("lab-bench-step-\(step.id)")
    }

    @ViewBuilder
    private func detail(_ step: LabBenchStep) -> some View {
        let definition = model.definition, state = model.state
        let done = state.done.contains(step.id)
        let reasons = definition.blocks(step, in: state)
        VStack(alignment: .leading, spacing: 8) {
            if !step.detail.isEmpty { Text(step.detail).benchFont(12) }
            if !step.needs.isEmpty {
                Text("필요: " + step.needs.map { id in
                    "\(definition.item(id)?.name ?? id)\(state.placed.contains(id) ? " ✓" : " (놓이지 않음)")"
                }.joined(separator: ", "))
                    .benchFont(12).foregroundStyle(BenchTone.muted)
            }
            if done {
                Text("수행함").benchFont(12, .semibold)
            } else if let target = step.target {
                // 조작은 조작 창에서 합니다. 3D를 직접 누르지 못해도 같은 경로로 갈 수 있습니다.
                let name = definition.item(target)?.name ?? target
                Text("실험대에서 \(name)을(를) 선택해 조작하세요").benchFont(12, .semibold)
                Button("대상 선택") { model.selectTarget(of: step) }
                    .buttonStyle(BenchButton(kind: .primary))
                    .disabled(state.recorded)
                    .accessibilityLabel("대상 선택, \(name)")
                    .accessibilityIdentifier("lab-bench-target-select")
                reasonLines(reasons)
            } else {
                LabBenchControl(model: model, step: step)
                LabBenchInstruments(model: model, step: step)
                LabBenchPerformButton(model: model, step: step)
                reasonLines(reasons)
                LabBenchUndo(model: model, step: step)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BenchTone.selected, in: .rect(cornerRadius: 6))
    }

    @ViewBuilder
    private func reasonLines(_ reasons: [LabBenchBlock]) -> some View {
        ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
            Text(reason.message).benchFont(12, .semibold).foregroundStyle(BenchTone.warning)
        }
    }
}

// MARK: - 조작 컨트롤 (절차 창의 대상 없는 단계와 조작 창이 함께 씁니다)

private struct LabBenchPerformButton: View {
    let model: LabBenchModel
    let step: LabBenchStep

    /// 주 버튼의 이름: 적가는 "기록", 한 번짜리 동작은 그 동작의 이름(칭량·혼합 등)입니다.
    private var title: String {
        switch step.control {
        case .dose: "기록"
        case .choice(let choice): choice.judgment ? "판정 기록" : "선택 기록"
        case .quantity: "값 기록"
        case .perform: model.definition.actionName(step)
        }
    }

    var body: some View {
        // 초시계 단계는 「표시가 사라짐 · 정지」가 기록 버튼입니다.
        if case .quantity(let quantity) = step.control, quantity.stopwatch != nil {
            EmptyView()
        } else {
            Button(title) { model.perform(step) }
                .buttonStyle(BenchButton(kind: .primary))
                .disabled(!model.definition.blocks(step, in: model.state).isEmpty || model.state.recorded)
                .accessibilityLabel(isPerform ? "\(title), \(step.title)" : title)
                .accessibilityIdentifier(isDose ? "lab-bench-dose-record" : "lab-bench-step-perform")
        }
    }

    private var isDose: Bool { if case .dose = step.control { return true }; return false }
    private var isPerform: Bool { if case .perform = step.control { return true }; return false }
}

private struct LabBenchControl: View {
    let model: LabBenchModel
    let step: LabBenchStep

    var body: some View {
        switch step.control {
        case .perform:
            EmptyView()
        case .quantity(let quantity) where quantity.stopwatch != nil:
            LabBenchStopwatchControls(model: model, step: step, quantity: quantity)
        case .quantity(let quantity):
            // 큰 간격이 있는 수량만 부동소수 누적 오차를 정리합니다(기존 정의는 입력값을 그대로 씁니다).
            let value = Binding(get: { model.draftQuantity[quantity.key] ?? quantity.defaultValue },
                                set: { model.draftQuantity[quantity.key] = quantity.coarseStep == nil && !quantity.tidy ? $0 : ($0 * 1e6).rounded() / 1e6 })
            if let reading = quantity.reading {
                let shown = reading(model.state)
                Text(shown.map { "계기 표시 \(LabBenchDefinition.fixed($0, quantity.resolution < 0.5 ? 1 : 0)) \(quantity.unit) · 읽은 값을 입력하세요" } ?? "계기 표시를 아직 읽을 수 없습니다")
                    .benchFont(13, .semibold)
                    .accessibilityIdentifier("lab-bench-reading-shown")
            }
            Stepper(value: value, in: quantity.range, step: quantity.step) {
                Text("\(quantity.label) \(value.wrappedValue.formatted()) \(quantity.unit)").benchFont(13, .semibold)
            }
            .accessibilityLabel("\(quantity.label), \(quantity.unit)")
            .accessibilityValue("\(value.wrappedValue.formatted()) \(quantity.unit)")
            .accessibilityIdentifier("lab-bench-quantity")
            if let source = quantity.source, abs(value.wrappedValue - (source.value ?? .nan)) < 1e-9 { LabBenchSourceNote(source: source) }
            if let coarse = quantity.coarseStep {
                Stepper(value: value, in: quantity.range, step: coarse) {
                    Text("크게 조절 \(coarse.formatted()) \(quantity.unit)씩 (위 단추는 \(quantity.step.formatted()) \(quantity.unit)씩)").benchFont(12)
                }
                .accessibilityLabel("\(quantity.label) 크게 조절, \(quantity.unit)")
                .accessibilityValue("\(value.wrappedValue.formatted()) \(quantity.unit)")
                .accessibilityIdentifier("lab-bench-quantity-coarse")
            }
        case .choice(let choice):
            let picker = Picker(choice.label, selection: Binding(get: { model.draftChoice[choice.key] ?? "" },
                                                                 set: { model.draftChoice[choice.key] = $0 })) {
                ForEach(choice.options, id: \.self) { Text($0).tag($0) }
            }
            // 짧은 선택지만 분할 선택으로, 긴 선택지는 창 폭에서 잘리지 않게 목록으로 보여 줍니다.
            Group {
                if choice.options.count <= 3 && choice.options.allSatisfy({ $0.count <= 6 }) {
                    picker.pickerStyle(.segmented)
                } else {
                    picker.pickerStyle(.inline).labelsHidden()
                }
            }
            .accessibilityLabel(choice.label)
            .accessibilityIdentifier("lab-bench-choice")
        case .dose(let dose) where dose.burette != nil:
            LabBenchBuretteControls(model: model, step: step, dose: dose)
        case .dose(let dose):
            let total = model.state.inputs[dose.key] ?? 0
            let locked = model.state.done.contains(step.id) || model.state.recorded
            let isDrops = dose.unit == "방울"
            let reason = dose.ready?(model.state)
            // 현재 상태: 방울을 더할 때마다 바뀌는 용기의 색·탁도를 글자로도 보여 줍니다.
            ForEach(model.displayVessels.prefix(5)) { vessel in
                Text("\(vessel.label): \(vessel.colorName)").benchFont(12).fixedSize(horizontal: false, vertical: true)
            }
            Text("\(dose.label) 누적 \(total.formatted()) \(dose.unit) / 최대 \(dose.maximum.formatted()) \(dose.unit)")
                .benchFont(13, .semibold)
                .accessibilityIdentifier("lab-bench-dose-total")
            if let reason, !locked { Text(reason).benchFont(12).foregroundStyle(BenchTone.muted) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { doseButtons(dose, isDrops: isDrops) }
                VStack(spacing: 8) { doseButtons(dose, isDrops: isDrops) }
            }
            .buttonStyle(BenchButton())
            .disabled(locked)
        }
    }

    @ViewBuilder
    private func doseButtons(_ dose: LabBenchStep.Dose, isDrops: Bool) -> some View {
        Button(isDrops ? "한 방울" : "한 방울 +\(dose.amount.formatted()) \(dose.unit)") { model.addDose(step) }
            .lineLimit(2)
            .accessibilityLabel("\(dose.label) 한 방울 더하기, \(dose.amount.formatted()) \(dose.unit)")
            .accessibilityIdentifier("lab-bench-dose-drop")
        if let big = dose.bigAmount {
            Button(isDrops ? "큰 단위 +\(big.formatted())방울" : "큰 단위 +\(big.formatted()) \(dose.unit)") { model.addDose(step, big: true) }
                .lineLimit(2)
                .accessibilityLabel("\(dose.label) 큰 단위 더하기, \(big.formatted()) \(dose.unit)")
                .accessibilityIdentifier("lab-bench-dose-big")
        }
    }
}

/// 되돌리는 동작: 완료 전에는 적가를 비울 수 있습니다. 주 버튼과 떨어진 구분선 아래에 둡니다.
private struct LabBenchUndo: View {
    let model: LabBenchModel
    let step: LabBenchStep

    var body: some View {
        if case .dose(let dose) = step.control {
            let locked = model.state.done.contains(step.id) || model.state.recorded
            Divider()
            Button("비우기") { model.clearDose(step) }
                .buttonStyle(BenchButton())
                .lineLimit(2)
                .disabled(locked || ((model.state.inputs[dose.key] ?? 0) == 0 && !model.flowRunning))
                .accessibilityLabel("\(dose.label) 적가 비우기, 처음 상태로 되돌리기")
                .accessibilityIdentifier("lab-bench-dose-clear")
        }
    }
}

// MARK: - 조작

/// 4주차의 선택 항목 창에 해당합니다: 고른 항목의 정보·담긴 용액 상태·현재 단계의 조작.
struct LabBenchOperateWindow: View {
    let model: LabBenchModel
    @State private var confirmRemove = false
    @State private var instrumentsOpen = true

    var body: some View {
        let definition = model.definition
        if let id = model.selection, let item = definition.item(id), model.state.placed.contains(id) {
            let vessels = model.displayVessels.filter { $0.itemID == id }
            VStack(alignment: .leading, spacing: 8) {
                Text(item.kind.rawValue).benchFont(12).foregroundStyle(BenchTone.muted)
                Text(item.name).benchFont(17, .bold)
                if let detail = item.detail { Text(detail).benchFont(13).foregroundStyle(BenchTone.muted) }
                if let source = item.source { SourceBadge(source: source, needsConfirmation: item.needsConfirmation) }
                if !vessels.isEmpty {
                    caption("담긴 용액")
                    ForEach(vessels) { vessel in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vessel.label).benchFont(13, .semibold)
                            Text("\(vessel.colorName) · \(vessel.turbidityText)").benchFont(12)
                            if vessel.preview { Text("미리보기 · 아직 수행하지 않음").benchFont(11, .semibold).foregroundStyle(BenchTone.warning) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Divider()
                if let step = model.operateStep { stepControls(step) } else { hint }
                Divider()
                // 보조 스타일: 주 버튼과 떨어진 구분선 아래에 둡니다. 이미 진행한 절차가 쓴 항목은 확인을 받습니다.
                Button("실험대에서 치우기") {
                    if model.hasProgress(on: item.id) { confirmRemove = true } else { model.remove(item) }
                }
                    .buttonStyle(BenchButton(kind: .outline))
                    .accessibilityIdentifier("lab-bench-remove")
                    .confirmationDialog("\(item.name)을(를) 치울까요?", isPresented: $confirmRemove, titleVisibility: .visible) {
                        Button("치우기", role: .destructive) { model.remove(item) }
                        Button("취소", role: .cancel) {}
                    } message: {
                        Text("이 항목으로 이미 수행한 단계가 있습니다. 치워도 수행한 단계는 그대로 남지만 이어서 하려면 다시 놓아야 합니다.")
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("실험대에서 기구나 시약을 고르면 이름·담긴 용액·조작이 여기 표시됩니다. 3D를 누를 수 없으면 절차 창의 「대상 선택」을 쓰세요")
                .benchFont(13).foregroundStyle(BenchTone.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var hint: some View {
        if let step = model.currentStep, let target = step.target, let name = model.definition.item(target)?.name {
            Text("지금 단계(\(step.title))는 \(name)을(를) 조작합니다").benchFont(12).foregroundStyle(BenchTone.muted)
            Button("대상 선택") { model.selectTarget(of: step) }
                .buttonStyle(BenchButton())
                .accessibilityIdentifier("lab-bench-target-select")
        } else {
            Text("이 항목으로 하는 현재 단계 조작이 없습니다").benchFont(12).foregroundStyle(BenchTone.muted)
        }
    }

    @ViewBuilder
    private func stepControls(_ step: LabBenchStep) -> some View {
        let state = model.state
        let reasons = model.definition.blocks(step, in: state)
        Text(step.title).benchFont(13, .semibold)
        if !step.detail.isEmpty { Text(step.detail).benchFont(12) }
        if state.done.contains(step.id) {
            Text("수행함").benchFont(12, .semibold)
            // 초시계 단계는 멈춘 판독과 모델 시간을 기록 창과 같은 표기로 조작 창에도 보여 줍니다.
            if case .quantity(let quantity) = step.control, let stopwatch = quantity.stopwatch, let reading = state.inputs[quantity.key] {
                Text("내가 멈춘 판독 \(LabBenchDefinition.fixed(reading, 1)) s (모의 시간 기준 · 추정)").benchFont(12)
                Text("모델 반응시간 \(LabBenchDefinition.fixed(stopwatch.hiddenAfter, 1)) s (모의 · 추정)")
                    .benchFont(12).foregroundStyle(BenchTone.muted)
            }
        } else {
            // 현재 상태 → 주 조작 → 주 버튼 → 접이식 계기 → (구분선) 되돌리기. 수량 입력은 계기(렌즈·조건)를 보며 맞추므로 입력 바로 아래에 둡니다.
            let quantity: Bool = { if case .quantity = step.control { return true }; return false }()
            LabBenchControl(model: model, step: step)
            if quantity { LabBenchInstruments(model: model, step: step) }
            LabBenchPerformButton(model: model, step: step)
            ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
                Text(reason.message).benchFont(12, .semibold).foregroundStyle(BenchTone.warning)
            }
            if !quantity && !step.instruments.isEmpty {
                DisclosureGroup("계기·그래프", isExpanded: $instrumentsOpen) { LabBenchInstruments(model: model, step: step).padding(.top, 6) }
                    .benchFont(12, .semibold)
            }
            LabBenchUndo(model: model, step: step)
        }
    }
}

// MARK: - 기록

/// 관찰(모의)·판정(사용자)·참고(ƒ 계산)를 서로 다른 구획에 둡니다. 모의 값은 실측 칸이나 보고서로 가지 않습니다.
struct LabBenchRecordWindow: View {
    let model: LabBenchModel

    var body: some View {
        let definition = model.definition, state = model.state
        let observations = definition.observe(state)
        let judged = definition.steps.filter { step in
            if case .choice(let choice) = step.control { choice.judgment && state.done.contains(step.id) } else { false }
        }
        VStack(alignment: .leading, spacing: 10) {
            if definition.estimated {
                Text("교육용 추정값 · 실제 실험 조건이나 측정값이 아닙니다")
                    .benchFont(12, .semibold).foregroundStyle(BenchTone.warning)
            }
            caption("관찰")
            if observations.isEmpty {
                Text(definition.hasProcedure ? "절차를 수행하면 모의 관찰이 여기에 쌓입니다" : "절차가 없어 모의 관찰이 없습니다").benchFont(12).foregroundStyle(BenchTone.muted)
            }
            ForEach(observations) { row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(row.title).benchFont(13, .semibold)
                        Spacer(minLength: 0)
                        BenchOriginBadge(origin: row.computed ? .computed : .simulated)
                        if row.estimated { SourceBadge(source: .appDefault, needsConfirmation: false) }
                    }
                    Text(row.text).benchFont(13)
                    if row.estimated {
                        Text("교육용 추정 모델로 만든 값이며 실측값이 아닙니다")
                            .benchFont(11).foregroundStyle(BenchTone.muted)
                    }
                }
                .accessibilityElement(children: .combine)
                Divider()
            }
            caption("[판정]")
            if judged.isEmpty {
                Text("판정 단계를 수행하면 내 판정과 참고 방향이 나란히 표시됩니다").benchFont(12).foregroundStyle(BenchTone.muted)
            }
            ForEach(judged) { step in
                let mine: String? = if case .choice(let choice) = step.control { state.choices[choice.key] } else { nil }
                VStack(alignment: .leading, spacing: 3) {
                    Text(step.title).benchFont(13, .semibold)
                    Text("[판정] \(mine ?? "—")").benchFont(13)
                    if let reference = step.reference {
                        HStack(spacing: 6) {
                            Text("참고 \(reference)").benchFont(13)
                            BenchOriginBadge(origin: .computed)
                        }
                        if mine != reference {
                            Text("내 판정과 참고 방향이 다릅니다. 내 판정은 바뀌지 않습니다.")
                                .benchFont(11).foregroundStyle(BenchTone.muted)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                Divider()
            }
            HStack(spacing: 6) {
                SourceBadge(source: definition.basis, needsConfirmation: false)
                Text(definition.basisDetail).benchFont(11).foregroundStyle(BenchTone.muted)
            }
            Text("모의 관찰은 실측 기록과 보고서에 들어가지 않습니다").benchFont(11).foregroundStyle(BenchTone.muted)
            if state.recorded && definition.importsToAnalysis {
                Text("분석 세션에서 '실험대 모의 결과 불러오기'로 가져올 수 있습니다").benchFont(11).foregroundStyle(BenchTone.muted)
                    .accessibilityIdentifier("lab-bench-import-hint")
            }
        }
    }
}
