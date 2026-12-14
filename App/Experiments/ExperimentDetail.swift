import SwiftData
import SwiftUI

struct ExperimentDetail: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var runs: [SimulationRun]
    @State private var draftMemo = ""
    @State private var memoBaseline = ""
    @State private var draftRevision: Int64?
    @State private var editingMemo = false
    @State private var deletingRun: SimulationRun?
    @State private var deleteFailed = false
    @State private var memoOpenFailed = false
    let project: ExperimentProject
    let editProject: () -> Void
    let schedule: ExperimentSchedule
    let reagents: [Reagent]
    let memo: String
    let memoRevision: () throws -> Int64?
    let saveMemo: (String, String, Int64?) throws -> Void
    let editDate: () -> Void
    let rehearse: () -> Void
    /// 실험대의 「측정 기록」 진입. 실험대가 있는 주차에만 넘깁니다.
    var record: (() -> Void)?
    let analysisAvailable: Bool
    let analysis: () -> Void
    /// 프로젝트 파일을 열 때의 경고 문구와 읽기 전용 여부(이 앱에 없는 템플릿·시약을 참조할 때 true).
    var notice: [String] = []
    var locked = false

    init(project: ExperimentProject, editProject: @escaping () -> Void, schedule: ExperimentSchedule, reagents: [Reagent], memo: String, memoRevision: @escaping () throws -> Int64?,
         saveMemo: @escaping (String, String, Int64?) throws -> Void, editDate: @escaping () -> Void,
         rehearse: @escaping () -> Void, record: (() -> Void)? = nil, analysisAvailable: Bool, analysis: @escaping () -> Void,
         notice: [String] = [], locked: Bool = false) {
        self.project = project
        self.editProject = editProject
        self.schedule = schedule
        self.reagents = reagents
        self.memo = memo
        self.memoRevision = memoRevision
        self.saveMemo = saveMemo
        self.editDate = editDate
        self.rehearse = rehearse
        self.record = record
        self.analysisAvailable = analysisAvailable
        self.analysis = analysis
        self.notice = notice
        self.locked = locked
        let week = schedule.id
        let projectID = project.recordID
        _runs = Query(filter: #Predicate<SimulationRun> { $0.week == week && $0.projectID == projectID },
                      sort: \SimulationRun.recordedAt, order: .reverse)
    }

    var body: some View {
        List {
            ProjectNoticeSection(lines: notice)
            Section {
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    Text(project.title)
                        .dsFont(DS.Layout.isPhone && typeSize.isAccessibilitySize ? DS.TypeScale.cardTitle : DS.TypeScale.h3)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("experiment-detail")
                    if !DS.Layout.isPhone { lectureDetails }
                }
                Label(schedule.dateLabel, image: "calendar").dsFont(DS.TypeScale.body)
                    .accessibilityIdentifier("project-schedule-date")
                if DS.Layout.isPhone {
                    if analysisAvailable {
                        Button(action: analysis) {
                            Text("측정값 기록")
                                .frame(maxWidth: .infinity, minHeight: DS.Layout.minimumTarget, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(locked)
                        .accessibilityIdentifier("experiment-data")
                    } else {
                        Label("측정 템플릿 준비 중", image: "clipboard-list")
                            .foregroundStyle(DS.Palette.textLabel)
                    }
                }
                ExperimentStatusBadge(status: project.recordID != nil && schedule.status == .planned && !runs.isEmpty
                                      ? .rehearsed : schedule.status)
                Button("이름 · 폴더 변경", image: .pencil, action: editProject)
                    .disabled(locked)
                    .accessibilityIdentifier("project-edit")
                Button("실험일 지정", image: .calendarPlus, action: editDate)
                    .disabled(locked)
                    .accessibilityIdentifier("detail-schedule-date")
                if DS.Layout.isPhone {
                    RehearsalButton(experiment: schedule.experiment, action: rehearse).disabled(locked)
                    VStack(alignment: .leading, spacing: DS.Space.s2) { lectureDetails }
                }
            }
            if record != nil || !DS.Layout.isPhone {
                Section {
                    if let record {
                        Button("측정 기록 시작", image: .clipboardList, action: record)
                            .buttonStyle(.borderedProminent)
                            .disabled(locked)
                            .accessibilityIdentifier("experiment-bench")
                    }
                    if !DS.Layout.isPhone {
                        RehearsalButton(experiment: schedule.experiment, action: rehearse).disabled(locked)
                        Button("데이터", image: .chartLine, action: analysis)
                            .disabled(locked)
                            .accessibilityIdentifier("experiment-data")
                    }
                }
            }
            Section("실험 메모") {
                if !memo.isEmpty { Text(memo) }
                Button(memo.isEmpty ? "메모 쓰기" : "메모 편집", image: .squarePen) {
                    do {
                        draftRevision = try memoRevision()
                        memoBaseline = memo
                        draftMemo = memo
                        editingMemo = true
                    } catch {
                        memoOpenFailed = true
                    }
                }
                .disabled(locked)
            }
            Section("사용 시약") {
                if reagents.isEmpty {
                    // 8~13주차: reagents.json에 목록이 없으면 실험대 정의의 시약을 출처별로 보여 줍니다.
                    let groups = LabBenchDefinition.definition(week: schedule.id)?.reagentGroups
                    if let groups, !(groups.confirmed + groups.estimated).isEmpty {
                        BenchReagentList(confirmed: groups.confirmed, estimated: groups.estimated)
                    } else {
                        Text("추후 추가 예정").foregroundStyle(DS.Palette.textLabel)
                    }
                }
                ForEach(reagents) { reagent in
                    NavigationLink { ReagentDetail(reagent: reagent) } label: { ReagentRow(reagent: reagent) }
                }
            }
            if !runs.isEmpty {
                Section("리허설 결과") {
                    ForEach(runs) { run in
                        VStack(alignment: .leading) {
                            Text(run.recordedAt, format: .dateTime.year().month().day().hour().minute())
                            Text(rehearsalSummary(run)).foregroundStyle(.secondary)
                        }
                        .contextMenu {
                            Button("리허설 결과 삭제", image: .trash2, role: .destructive) { deletingRun = run }
                        }
                    }
                }
            }
        }
        .navigationTitle(project.title)
        .symbolRenderingMode(.hierarchical)
        .sheet(isPresented: $editingMemo) {
            ProjectMemo(draft: draftMemo) { text in
                try saveMemo(text, memoBaseline, draftRevision)
            }
        }
        .confirmationDialog("리허설 결과를 삭제할까요?", isPresented: Binding(
            get: { deletingRun != nil }, set: { if !$0 { deletingRun = nil } }
        ), presenting: deletingRun) { run in
            Button("삭제", role: .destructive) {
                do {
                    let change = run.syncID.map { SyncRecord(key: SyncKey(.run, $0), body: nil) }
                    context.delete(run)
                    try RecordSyncStore.save(in: context) { change.map { [$0] } ?? [] }
                } catch { deleteFailed = true }
                deletingRun = nil
            }
        }
        .alert("메모를 열지 못했습니다", isPresented: $memoOpenFailed) { Button("확인", role: .cancel) {} }
        .alert("리허설 결과를 삭제하지 못했습니다", isPresented: $deleteFailed) { Button("확인", role: .cancel) {} }
    }

    @ViewBuilder private var lectureDetails: some View {
        if project.title != schedule.experiment.title {
            Text(schedule.experiment.title).dsFont(DS.TypeScale.body)
        }
        if let subtitle = schedule.experiment.subtitle {
            Text(subtitle).dsFont(DS.TypeScale.body)
        }
    }

    private func rehearsalSummary(_ run: SimulationRun) -> String {
        let value = simNumber(run.userReadingML)
        let reference = simNumber(run.endpointML)
        switch run.week {
        case 2: return "평균 \(value) mL · 공칭 \(reference) mL"
        case 3: return "침전 질량 \(value) g · 이론 \(reference) g"
        case 6: return "완충액 pH \(reference) · 물 pH \(value)"
        case 8: return "평형 이동 모의 리허설 완료"
        case 9: return "반응속도론 모의 리허설 완료 (추정 조건)"
        case 10: return "열량계 모의 리허설 완료 (추정 조건)"
        case 11: return "재결정 모의 리허설 완료 (가상 시료·추정 조건)"
        case 12: return "금속 반응성 모의 리허설 완료 (추정 관찰)"
        case 13: return "기체 법칙 모의 리허설 완료 (추정 조건)"
        default: return "판독 \(value) mL · 기준 \(reference) mL"
        }
    }
}

