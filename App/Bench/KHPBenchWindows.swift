// KHPBenchWindows.swift
// 실험대 위에 떠 있는 창의 틀과 본문 다섯 개(⌥1–⌥5). ⌥6–⌥8 본문은 KHPBenchRecordWindow·KHPBenchAnalysisWindows에 있습니다.

import SwiftUI

struct BenchWindowFrame: View {
    let model: KHPBenchModel
    let id: BenchWindowID
    let bench: CGSize
    @State private var dragStart: CGPoint?
    @State private var hovered = false
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let state = model.state(id)
        let width = BenchWindowLayout.width(id, bench: bench)
        let origin = BenchWindowLayout.origin(state.origin, width: width, bench: bench)
        let collapsed = BenchWindowLayout.collapsed(state, id: id, benchWidth: bench.width)

        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(id.title).benchFont(12, .semibold)
                Text("⌥\(id.shortcut)").benchFont(11).foregroundStyle(BenchTone.disabled)
                Spacer(minLength: 0)
                titleButton(collapsed ? "plus" : "minus", collapsed ? "\(id.title) 펼치기" : "\(id.title) 접기") {
                    model.toggleCollapse(id, benchWidth: bench.width)
                }
                .accessibilityIdentifier("bench-window-collapse-\(id.rawValue)")
                titleButton("x", "\(id.title) 닫기") { model.close(id) }
                    .accessibilityIdentifier("bench-window-close-\(id.rawValue)")
            }
            .padding(.leading, 12).padding(.trailing, 5)
            .frame(height: BenchWindowLayout.titleBar)
            .contentShape(.rect)
            // 제목줄만 끌 수 있습니다. 버튼은 위에 있어 끌기를 시작하지 않습니다.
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
                // 내용 높이만큼만 차지하고, 실험대가 낮으면 본문만 스크롤합니다.
                ScrollView {
                    content.padding(12)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight, BenchWindowLayout.bodyHeight(originY: origin.y, bench: bench)))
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
        .accessibilityIdentifier("bench-window-\(id.rawValue)")
        .dynamicTypeSize(...DynamicTypeSize.accessibility1) // 창 폭이 고정이라 이보다 크면 표가 잘립니다
    }

    private func titleButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(symbol).font(.system(size: 13))
                .frame(width: 30, height: BenchWindowLayout.titleBar).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(BenchTone.muted)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var content: some View {
        switch id {
        case .design: BenchDesignWindow(model: model)
        case .cabinet: BenchCabinetWindow(model: model)
        case .props: BenchPropsWindow(model: model)
        case .steps: BenchStepsWindow(model: model)
        case .zoom: BenchZoomWindow(model: model)
        case .table: BenchTableWindow(model: model)
        case .trend: BenchTrendWindow(model: model)
        case .ph: BenchPHWindow(model: model)
        }
    }
}

// MARK: - 공용 조각

struct BenchButton: ButtonStyle {
    enum Kind { case primary, secondary, dark, outline }
    var kind = Kind.secondary
    @Environment(\.isEnabled) private var enabled
    @Environment(\.benchTouch) private var touch

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = switch kind {
        case .primary: configuration.isPressed ? BenchTone.accentPressed : BenchTone.accent
        case .secondary: BenchTone.app
        case .dark: enabled ? BenchTone.text : BenchTone.disabled
        case .outline: .white
        }
        configuration.label
            .benchFont(touch ? 16 : 13, .semibold)
            .foregroundStyle(kind == .primary || kind == .dark ? .white : enabled ? BenchTone.text : BenchTone.disabled)
            .padding(.horizontal, touch ? 16 : 10).padding(.vertical, touch ? 14 : 8)
            .frame(maxWidth: .infinity)
            .background(fill, in: .rect(cornerRadius: 4))
            .overlay { if kind == .outline { RoundedRectangle(cornerRadius: 4).stroke(BenchTone.text, lineWidth: 1.5) } }
            .opacity(configuration.isPressed && kind != .primary ? 0.7 : 1)
            .contentShape(.rect)
    }
}

