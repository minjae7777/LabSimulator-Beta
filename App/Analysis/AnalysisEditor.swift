import ChemCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct AnalysisEditor: View {
    private enum Preview: String, CaseIterable {
        case table = "표", graph = "그래프", calculation = "계산 과정"
    }

    private enum EditorPage: String, CaseIterable {
        case input = "입력", result = "결과"
    }

    private struct InputFocus: Hashable {
        let cell: AnalysisCell
        var source = false
    }

    private enum DraftIssue: Equatable {
        case invalid, save
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var context
    @FocusState private var focusedInput: InputFocus?
    @State private var page = EditorPage.input
    @State private var selectedTrials: [String: Int] = [:]
    @State private var pendingFocus: AnalysisCell?
    @State private var draftIssues: [InputFocus: DraftIssue] = [:]
    @State private var sourceDrafts: [AnalysisCell: String] = [:]
    @State private var preview = Preview.table
    @State private var tableIndex = 0
    @State private var chartID: String?
    @State private var tableNumbers: [Int: Int] = [:]
    @State private var figureNumber = 1
    @State private var combinedStats = false
    @State private var showBaseline = true
    @State private var showSimulation = false
    @State private var partial: [AnalysisCell: String] = [:]
    @State private var export: AnalysisPNG?
    @State private var exporting = false
    @State private var exportName = "보고서"
    @State private var alert: String?
    @State private var copied = false
    let session: MeasurementSession
    let template: AnalysisTemplate
    let catalog: ReagentCatalog

    private var mobile: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    static func usesTrialForm(width: CGFloat, typeSize: DynamicTypeSize) -> Bool {
        width < DS.Layout.analysisEditorWidth + 2 * DS.Space.s4 || typeSize.isAccessibilitySize
    }

    var body: some View {
        let records = (session.measurements ?? []).filter { record in
            guard !mobile, let group = record.groupKey else { return true }
            return partial[.init(group: group, key: record.quantityKey, trial: record.trial)] == nil
        }
        let result = AnalysisResult(template: template, records: records, catalog: catalog)
        GeometryReader { proxy in
            let wide = proxy.size.width >= DS.Layout.analysisEditorWidth + 2 * DS.Space.s4
            let trialForm = mobile && (DS.Layout.isPhone || Self.usesTrialForm(width: proxy.size.width, typeSize: typeSize))
            let layout = wide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.s4))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s4))
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.s6) {
                        Text(session.title).dsFont(DS.TypeScale.h2).accessibilityIdentifier("analysis-editor")
                            .id("analysis-title")
                        Text(template.basis).foregroundStyle(DS.Palette.textLabel)
                        if template.status == .draft {
                            Label("초안 — 검토 후 확정", image: "file-clock")
                                .foregroundStyle(DS.Palette.accent700)
                        }
                        if trialForm {
                            editorPicker("세션 화면", selection: $page) {
                                ForEach(EditorPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .accessibilityIdentifier("analysis-page")
                            if page == .input {
                                trialInputs
                            } else {
                                resultArea(result, trialForm: trialForm)
                                previews(result, trialForm: trialForm)
                            }
                        } else {
                            layout {
                                inputArea.frame(minWidth: wide ? DS.Layout.analysisInputWidth : nil)
                                resultArea(result, trialForm: trialForm).frame(width: wide ? DS.Layout.analysisResultWidth : nil)
                            }
                            previews(result, trialForm: trialForm)
                        }
                    }
                    .padding(DS.Space.s4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: page) { _, _ in
                    focusedInput = nil
                    if pendingFocus == nil { scroll.scrollTo("analysis-title", anchor: .top) }
                }
                .task(id: pendingFocus) {
                    guard let target = pendingFocus, page == .input else { return }
                    scroll.scrollTo(target, anchor: .center)
                    pendingFocus = nil
                }
                .onChange(of: focusedInput) { _, focus in
                    guard mobile, let focus else { return }
                    selectedTrials[focus.cell.group] = focus.cell.trial
                    if trialForm { scroll.scrollTo(focus.cell, anchor: .center) }
                }
                .onChange(of: trialForm) { _, _ in
                    focusedInput = nil
                }
                .onChange(of: draftIssues) { _, _ in
                    if trialForm, let focus = focusedInput { scroll.scrollTo(focus.cell, anchor: .center) }
                }
                #if os(iOS)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if trialForm, let focus = focusedInput { keyboardActions(focus) }
                }
                #endif
            }
        }
        .background(DS.Palette.bg)
        .navigationTitle("데이터 분석")
        .alert(alert ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("확인", role: .cancel) {}
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .png, defaultFilename: exportName) {
            if case .failure = $0 { alert = "PNG를 저장하지 못했습니다" }
        }
    }

    @ViewBuilder private func editorPicker<Value: Hashable, Content: View>(
        _ title: String, selection: Binding<Value>, @ViewBuilder content: () -> Content
    ) -> some View {
        if typeSize.isAccessibilitySize {
            Picker(title, selection: selection, content: content).pickerStyle(.menu)
                .frame(minHeight: DS.Layout.minimumTarget)
        } else {
            Picker(title, selection: selection, content: content).pickerStyle(.segmented)
                .frame(minHeight: DS.Layout.minimumTarget)
        }
    }

    private var trialInputs: some View {
        ForEach(template.groups) { group in
            let trial = selectedTrials[group.key, default: 1]
            let trials = template.trialCount(in: group.key)
            VStack(alignment: .leading, spacing: DS.Space.s3) {
                Text(group.labelKo).dsFont(DS.TypeScale.h4).accessibilityAddTraits(.isHeader)
                if trials > 1 {
                    editorPicker("\(group.labelKo) 회차", selection: Binding(get: { trial }, set: {
                        focusedInput = nil
                        selectedTrials[group.key] = $0
                    })) {
                        ForEach(1...trials, id: \.self) { index in
                            let count = draftIssues.keys.filter { $0.cell.group == group.key && $0.cell.trial == index }.count
                            Text(count == 0 ? "\(index)회" : "\(index)회 · \(count)").tag(index)
                        }
                    }
                    .accessibilityIdentifier("analysis-trials-\(group.key)")
                }
                ForEach(template.inputs.filter { $0.group == group.key }) { field in
                    VStack(alignment: .leading, spacing: DS.Space.s1) {
                        fieldHeading(field)
                        inputCell(field, trial: trial, trialForm: true)
                    }
                    .id(AnalysisCell(group: group.key, key: field.key, trial: trial))
                }
            }
        }
    }

    private func textInputs(in group: String, trial: Int) -> [InputFocus] {
        template.inputs.filter { $0.group == group && $0.valueType != .choice }.flatMap { field in
            let cell = AnalysisCell(group: group, key: field.key, trial: trial)
            return field.valueType == .reference && record(field, trial: trial) != nil
                ? [InputFocus(cell: cell), InputFocus(cell: cell, source: true)] : [InputFocus(cell: cell)]
        }
    }

    private func moveFocus(from focus: InputFocus, backward: Bool, trialForm: Bool) -> KeyPress.Result {
        let inputs = trialForm ? textInputs(in: focus.cell.group, trial: focus.cell.trial)
            : template.groups.flatMap { group in
                (1...template.trialCount(in: group.key)).flatMap { textInputs(in: group.key, trial: $0) }
            }
        guard let index = inputs.firstIndex(of: focus) else { return .ignored }
        let next = index + (backward ? -1 : 1)
        guard inputs.indices.contains(next) else { return .ignored }
        focusedInput = inputs[next]
        return .handled
    }

    #if os(iOS)
    private func keyboardActions(_ focus: InputFocus) -> some View {
        let group = focus.cell.group
        let trial = focus.cell.trial
        let fields = template.inputs.filter { $0.group == group && $0.valueType != .choice }
        let inputs = textInputs(in: group, trial: trial)
        let index = inputs.firstIndex(of: focus) ?? 0
        return HStack(spacing: DS.Space.s1) {
            Button("이전", systemImage: "chevron.up") {
                if index > 0 { focusedInput = inputs[index - 1] }
            }
                .labelStyle(.iconOnly).disabled(index == 0)
                .accessibilityIdentifier("analysis-previous")
            Button("다음", systemImage: "chevron.down") {
                if index + 1 < inputs.count { focusedInput = inputs[index + 1] }
            }
                .labelStyle(.iconOnly).disabled(index + 1 >= inputs.count)
                .accessibilityIdentifier("analysis-next")
            if !focus.source, let field = fields.first(where: { $0.key == focus.cell.key }),
               field.valueType == .numeric || field.valueType == .reference {
                Menu("부호", systemImage: "plusminus") {
                    ForEach(["−", "+", ""], id: \.self) { sign in
                        Button(sign == "−" ? "음수 부호" : sign == "+" ? "양수 부호" : "부호 지우기") {
                            let raw = partial[focus.cell] ?? text(record(field, trial: trial))
                            edit(sign + raw.drop(while: { "+-−".contains($0) }), field: field, trial: trial)
                        }
                    }
                    Button("소수점 입력") {
                        let raw = partial[focus.cell] ?? text(record(field, trial: trial))
                        if !raw.contains(".") { edit(raw + ".", field: field, trial: trial) }
                    }
                }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("analysis-number-symbols")
            }
            Spacer(minLength: 0)
            Button("완료") { focusedInput = nil }
                .accessibilityIdentifier("analysis-keyboard-done")
        }
        .buttonStyle(AnalysisKeyboardButtonStyle())
        .padding(.horizontal, DS.Space.s3)
        .background(.bar)
    }
    #endif

    private var inputArea: some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            Text("측정값").dsFont(DS.TypeScale.h4)
            ForEach(template.groups) { group in
                let fields = template.inputs.filter { $0.group == group.key }
                let trials = template.trialCount(in: group.key)
                Text(group.labelKo).dsFont(DS.TypeScale.h5).accessibilityAddTraits(.isHeader)
                #if os(macOS)
                Table(fields) {
                    TableColumn("항목") { field in fieldHeading(field) }
                    TableColumnForEach(Array(1...trials), id: \.self) { trial in
                        TableColumn("\(trial)회") { field in inputCell(field, trial: trial) }
                    }
                }
                .frame(height: min(360, max(96, CGFloat(fields.count) * 52 + 36)))
                #else
                AnalysisTrialGrid(trials: trials, fields: fields, focusedCell: focusedInput?.cell) { field in
                    fieldHeading(field)
                } cell: { field, trial in
                    inputCell(field, trial: trial)
                }
                #endif
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fieldHeading(_ field: AnalysisTemplate.Input) -> some View {
        VStack(alignment: .leading) {
            Text(field.heading)
            Text(field.tag).font(.caption2).foregroundStyle(DS.Palette.textLabel)
        }
    }

    @ViewBuilder private func inputCell(_ field: AnalysisTemplate.Input, trial: Int, trialForm: Bool = false) -> some View {
        let key = AnalysisCell(group: field.group, key: field.key, trial: trial)
        let focus = InputFocus(cell: key)
        let raw = Binding<String>(get: { partial[key] ?? text(record(field, trial: trial)) },
                                  set: { edit($0, field: field, trial: trial) })
        VStack(alignment: .leading, spacing: DS.Space.tagY) {
            if field.valueType == .choice {
                Picker("\(field.heading) \(trial)회", selection: raw) {
                    Text("미기록").tag("")
                    ForEach(field.choices ?? [], id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(minHeight: trialForm ? DS.Layout.minimumTarget : nil)
                .accessibilityIdentifier("input-\(field.group)-\(field.key)-\(trial)")
            } else {
                let label = "\(field.heading) \(trial)회"
                let fieldView = TextField(label, text: raw, prompt: trialForm ? Text("미기록") : nil,
                                          axis: trialForm && field.valueType == .observation ? .vertical : .horizontal)
                    #if os(iOS)
                    .keyboardType(trialForm && (field.valueType == .numeric || field.valueType == .reference) ? .decimalPad : .default)
                    #endif
                    .focused($focusedInput, equals: focus)
                    .onKeyPress(keys: [.tab]) { press in
                        guard mobile else { return .ignored }
                        return moveFocus(from: focus, backward: press.modifiers.contains(.shift), trialForm: trialForm)
                    }
                    .onSubmit { focusedInput = nil }
                    .accessibilityIdentifier("input-\(field.group)-\(field.key)-\(trial)")
                if trialForm {
                    fieldView.textFieldStyle(.plain)
                        .padding(DS.Space.s2)
                        .frame(minHeight: DS.Layout.minimumTarget)
                        .background {
                            RoundedRectangle(cornerRadius: DS.Radius.md)
                                .strokeBorder(focusedInput == focus ? DS.Palette.accent700 : DS.Palette.textLabel)
                                .background(DS.Palette.surface, in: .rect(cornerRadius: DS.Radius.md))
                        }
                } else {
                    fieldView.textFieldStyle(.roundedBorder)
                }
            }
            draftMessage(for: focus, confirmed: text(record(field, trial: trial))) {
                edit(raw.wrappedValue, field: field, trial: trial)
            }
            if field.valueType == .reference, let confirmed = record(field, trial: trial) {
                let source = InputFocus(cell: key, source: true)
                let value = Binding(get: { sourceDrafts[key] ?? confirmed.referenceSource ?? "" },
                                    set: { saveSource($0, record: confirmed, focus: source) })
                TextField("\(field.labelKo) 출처", text: value)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: trialForm ? DS.Layout.minimumTarget : nil)
                    .focused($focusedInput, equals: source)
                    .onKeyPress(keys: [.tab]) { press in
                        guard mobile else { return .ignored }
                        return moveFocus(from: source, backward: press.modifiers.contains(.shift), trialForm: trialForm)
                    }
                    .accessibilityIdentifier("source-\(field.group)-\(field.key)-\(trial)")
                draftMessage(for: source, confirmed: confirmed.referenceSource ?? "") {
                    saveSource(value.wrappedValue, record: confirmed, focus: source)
                }
                if mobile, value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("계산에 반영하려면 출처를 입력하세요.").font(.caption).foregroundStyle(DS.Palette.textLabel)
                }
            }
            if !field.matchesPrecision(raw.wrappedValue) {
                Text("기록 정밀도와 다름").font(.caption2).foregroundStyle(DS.Palette.accent700)
            }
        }
    }

    @ViewBuilder private func draftMessage(for focus: InputFocus, confirmed: String, retry: @escaping () -> Void) -> some View {
        if mobile, let issue = draftIssues[focus] {
            Text(issue == .save ? "저장 실패 · 확정값: \(confirmed.isEmpty ? "미기록" : confirmed)"
                : "숫자 입력을 확인하세요 · 확정값: \(confirmed.isEmpty ? "미기록" : confirmed)")
                .font(.caption).foregroundStyle(DS.Palette.accent700)
                .accessibilityIdentifier("analysis-input-issue")
            if issue == .save {
                Button("재시도", action: retry).frame(minHeight: DS.Layout.minimumTarget)
            }
        }
    }

    private func saveSource(_ value: String, record: Measurement, focus: InputFocus) {
        record.referenceSource = value
        do {
            try save { [try SyncRecord.measurement(record)] }
            sourceDrafts[focus.cell] = nil
            draftIssues[focus] = nil
        } catch {
            if mobile {
                sourceDrafts[focus.cell] = value
                draftIssues[focus] = .save
            } else {
                alert = "출처를 저장하지 못했습니다"
            }
        }
    }

    private func showInput(_ cell: AnalysisCell) {
        selectedTrials[cell.group] = max(1, cell.trial)
        pendingFocus = cell
        page = .input
    }

    private func resultArea(_ result: AnalysisResult, trialForm: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text("계산 결과와 통계").dsFont(DS.TypeScale.h4)
            ForEach(result.confirmationNotes, id: \.self) { note in
                Label("확인 필요 · \(note.text)", image: "triangle-alert")
                    .font(.caption).foregroundStyle(DS.Palette.accent700)
                    .accessibilityIdentifier("analysis-source-warning")
            }
            if !result.problems.isEmpty {
                Label("입력 범위를 확인하세요", image: "circle-alert")
                    .foregroundStyle(DS.Palette.accent700)
                ForEach(result.problems, id: \.cell) { problem in
                    if trialForm {
                        Text(problem.label).font(.caption)
                        ForEach(problem.inputs, id: \.self) { cell in
                            if let field = template.inputs.first(where: { $0.group == cell.group && $0.key == cell.key }) {
                                Button("\(result.groupLabel(cell.group)) · \(cell.trial)회 · \(field.heading)") {
                                    showInput(cell)
                                }
                                .frame(minHeight: DS.Layout.minimumTarget, alignment: .leading)
                            }
                        }
                    } else {
                        Text(problem.label).font(.caption)
                    }
                }
            }
            if trialForm {
                ForEach(template.groups) { group in
                    ForEach(1...template.trialCount(in: group.key), id: \.self) { trial in
                        ForEach(template.inputs.filter { $0.group == group.key }) { field in
                            let cell = AnalysisCell(group: group.key, key: field.key, trial: trial)
                            let issue = draftIssues[InputFocus(cell: cell)]
                            let sourceIssue = draftIssues[InputFocus(cell: cell, source: true)]
                            let missingSource = field.valueType == .reference && result.readings[cell]?.number == nil
                                && result.readings[cell] != nil
                            if issue != nil || sourceIssue != nil || missingSource {
                                let message = issue == .save || sourceIssue == .save ? "저장 실패"
                                    : issue == .invalid ? "미완성 또는 잘못된 입력" : "출처 미입력"
                                let committed = text(record(field, trial: trial))
                                Button {
                                    showInput(cell)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text("\(group.labelKo) · \(trial)회 · \(field.heading)")
                                        Text("\(message) · 확정값: \(committed.isEmpty ? "미기록" : committed)").font(.caption)
                                    }
                                    .frame(minHeight: DS.Layout.minimumTarget, alignment: .leading)
                                }
                            }
                        }
                    }
                }
            }
            if result.calculated.isEmpty {
                Text(template.derived.isEmpty ? "관찰 실험입니다." : "측정값을 입력하면 계산 결과가 표시됩니다.")
                    .foregroundStyle(DS.Palette.textLabel)
            }
            ForEach(template.statistics) { stat in
                if let mean = result.statistic(.mean, of: stat.of, group: stat.group) {
                    let label = template.derived.first { $0.id == stat.id }?.labelKo ?? stat.of
                    VStack(alignment: .leading, spacing: DS.Space.s1) {
                        Text(label).dsFont(DS.TypeScale.h5)
                        Text("평균 \(mean.quantity)").dsFont(DS.TypeScale.cardTitle)
                        if let sd = result.statistic(.sd, of: stat.of, group: stat.group) { Text("표준편차 \(sd.quantity)") }
                        if let rsd = result.statistic(.rsd, of: stat.of, group: stat.group) { Text("RSD \(rsd.quantity)") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Space.s2)
                    .background(DS.Palette.surface)
                }
            }
            ForEach(result.regressions) { output in
                VStack(alignment: .leading, spacing: DS.Space.s1) {
                    Text(output.spec.labelKo).dsFont(DS.TypeScale.h5)
                    if let reason = output.reason {
                        Text(reason).foregroundStyle(DS.Palette.textLabel)
                    } else {
                        Text("계산값 (입력한 측정값으로 계산)").font(.caption).foregroundStyle(DS.Palette.textLabel)
                        if let slope = output.slope { Text("기울기 \(slope.quantity)").dsFont(DS.TypeScale.cardTitle) }
                        if let intercept = output.intercept { Text("절편 \(intercept.text)") }
                        if let r2 = output.rSquared { Text("R² \(r2.text)") }
                        if let energy = output.activationEnergy { Text("활성화에너지 Ea \(energy.quantity)").dsFont(DS.TypeScale.cardTitle) }
                        Text("사용한 점 \(output.count)개").font(.caption).foregroundStyle(DS.Palette.textLabel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DS.Space.s2)
                .background(DS.Palette.surface)
            }
            ForEach(template.derived) { definition in
                let values = definition.summary == true
                    ? result.calculated[.init(group: definition.group, key: definition.key, trial: 0)].map { [$0] } ?? []
                    : result.points(of: definition.key, group: definition.group).map(\.number)
                if !values.isEmpty {
                    Text("\(definition.labelKo) · \(values.map(\.quantity).joined(separator: " / "))")
                        .font(.caption)
                }
            }
            if LabBenchDefinition.definition(week: template.week)?.importsToAnalysis == true {
                Divider().padding(.vertical, DS.Space.s2)
                AnalysisSimulatedSection(session: session, template: template)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func previewPicker(trialForm: Bool) -> some View {
        if trialForm {
            editorPicker("미리보기 형식", selection: $preview) {
                ForEach(Preview.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } else {
            Picker("미리보기 형식", selection: $preview) {
                ForEach(Preview.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    private func previews(_ result: AnalysisResult, trialForm: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            Text("보고서 미리보기").dsFont(DS.TypeScale.h4)
            previewPicker(trialForm: trialForm).accessibilityIdentifier("analysis-preview")
            switch preview {
            case .table: tablePreview(result, trialForm: trialForm)
            case .graph: graphPreview(result, trialForm: trialForm)
            case .calculation:
                let text = result.calculationText
                Button("계산 과정 복사") { AnalysisTransfer.copyText(text) }
                    .keyboardShortcut("e", modifiers: .command).disabled(text.isEmpty)
                Text(text.isEmpty ? "표시할 계산 과정이 없습니다." : text).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private func tablePreview(_ result: AnalysisResult, trialForm: Bool) -> some View {
        if template.tables.indices.contains(tableIndex) {
            let spec = template.tables[tableIndex]
            let number = Binding(get: { tableNumbers[tableIndex] ?? tableIndex + 1 },
                                 set: { tableNumbers[tableIndex] = $0 })
            let report = result.reportTable(spec, number: number.wrappedValue, combinedStats: combinedStats)
            Picker("표", selection: $tableIndex) {
                ForEach(Array(template.tables.enumerated()), id: \.offset) { i, table in Text(table.title).tag(i) }
            }
            Stepper("표 번호 \(number.wrappedValue)", value: number, in: 1...99)
            if spec.kind == .statistics { Toggle("평균 ± 편차로 표시", isOn: $combinedStats) }
            let actions = trialForm ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            actions {
                Button(copied ? "복사됨" : "Word용 표 복사") {
                    if AnalysisTransfer.copy(report) { copied = true } else { alert = "표를 복사하지 못했습니다" }
                }
                .keyboardShortcut("e", modifiers: .command)
                Button("표 PNG 저장") { savePNG(AnalysisTableView(report: report, export: true), name: "표 \(number.wrappedValue)") }
            }
            .onChange(of: report.plainText) { _, _ in copied = false }
            AnalysisTableView(report: report, scrollGrid: trialForm)
        }
    }

    @ViewBuilder private func graphPreview(_ result: AnalysisResult, trialForm: Bool) -> some View {
        let charts = result.charts
        if let chart = charts.first(where: { $0.id == chartID }) ?? charts.first {
            Picker("그래프", selection: Binding(get: { chart.id }, set: { chartID = $0 })) {
                ForEach(charts) { Text($0.title).tag($0.id) }
            }
            Stepper("그림 번호 \(figureNumber)", value: $figureNumber, in: 1...99)
            if chart.baseline != nil { Toggle("기준선 표시", isOn: $showBaseline) }
            let simulation = simulationBaseline(for: chart)
            if simulation != nil { Toggle("시뮬레이션 이론값", isOn: $showSimulation) }
            let view = AnalysisChartView(model: chart, caption: figureNumber, showBaseline: showBaseline,
                                         simulation: showSimulation ? simulation : nil)
            Button("그래프 PNG 저장") { savePNG(view, name: "그림 \(figureNumber)") }
                .keyboardShortcut("e", modifiers: .command)
            AnalysisChartView(model: chart, caption: figureNumber, showBaseline: showBaseline,
                              simulation: showSimulation ? simulation : nil, wrapLegend: trialForm)
        } else {
            Text("반복 계산값이 있으면 그래프를 표시합니다.").foregroundStyle(DS.Palette.textLabel)
        }
    }

    private func simulationBaseline(for chart: AnalysisChart) -> Double? {
        switch (template.week, chart.id) {
        case (4, "main.naohConc"):
            return SimulationScenario.standardization.defaultConditions.baseMolarity
        case (5, "phenol.aceticConc"), (5, "methyl.aceticConc"):
            return SimulationScenario.indicatorComparison.defaultConditions.acidMolarity
        case (5, "phenol.aceticPercent"), (5, "methyl.aceticPercent"):
            guard let mass = catalog.reagents.first(where: { $0.id == "acetic-acid" })?.molarMass?.value else { return nil }
            return try? AnalysisFormula.massVolumePercent.evaluate(
                [SimulationScenario.indicatorComparison.defaultConditions.acidMolarity, mass])
        default: return nil
        }
    }

    private func record(_ field: AnalysisTemplate.Input, trial: Int) -> Measurement? {
        session.measurements?.filter {
            $0.kind == .measured && $0.quantityKey == field.key && $0.trial == trial
                && ($0.groupKey == field.group ||
                    ($0.groupKey == nil && template.inputs.filter { $0.key == field.key }.count == 1))
        }.max { $0.recordedAt < $1.recordedAt }
    }

    private func text(_ record: Measurement?) -> String {
        guard let record else { return "" }
        return record.rawText.isEmpty ? record.textValue ?? String(record.value) : record.rawText
    }

    private func edit(_ raw: String, field: AnalysisTemplate.Input, trial: Int) {
        let key = AnalysisCell(group: field.group, key: field.key, trial: trial)
        let focus = InputFocus(cell: key)
        let raw = mobile && (field.valueType == .numeric || field.valueType == .reference)
            ? raw.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".") : raw
        if !field.accepts(raw) {
            if mobile {
                partial[key] = raw
                draftIssues[focus] = .invalid
            } else if (field.valueType == .numeric || field.valueType == .reference),
               ["-", "+", "−", ".", "-.", "−.", "+."].contains(raw) { partial[key] = raw }
            return
        }
        let current = record(field, trial: trial)
        do {
            if raw.isEmpty {
                if let current {
                    let change = SyncRecord(key: SyncKey(.measurement, current.id), body: nil)
                    context.delete(current)
                    try save { [change] }
                }
                sourceDrafts[key] = nil
                draftIssues[InputFocus(cell: key, source: true)] = nil
            } else {
                let value = AnalysisTemplate.Input.number(raw) ?? 0
                let measured: Measurement
                if let current {
                    measured = current
                } else {
                    measured = try Measurement.userEntered(quantityKey: field.key, trial: trial, value: value,
                                                            unit: field.unit.isEmpty ? "—" : field.unit, in: session)
                    context.insert(measured)
                }
                measured.rawText = raw
                measured.value = value
                measured.valueType = field.valueType.rawValue
                measured.textValue = field.valueType == .observation || field.valueType == .choice ? raw : nil
                measured.isEstimate = field.isEstimate == true
                measured.groupKey = field.group
                try save { [try SyncRecord.measurement(measured)] }
            }
            partial[key] = nil
            draftIssues[focus] = nil
        } catch {
            if mobile {
                partial[key] = raw
                draftIssues[focus] = .save
            } else {
                partial[key] = nil
                alert = raw.isEmpty ? "측정값 삭제를 저장하지 못했습니다" : "측정값을 저장하지 못했습니다"
            }
        }
    }

    private func save(_ changes: () throws -> [SyncRecord]) throws {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LAB_UI_TEST_FAIL_MEASUREMENT_SAVE"] == "1" {
            context.rollback()
            throw CocoaError(.fileWriteUnknown)
        }
        #endif
        try RecordSyncStore.save(in: context, changes: changes)
    }

    private func savePNG<V: View>(_ view: V, name: String) {
        guard let document = AnalysisTransfer.png(view) else { alert = "PNG를 만들지 못했습니다"; return }
        export = document
        exportName = name
        exporting = true
    }
}


#if os(iOS)
private struct AnalysisKeyboardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: DS.Layout.minimumTarget, minHeight: DS.Layout.minimumTarget)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
#endif


#if os(iOS)
private struct AnalysisTrialGrid<Heading: View, Cell: View>: View {
    let trials: Int
    let fields: [AnalysisTemplate.Input]
    let focusedCell: AnalysisCell?
    @ViewBuilder let heading: (AnalysisTemplate.Input) -> Heading
    @ViewBuilder let cell: (AnalysisTemplate.Input, Int) -> Cell
    @State private var offset: CGFloat = 0

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: DS.Space.s2, verticalSpacing: DS.Space.s2) {
                    GridRow {
                        pinned { Text("항목").font(.caption).accessibilityAddTraits(.isHeader) }
                        ForEach(1...trials, id: \.self) { trial in
                            Text("\(trial)회").font(.caption).accessibilityAddTraits(.isHeader)
                        }
                    }
                    ForEach(fields) { field in
                        GridRow {
                            pinned { heading(field) }
                            ForEach(1...trials, id: \.self) { trial in
                                cell(field, trial)
                                    .frame(width: DS.Layout.analysisTrialWidth)
                                    .id(AnalysisCell(group: field.group, key: field.key, trial: trial))
                            }
                        }
                    }
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.contentOffset.x + geometry.contentInsets.leading)
            } action: { _, value in offset = value }
            .onChange(of: focusedCell) { _, value in
                if let value, fields.contains(where: { $0.group == value.group && $0.key == value.key }) {
                    scroll.scrollTo(value, anchor: .center)
                }
            }
        }
    }

    private func pinned<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(width: DS.Layout.analysisFieldLabelWidth, alignment: .leading)
            .background(DS.Palette.bg)
            .offset(x: offset)
            .zIndex(1)
    }
}
#endif