/// 프로젝트 파일을 열 때의 경고(누락 템플릿·시약, 다른 버전에서 저장됨). 문구가 없으면 아무것도 보이지 않습니다.
struct ProjectNoticeSection: View {
    let lines: [String]

    var body: some View {
        if !lines.isEmpty {
            Section {
                ForEach(lines, id: \.self) { line in
                    Label(line, image: "triangle-alert")
                        .foregroundStyle(DS.Palette.accent700)
                }
            }
            .accessibilityIdentifier("project-open-notice")
        }
    }
}

struct RehearsalButton: View {
    let experiment: Experiment
    let action: () -> Void

    var body: some View {
        if DS.Layout.isPhone {
            Label(experiment.engineImplemented ? "iPad·Mac에서 이용" : "시뮬레이터 준비 중", image: "flask-conical")
                .dsFont(DS.TypeScale.caption)
                .foregroundStyle(DS.Palette.textLabel)
                .accessibilityIdentifier("sim-device-notice")
        } else {
            Button(experiment.engineImplemented ? "리허설 시작" : "시뮬레이터 준비 중",
                   image: .play, action: action)
                .buttonStyle(.bordered)
                .disabled(!experiment.engineImplemented)
                .accessibilityIdentifier("experiment-rehearse")
        }
    }
}

