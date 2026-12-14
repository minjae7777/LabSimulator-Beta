// KHPBenchRecordWindow.swift
// ⌥6 측정 기록: 실측 표, 수식 입력줄, 수정 이력, 누락·제외, 분할 입력, 리허설(모의) 기록.

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct BenchTableWindow: View {
    @Bindable var model: KHPBenchModel
    var docked = false
    @FocusState private var editing: Bool
    @State private var splitOpen = false
    @State private var intermediate = ""
    @State private var refill = ""

    private var output: KHPBenchOutput { model.output }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if docked { missing }
            formulaBar
            grid
            if let error = model.cellError {
                Text("! \(error)").benchFont(12).foregroundStyle(BenchTone.warning)
                    .accessibilityLabel("경고, \(error)")
                    .accessibilityIdentifier("bench-cell-error")
            }
            history
            if !docked { missing }
            let statistics = output.statistics
            HStack(spacing: 6) {
                BenchOriginBadge(origin: .computed)
                Text("평균 \(KHPBenchStatistics.concentrationText(statistics.mean)) M · s \(KHPBenchStatistics.deviationText(statistics.standardDeviation)) M · RSD \(KHPBenchStatistics.fixedText(statistics.rsd)) % · n = \(statistics.reportTrials.count)")
                    .benchFont(13, .semibold)
                    .accessibilityIdentifier("bench-table-stats")
            }
            split
            rehearsal
            caption("↑↓←→ 이동 · ⏎/F2 편집 · 숫자로 바로 입력 · Esc 취소 · 고른 칸을 다시 누르면 편집")
        }
    }

    // MARK: 수식 입력줄

    private var formulaBar: some View {
        HStack(spacing: 8) {
            if let cell = model.cell {
                Text("\(cell.trial)회 · \(cell.row.title)").benchFont(12, .semibold)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(BenchTone.selected, in: .rect(cornerRadius: 3))
                    .accessibilityLabel("고른 칸 \(cell.trial)회 \(cell.row.title)")
                    .accessibilityIdentifier("bench-cell-address")
                Text(output.formula(for: cell)).benchFont(12).lineLimit(2)
                    .accessibilityIdentifier("bench-formula")
                Spacer(minLength: 0)
                if let trial = output.trial(cell.trial) {
                    Button(trial.excluded ? "제외 취소" : "이 회차 제외") {
                        model.setExcluded(!trial.excluded, trial: cell.trial)
                    }
                    .buttonStyle(.plain).benchFont(12, .semibold).foregroundStyle(BenchTone.accent)
                    .accessibilityIdentifier("bench-exclude")
                }
            } else {
                Text("칸을 고르면 값의 출처와 반영 범위가 여기 표시됩니다").benchFont(12)
                    .foregroundStyle(BenchTone.muted)
                    .accessibilityIdentifier("bench-formula")
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(minHeight: 32)
        .background(BenchTone.bench, in: .rect(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).stroke(BenchTone.line) }
    }

    // MARK: 표

    private var grid: some View {
        let highlighted = model.cell.map { KHPBenchOutput.dependents(of: $0.row) } ?? []
        return Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                head("항목 (단위)", leading: true)
                ForEach(output.trials, id: \.number) { trial in
                    head("\(trial.number)회" + (trial.excluded ? " · 제외" : model.trialInProgress == trial.number ? " · 진행 중" : ""))
                }
                head("출처")
            }
            ForEach(model.tableRows, id: \.self) { row in
                GridRow {
                    Text("\(row.field == nil ? "ƒ " : "")\(row.title) (\(row.unit))").benchFont(12)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
                    ForEach(output.trials, id: \.number) { trial in
                        cell(.init(trial: trial.number, row: row), in: trial,
                             dependent: highlighted.contains(row) && model.cell?.trial == trial.number)
                    }
                    BenchOriginBadge(origin: row.field == nil ? .computed : .measured).frame(width: 56)
                }
                .frame(minHeight: 30)
                .overlay(alignment: .top) { BenchTone.line.frame(height: 1) }
            }
        }
        .overlay { RoundedRectangle(cornerRadius: 4).stroke(BenchTone.line) }
    }

    private func head(_ text: String, leading: Bool = false) -> some View {
        Text(text).benchFont(11, .semibold).foregroundStyle(BenchTone.muted)
            .frame(maxWidth: leading ? .infinity : nil, alignment: leading ? .leading : .center)
            .frame(width: leading ? nil : text == "출처" ? 56 : 104).frame(minHeight: 26)
            .padding(.horizontal, leading ? 8 : 0)
    }

    @ViewBuilder
    private func cell(_ cell: KHPBenchCell, in trial: KHPBenchTrial, dependent: Bool) -> some View {
        let selected = model.cell == cell
        let text = KHPBenchOutput.text(cell.row, in: trial)
        let measuring = cell.row == .final && model.trialInProgress == trial.number
        let edited = cell.row.field.map { trial.originals[$0] != nil } ?? false
        let spokenValue = text.map { "\($0) \(cell.row.unit)" } ?? (measuring ? "측정 중" : "비어 있음")
        let spokenState: [String] = [cell.row.field == nil ? "계산값" : "실측", edited ? "수정됨" : "",
                                     trial.excluded ? "제외된 회차" : "", dependent ? "고른 칸이 바뀌면 다시 계산됨" : ""]
        let spoken = (["\(cell.trial)회 \(cell.row.title) \(spokenValue)"] + spokenState.filter { !$0.isEmpty })
            .joined(separator: ", ")
        Group {
            if selected, model.draft != nil {
                editor
            } else {
                Button {
                    if selected { model.beginEdit() } else { model.select(cell) }
                } label: {
                    HStack(spacing: 4) {
                        if let text {
                            Text(text).benchFont(13, cell.row.field == nil ? .semibold : .regular)
                                .strikethrough(trial.excluded)
                                .foregroundStyle(trial.excluded ? BenchTone.disabled : dependent ? BenchTone.accentPressed : BenchTone.text)
                        } else if cell.row.field == nil {
                            Text("—").benchFont(13).foregroundStyle(BenchTone.disabled)
                        } else {
                            Text(measuring ? "측정 중" : "비어 있음").benchFont(11)
                                .foregroundStyle(measuring ? BenchTone.muted : BenchTone.warning)
                        }
                        if edited { Text("수정됨").font(.system(size: 10)).foregroundStyle(BenchTone.muted) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                // 편집 중에는 입력칸이 그대로 드러나도록 접근성 묶음은 버튼에만 둡니다.
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("bench-cell-\(cell.row.rawValue)-\(cell.trial)")
            }
        }
        .frame(width: 104).frame(minHeight: 30)
        .background(selected ? BenchTone.selected : dependent ? Color(red: 232 / 255, green: 243 / 255, blue: 253 / 255) : .clear)
        .overlay {
            if selected {
                Rectangle().stroke(BenchTone.accent, lineWidth: 2)
            } else if text == nil, cell.row.field != nil, !measuring {
                Rectangle().inset(by: 3).stroke(BenchTone.warning, style: .init(lineWidth: 1, dash: [3, 2]))
            }
        }
    }

    private var editor: some View {
        TextField("", text: Binding(get: { model.draft ?? "" }, set: { if model.draft != nil { model.draft = $0 } }))
            .textFieldStyle(.plain).benchFont(13).multilineTextAlignment(.center)
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            #endif
            .focused($editing)
            .onKeyPress(keys: [.return, .tab, .escape], phases: .down) { press in
                let back = press.modifiers.contains(.shift) ? -1 : 1
                switch press.key {
                case .escape: model.cancelEdit()
                case .tab: save(columns: back)
                default: save(rows: back)
                }
                return .handled
            }
            .onSubmit { if model.draft != nil { save(rows: 1) } }
            .onChange(of: editing) { model.typing = editing }
            .onAppear { model.typing = true }
            .task {
                // 칸이 화면에 놓인 다음 차례에 포커스를 줘야 입력칸이 실제로 키보드를 받습니다.
                try? await Task.sleep(for: .milliseconds(60))
                editing = true
                #if os(macOS)
                // 글자를 쳐서 시작한 편집은 전체 선택을 풀어 다음 글자가 이어지게 합니다.
                guard model.draftContinues else { return }
                try? await Task.sleep(for: .milliseconds(30))
                guard let field = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
                field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
                #endif
            }
            .onDisappear { model.typing = false }
            .accessibilityLabel("측정값 입력")
            .accessibilityIdentifier("bench-cell-editor")
    }

    /// 저장에 실패하면 편집을 이어 가도록 입력칸에 포커스를 되돌립니다(iPad는 ⏎에서 포커스를 놓습니다).
    private func save(rows: Int = 0, columns: Int = 0) {
        guard !model.commitEdit(rows: rows, columns: columns) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            if model.draft != nil { editing = true }
        }
    }

    // MARK: 이력·누락

    @ViewBuilder
    private var history: some View {
        if let cell = model.cell, let field = cell.row.field, let trial = output.trial(cell.trial),
           let original = trial.originals[field] {
            VStack(alignment: .leading, spacing: 2) {
                Text("최초값 \(original) \(cell.row.unit)").benchFont(11, .semibold)
                ForEach(Array(trial.edits.filter { $0.field == field }.suffix(3).enumerated()), id: \.offset) { _, edit in
                    Text("\(edit.time.formatted(date: .omitted, time: .standard))  \(edit.previous.isEmpty ? "빈 값" : edit.previous) → \(edit.current.isEmpty ? "빈 값" : edit.current)")
                        .benchFont(11).foregroundStyle(BenchTone.muted)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("bench-cell-history")
        }
    }

    @ViewBuilder
    private var missing: some View {
        if let notice = output.missingNotice(inProgress: model.trialInProgress) {
            HStack(spacing: 8) {
                Text("! 값 없음").benchFont(11, .bold).foregroundStyle(BenchTone.warning)
                    .accessibilityLabel("경고, 값 없음")
                Text(notice.text).benchFont(12, .regular).foregroundStyle(BenchTone.text).lineLimit(2)
                    .accessibilityIdentifier("bench-missing-text")
                Spacer(minLength: 0)
                Button("입력하기") {
                    model.select(notice.cell)
                    model.beginEdit()
                }
                .accessibilityIdentifier("bench-fill-missing")
                Button(notice.trial.excluded ? "제외 취소" : "이 회차 제외") {
                    model.setExcluded(!notice.trial.excluded, trial: notice.trial.number)
                }
                .accessibilityIdentifier("bench-missing-exclude")
            }
            .buttonStyle(.plain).benchFont(12, .semibold).foregroundStyle(BenchTone.accent)
            .padding(8)
            .overlay { RoundedRectangle(cornerRadius: 4).stroke(BenchTone.warning, style: .init(lineWidth: 1, dash: [4, 3])) }
        }
    }

    // MARK: 분할 적정·리허설

    @ViewBuilder
    private var split: some View {
        if let cell = model.cell, let trial = output.trial(cell.trial) {
            DisclosureGroup("\(cell.trial)회차 분할 적정(뷰렛을 다시 채운 경우)", isExpanded: $splitOpen) {
                HStack(spacing: 6) {
                    field("중간 눈금", text: $intermediate)
                    field("재충전 뒤 눈금", text: $refill)
                    Button("저장") { model.saveSplit(intermediate: intermediate, refill: refill, trial: cell.trial) }
                        .buttonStyle(.plain).benchFont(12, .semibold).foregroundStyle(BenchTone.accent)
                        .accessibilityIdentifier("bench-split-save")
                }
                .padding(.top, 4)
            }
            .benchFont(12)
            .onChange(of: cell.trial, initial: true) {
                intermediate = trial.readings[.intermediate] ?? ""
                refill = trial.readings[.refill] ?? ""
            }
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .textFieldStyle(.plain).benchFont(12)
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            #endif
            .modifier(BenchTypingField(model: model))
            .padding(.horizontal, 6).padding(.vertical, 4)
            .overlay { RoundedRectangle(cornerRadius: 4).stroke(BenchTone.line) }
            .accessibilityLabel("\(title) mL")
    }

    /// 리허설·화면 조작으로 남긴 모의 기록. 실측 칸과 통계에는 들어가지 않습니다.
    @ViewBuilder
    private var rehearsal: some View {
        let trials = model.simulated.filter { !$0.readings.isEmpty }
        if !trials.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                caption("리허설 · 화면 조작 기록 (실측 통계에 넣지 않음)")
                ForEach(trials, id: \.number) { trial in
                    HStack(spacing: 6) {
                        BenchOriginBadge(origin: .simulated)
                        Text("\(trial.number)회 초기 \(trial.readings[.initial] ?? "—") · 종말 \(trial.readings[.final] ?? "—") · 소비 \(KHPBenchStatistics.fixedText(trial.consumedML)) mL"
                            + (trial.readings[.refill] == nil ? "" : " · 분할 적정"))
                            .benchFont(12).foregroundStyle(BenchTone.muted)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("bench-rehearsal-\(trial.number)")
                }
            }
        }
    }
}