private func facts(_ rows: [(String, String)]) -> some View {
    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
        ForEach(rows, id: \.0) { row in
            GridRow {
                Text(row.0).foregroundStyle(BenchTone.muted)
                Text(row.1).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    .benchFont(13)
}

func caption(_ text: String) -> some View {
    Text(text).benchFont(11, .semibold).foregroundStyle(BenchTone.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
}

// MARK: - ⌥1 실험 설계

private struct BenchDesignWindow: View {
    let model: KHPBenchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            facts([("목표", "NaOH 용액의 정확한 농도 결정"), ("1차 표준", "KHP 0.5 g × 3회 (0.4–0.6 g)"),
                   ("적정액", "NaOH 약 0.1 M, 50 mL 뷰렛"), ("지시약", "페놀프탈레인 2방울")])
            HStack(spacing: 8) {
                Button("자동 배치") { model.arrange(onShelf: false) }.buttonStyle(BenchButton(kind: .primary))
                    .accessibilityIdentifier("bench-auto-arrange")
                Button("선반에서 직접 배치") { model.arrange(onShelf: true) }.buttonStyle(BenchButton())
                    .accessibilityIdentifier("bench-shelve")
            }
            HStack {
                caption("필요한 기구·시약")
                Text("\(model.placedCount)/8").benchFont(12, .semibold)
                    .accessibilityLabel("배치 \(model.placedCount)/8")
                    .accessibilityIdentifier("bench-placed-count")
            }
            VStack(spacing: 0) {
                ForEach(BenchItem.placed) { item in
                    let placed = model.isPlaced(item)
                    Button { model.tap(item.id) } label: {
                        HStack {
                            Text(item.name).benchFont(13)
                            Spacer()
                            Text(placed ? "✓ 배치됨" : "선반").benchFont(11, .semibold)
                                .foregroundStyle(placed ? BenchTone.text : BenchTone.muted)
                        }
                        .padding(.vertical, 5)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("실험대의 점선 원이 계획 위치입니다. 기구를 끌어 가까이 놓으면 맞춰집니다.")
                .benchFont(12).foregroundStyle(BenchTone.muted)
            Button("설계 완료 → 리허설 시작") { model.finishDesign() }
                .buttonStyle(BenchButton(kind: .dark))
                .disabled(model.placedCount < BenchItem.placed.count)
                .accessibilityIdentifier("bench-finish-design")
        }
    }
}

// MARK: - ⌥2 기구장 · 시약장

private struct BenchCabinetWindow: View {
    @Bindable var model: KHPBenchModel

    private var items: [BenchItem] {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        return BenchItem.all.filter { item in
            (model.cabinetTab == .all || item.kind.rawValue == model.cabinetTab.rawValue)
                && (query.isEmpty || [item.name, item.spec, item.use].contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("이름, 규격, 용도로 찾기", text: $model.search)
                .textFieldStyle(.plain).benchFont(14)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .overlay { RoundedRectangle(cornerRadius: 4).stroke(BenchTone.line) }
                .onSubmit { model.focusBench() }
                .modifier(BenchTypingField(model: model))
                .accessibilityLabel("기구·시약 검색")
                .accessibilityIdentifier("bench-cabinet-search")
            HStack(spacing: 6) {
                ForEach(KHPBenchModel.CabinetTab.allCases, id: \.self) { tab in
                    let on = model.cabinetTab == tab
                    Button(tab.rawValue) { model.cabinetTab = tab }
                        .buttonStyle(.plain)
                        .benchFont(12, .semibold)
                        .foregroundStyle(on ? .white : BenchTone.text)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(on ? BenchTone.text : BenchTone.app, in: .capsule)
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        let tag = item.place == nil ? "사용 안 함" : model.isPlaced(item) ? "실험대" : "선반"
                        Button { if item.place != nil { model.tap(item.id) } } label: {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).benchFont(14, .semibold)
                                    Text("\(item.spec) · \(item.use)").benchFont(12).foregroundStyle(BenchTone.muted)
                                }
                                Spacer()
                                Text(tag).benchFont(11, .semibold).foregroundStyle(BenchTone.muted)
                            }
                            .padding(.vertical, 6)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .opacity(item.place == nil ? 0.6 : 1)
                        .accessibilityElement(children: .combine)
                        Divider()
                    }
                    if items.isEmpty {
                        Text("찾는 항목이 없습니다").benchFont(12).foregroundStyle(BenchTone.muted).padding(.vertical, 12)
                    }
                }
            }
            .frame(maxHeight: 260)
        }
    }
}

// MARK: - ⌥3 선택한 항목

private struct BenchPropsWindow: View {
    let model: KHPBenchModel

    var body: some View {
        if let item = BenchItem.find(model.selection) {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.kind.rawValue).benchFont(12).foregroundStyle(BenchTone.muted)
                Text(item.name).benchFont(17, .bold)
                Text("\(item.spec) · \(item.use)").benchFont(13).foregroundStyle(BenchTone.muted)
                if !item.facts.isEmpty { facts(item.facts) }
                if item.id == "burette" {
                    HStack {
                        facts([("현재 눈금", "\(BenchDrip.text(model.drip.readingCS)) mL")])
                        BenchOriginBadge(origin: .simulated)
                    }
                }
                if item.id == "flask" {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.rehearsal.summary).benchFont(12)
                        facts([("시료 색", model.band?.label ?? "초기 눈금 기록 전")])
                        BenchOriginBadge(origin: .simulated)
                        Text(BenchRehearsal.observationNote).benchFont(11)
                    }
                }
                if let note = item.note { Text(note).benchFont(13) }
                if let hazard = item.hazard {
                    let tone = hazard.danger ? BenchTone.danger : BenchTone.warning
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hazard.danger ? "! 위험" : "! 주의").benchFont(12, .bold).foregroundStyle(tone)
                        Text(hazard.text).benchFont(13)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay { RoundedRectangle(cornerRadius: 6).stroke(tone) }
                    .accessibilityElement(children: .combine)
                }
                if item.id == "burette" {
                    Button("확대 눈금 창 열기 ›") { model.open(.zoom) }
                        .buttonStyle(.plain).benchFont(13, .semibold).foregroundStyle(BenchTone.accent)
                }
                Text("창을 닫아도 진행 위치(단계 \(model.step)/7)는 그대로 유지됩니다")
                    .benchFont(11).foregroundStyle(BenchTone.disabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("실험대에서 기구나 시약을 고르면 규격과 사용 요령이 여기 표시됩니다")
                .benchFont(13).foregroundStyle(BenchTone.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - ⌥4 절차 · 실제 이력

private struct BenchStepsWindow: View {
    let model: KHPBenchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                caption("계획")
                Text("단계 \(model.step)/7").benchFont(12).foregroundStyle(BenchTone.muted)
            }
            ForEach(Array(BenchItem.steps.enumerated()), id: \.offset) { index, title in
                let number = index + 1, done = number < model.step || model.step == 7, current = number == model.step && !done
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Text(done ? "✓" : "\(number)").benchFont(12, .semibold)
                            .foregroundStyle(done ? BenchTone.muted : BenchTone.text).frame(width: 14)
                        Text(title).benchFont(13, current ? .semibold : .regular)
                            .foregroundStyle(done ? BenchTone.muted : BenchTone.text)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(number)단계 \(title), \(done ? "완료" : current ? "현재" : "대기")")
                    if current, number <= 2, model.mode.allowsDrip {
                        Button(number == 1 ? "헹굼 수행" : "채우기·기포 제거") { number == 1 ? model.rinse() : model.fill() }
                            .buttonStyle(BenchButton(kind: .primary))
                            .accessibilityIdentifier(number == 1 ? "bench-step-rinse" : "bench-step-fill")
                    } else if current, number <= 2 {
                        Text("리허설·측정 기록 모드에서 수행합니다").benchFont(12).foregroundStyle(BenchTone.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(current ? BenchTone.selected : .clear, in: .rect(cornerRadius: 4))
                .overlay { if current { RoundedRectangle(cornerRadius: 4).stroke(BenchTone.accent, lineWidth: 1.5) } }
            }
            caption("실제 조작 · 최근 순").padding(.top, 4)
            if model.drip.log.isEmpty {
                Text("아직 조작한 기록이 없습니다").benchFont(12).foregroundStyle(BenchTone.muted)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.drip.log) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(line.time.formatted(date: .omitted, time: .shortened))
                                .benchFont(12).foregroundStyle(BenchTone.disabled)
                            Text(line.text).benchFont(12, line.bold ? .semibold : .regular)
                                .foregroundStyle(line.bold ? BenchTone.text : BenchTone.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxHeight: 150)
            .accessibilityIdentifier("bench-log")
        }
    }
}

// MARK: - ⌥5 뷰렛 확대 눈금

private struct BenchZoomWindow: View {
    @Bindable var model: KHPBenchModel
    @State private var confirmingRestart = false

    var body: some View {
        let reading = model.drip.readingCS, trial = model.trial
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                BenchGauge(readingCS: reading)
                    .frame(width: 92, height: 300)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        caption("현재 표시값 · 0.01 mL 판독")
                        BenchOriginBadge(origin: .simulated)
                    }
                    Text("\(Text(BenchDrip.text(reading)).font(.system(size: 34, weight: .semibold)).tracking(-0.8))\(Text(" mL").font(.system(size: 14, weight: .medium)).foregroundStyle(BenchTone.muted))")
                        .monospacedDigit()
                        .accessibilityLabel("현재 눈금 \(BenchDrip.text(reading)) 밀리리터, 모의")
                        .accessibilityIdentifier("bench-zoom-reading")
                    Text("직전 조작 \(model.drip.lastDelta)").benchFont(12).foregroundStyle(BenchTone.muted)
                    facts([("ƒ 가한 부피", "\(model.addedCS.map(BenchDrip.text) ?? "—") mL"),
                           ("남은 눈금", "\(BenchDrip.text(model.drip.remainingCS)) mL")])
                    HStack(spacing: 6) {
                        let rgba = model.band?.rgba
                        Circle().fill(rgba.map { Color(red: $0.r, green: $0.g, blue: $0.b) } ?? .white)
                            .overlay { Circle().stroke(BenchTone.line) }
                            .frame(width: 12, height: 12)
                        Text("시료 색 · \(model.band?.label ?? "—")").benchFont(12)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("bench-zoom-color")

                    Text(model.rehearsal.summary).benchFont(11).foregroundStyle(BenchTone.muted)
                    Text(BenchRehearsal.observationNote).benchFont(11).foregroundStyle(BenchTone.muted)

                    caption("숫자로 맞추기")
                    HStack(spacing: 4) {
                        TextField(BenchDrip.text(reading), text: $model.zoomEntry)
                            .textFieldStyle(.plain).benchFont(14)
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                            .onSubmit { model.applyZoomEntry() }
                            .modifier(BenchTypingField(model: model))
                            .onKeyPress(.escape) {
                                model.clearZoomEntry()
                                return .handled
                            }
                            .accessibilityLabel("뷰렛 눈금 숫자로 맞추기")
                            .accessibilityIdentifier("bench-zoom-entry")
                        Text("mL").benchFont(12).foregroundStyle(BenchTone.muted)
                        Button("적용") { model.applyZoomEntry() }.buttonStyle(.plain)
                            .benchFont(12, .semibold).foregroundStyle(BenchTone.accent)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .overlay {
                        RoundedRectangle(cornerRadius: 4).stroke(model.zoomError == nil ? BenchTone.line : BenchTone.warning)
                    }
                    if let error = model.zoomError {
                        Text("! \(error)").benchFont(11).foregroundStyle(BenchTone.warning)
                            .accessibilityIdentifier("bench-zoom-error")
                    }
                }
            }
            if model.mode.allowsDrip {
                HStack(spacing: 8) {
                    Button { model.addDrop(fast: false) } label: { keyed("한 방울 +0.05", "Space") }
                        .buttonStyle(BenchButton(kind: .primary))
                        .accessibilityIdentifier("bench-drop")
                    Button { model.addDrop(fast: true) } label: { keyed("빠르게 +0.50", "⇧Space") }
                        .buttonStyle(BenchButton())
                        .accessibilityIdentifier("bench-fast")
                }
                .disabled(model.drip.isLimited)
                if model.drip.isLimited { limitBox }
                Button { model.recordReading() } label: {
                    keyed(!model.hasInitial ? "\(trial)회차 초기 눈금으로 기록"
                          : model.recordedFinal.map { "\(trial)회차 종말 눈금 다시 기록 (현재 \($0))" }
                          ?? "\(trial)회차 종말 눈금으로 기록", "⏎")
                }
                .buttonStyle(BenchButton(kind: .outline))
                .accessibilityIdentifier("bench-record")
                if !model.simulatedTrial.readings.isEmpty, !model.drip.isLimited {
                    Button("이 회차 다시 시작") { confirmingRestart = true }
                        .buttonStyle(.plain).benchFont(12).foregroundStyle(BenchTone.muted)
                }
            } else {
                Text("적가와 기록은 리허설·측정 기록 모드에서 할 수 있습니다").benchFont(12).foregroundStyle(BenchTone.muted)
            }
        }
        .confirmationDialog("\(trial)회차의 모의 기록과 화면 눈금을 비웁니다. 실측 기록과 다른 회차는 그대로 둡니다.",
                            isPresented: $confirmingRestart, titleVisibility: .visible) {
            Button("이 회차 다시 시작", role: .destructive) { model.restartTrial() }
        }
    }

    private func keyed(_ title: String, _ key: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 4)
            Text(key).fontWeight(.regular).opacity(0.7)
        }
    }

    private var limitBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("! 적가 멈춤 · 뷰렛 한도").benchFont(12, .bold).foregroundStyle(BenchTone.warning)
            Text("남은 눈금 \(BenchDrip.text(model.drip.remainingCS)) mL. 한 방울(0.05 mL)을 더하면 50.00 mL 눈금을 넘어 부피를 읽을 수 없습니다."
                 + (model.expectedEndpointCS.map { " 예상 종말점은 약 \(BenchDrip.text($0)) mL로 남은 양보다 깁니다." } ?? ""))
                .benchFont(12)
            Button("중간 눈금 기록 후 다시 채우기") { model.recordAndRefill() }
                .buttonStyle(BenchButton(kind: .primary))
                .accessibilityIdentifier("bench-refill")
            Button("이 회차 다시 시작") { confirmingRestart = true }
                .buttonStyle(BenchButton())
                .accessibilityIdentifier("bench-restart")
        }
        .padding(8)
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(BenchTone.warning) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bench-limit")
    }
}