struct ScheduleDateEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var saveFailed = false
    let save: (Date) throws -> Void

    init(schedule: ExperimentSchedule, save: @escaping (Date) throws -> Void) {
        _date = State(initialValue: schedule.date ?? .now)
        self.save = save
    }

    var body: some View {
        ExperimentEditSheet(title: "실험일 지정", saveID: "date-save", cancel: { dismiss() }, save: {
            do {
                try save(date)
                dismiss()
            } catch {
                saveFailed = true
            }
        }) {
            DatePicker("실험일", selection: $date, displayedComponents: .date)
                .datePickerStyle(.compact)
                .environment(\.calendar, ExperimentSchedule.calendar)
                .environment(\.timeZone, ExperimentSchedule.calendar.timeZone)
                .environment(\.locale, Locale(identifier: "ko_KR"))
        }
        .presentationDetents([.medium, .large])
        .alert("실험일을 저장하지 못했습니다", isPresented: $saveFailed) {
            Button("확인", role: .cancel) {}
        }
    }
}

struct ExperimentEditSheet<Content: View>: View {
    let title: String
    var saveID = "memo-save"
    let cancel: () -> Void
    let save: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            Form { content() }
                .navigationTitle(title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("취소", role: .cancel, action: cancel)
                            .accessibilityIdentifier("experiment-edit-cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("저장", action: save).accessibilityIdentifier(saveID)
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 250)
        #endif
    }
}

/// 실험대 정의의 시약을 "확인된"과 "추정·미확정" 묶음으로 보여 줍니다. 몰질량·CAS·안전 정보는 reagents.json에 없으므로 싣지 않습니다.
struct BenchReagentList: View {
    let confirmed: [LabBenchItem]
    let estimated: [LabBenchItem]

    var body: some View {
        group("확인된 시약", confirmed)
        group("추정·미확정 시약 (앱 기본값·확인 필요)", estimated)
        Text("시약 상세 정보는 추후 시약 데이터에 추가됩니다")
            .dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [LabBenchItem]) -> some View {
        if !items.isEmpty {
            Text(title).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: DS.Space.s1) {
                    Text(item.name).dsFont(DS.TypeScale.cardTitle)
                    if let detail = item.detail { Text(detail).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel) }
                    if let source = item.source { SourceBadge(source: source, needsConfirmation: item.needsConfirmation) }
                }
                .accessibilityElement(children: .combine)
                .frame(minHeight: DS.Layout.isPhone ? DS.Layout.minimumTarget : nil)
            }
        }
    }
}