/// 현재값 ±0.5 mL 구간의 눈금. 0.1 mL 간격, 판독선은 0.01 mL 단위입니다.
private struct BenchGauge: View {
    let readingCS: Int

    var body: some View {
        Canvas { context, size in
            let from = min(readingCS - 50, 4960), span = 100.0
            func y(_ cs: Int) -> CGFloat { 12 + CGFloat(Double(cs - from) / span) * (size.height - 24) }
            let tube = CGRect(x: 30, y: 4, width: 32, height: size.height - 8)
            let surface = y(readingCS)
            context.fill(Path(CGRect(x: tube.minX, y: surface, width: tube.width, height: tube.maxY - surface)),
                         with: .color(Color(red: 183 / 255, green: 208 / 255, blue: 228 / 255).opacity(0.6)))
            context.stroke(Path(roundedRect: tube, cornerRadius: 4), with: .color(BenchTone.text), lineWidth: 1.2)

            var mark = Int((Double(from) / 10).rounded(.up)) * 10
            while mark <= from + 100 {
                defer { mark += 10 }
                guard (0...BenchDrip.capCS).contains(mark) else { continue }
                let whole = mark % 100 == 0, half = mark % 50 == 0
                let length = tube.width * (whole ? 0.6 : half ? 0.4 : 0.22)
                var line = Path()
                line.move(to: CGPoint(x: tube.maxX - length, y: y(mark)))
                line.addLine(to: CGPoint(x: tube.maxX, y: y(mark)))
                context.stroke(line, with: .color(BenchTone.text), lineWidth: whole ? 1.2 : 0.8)
                if half {
                    context.draw(Text(whole ? "\(mark / 100)" : BenchDrip.text(mark).dropLast().description)
                        .font(.system(size: 11)).foregroundStyle(BenchTone.muted),
                                 at: CGPoint(x: tube.maxX + 4, y: y(mark)), anchor: .leading)
                }
            }
            if readingCS > 4940 {
                context.fill(Path(CGRect(x: tube.minX, y: y(BenchDrip.capCS) - 1.5, width: tube.width, height: 3)),
                             with: .color(BenchTone.warning))
            }
            var meniscus = Path()
            meniscus.move(to: CGPoint(x: tube.minX + 1, y: surface - 4))
            meniscus.addQuadCurve(to: CGPoint(x: tube.maxX - 1, y: surface - 4),
                                  control: CGPoint(x: tube.midX, y: surface + 5))
            context.stroke(meniscus, with: .color(BenchTone.text), lineWidth: 1.2)
            var pointer = Path()
            pointer.move(to: CGPoint(x: 2, y: surface))
            pointer.addLine(to: CGPoint(x: tube.minX, y: surface))
            context.stroke(pointer, with: .color(BenchTone.accent), lineWidth: 1.5)
        }
    }
}

/// 입력칸이 포커스를 가진 동안 실험대 단축키를 끕니다.
struct BenchTypingField: ViewModifier {
    let model: KHPBenchModel
    @FocusState private var on: Bool

    func body(content: Content) -> some View {
        content.focused($on).onChange(of: on) { model.typing = on }
    }
}
