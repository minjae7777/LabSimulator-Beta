import SwiftData
import SwiftUI

struct AnalysisProjectList: View {
    let projects: [ExperimentProject]
    let templates: [AnalysisTemplate]

    var body: some View {
        List(projects) { project in
            NavigationLink(value: RootView.Route.analysis(project.id)) {
                VStack(alignment: .leading, spacing: DS.Space.s1) {
                    Text(project.title)
                        .dsFont(DS.TypeScale.cardTitle)
                    if let template = templates.first(where: { $0.week == project.templateWeek }) {
                        Text(template.status == .draft ? "초안 — 검토 후 확정" : template.basis)
                            .dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
                    }
                }
            }
            .accessibilityIdentifier(project.catalogWeek.map { "analysis-week-\($0)" } ?? "analysis-project-\(project.id)")
        }
        .navigationTitle("데이터")
        .accessibilityIdentifier("destination-data")
    }
}

struct AnalysisSessions: View {
    @Environment(FlaskReleaseCache.self) private var releaseCache
    @Environment(\.modelContext) private var context
    @Query private var sessions: [MeasurementSession]
    @State private var title: String?
    @State private var failed = false
    @State private var deleting: MeasurementSession?
    @Binding var creating: Bool
    let project: ExperimentProject
    let experiment: Experiment
    let templates: [AnalysisTemplate]
    let reagents: ReagentCatalog
    let open: (MeasurementSession) -> Void

    init(project: ExperimentProject, experiment: Experiment, templates: [AnalysisTemplate], reagents: ReagentCatalog, creating: Binding<Bool>, open: @escaping (MeasurementSession) -> Void) {
        self.project = project
        self.experiment = experiment
        self.templates = templates
        self.reagents = reagents
        self.open = open
        _creating = creating
        let week = experiment.week
        let projectID = project.recordID
        let benchVersion = KHPBenchRecords.sessionVersion
        _sessions = Query(filter: #Predicate<MeasurementSession> {
                              $0.week == week && $0.projectID == projectID && ($0.templateVersion == nil || $0.templateVersion != benchVersion)
                          },
                          sort: \MeasurementSession.createdAt, order: .reverse)
    }

    private var content: PublishedKHP? {
        experiment.week == 4 ? releaseCache.khp : nil
    }

    static func availableTemplate(for week: Int, templates: [AnalysisTemplate], content: PublishedKHP?) -> AnalysisTemplate? {
        (week == 4 ? content?.template : nil)
            ?? templates.filter { $0.week == week }.max { $0.version < $1.version }
    }

    var body: some View {
        let selectedContent = content
        return Group {
            if let template = Self.availableTemplate(for: experiment.week, templates: templates, content: selectedContent) {
                let defaultTitle = template.groups.count > 1 && template.week != 4
                    ? experiment.title : template.groups.first?.labelKo ?? experiment.title
                let sessionTitle = Binding(get: { title ?? defaultTitle }, set: { title = $0 })
                List {
                    Section {
                        if template.status == .draft {
                            Label("초안 — 검토 후 확정", image: "file-clock")
                                .foregroundStyle(DS.Palette.accent700)
                        }
                        Button("새 세션", image: .plus) { creating = true }
                            #if !os(macOS)
                            .keyboardShortcut("n", modifiers: .command)
                            #endif
                            .accessibilityIdentifier("analysis-new-session")
                    }
                    Section("세션") {
                        if sessions.isEmpty {
                            Text("측정값을 기록할 세션을 만드세요.").foregroundStyle(DS.Palette.textLabel)
                        }
                        ForEach(sessions) { session in
                            NavigationLink(value: RootView.Route.analysisSession(session.persistentModelID, project.id)) {
                                VStack(alignment: .leading, spacing: DS.Space.s1) {
                                    Text(session.title).dsFont(DS.TypeScale.cardTitle)
                                    Text(session.createdAt, format: .dateTime.year().month().day())
                                        .font(.caption).foregroundStyle(DS.Palette.textLabel)
                                }
                            }
                            .accessibilityIdentifier("analysis-session")
                            .contextMenu {
                                Button("세션 삭제", image: .trash2, role: .destructive) { deleting = session }
                            }
                        }
                    }
                }
                .alert("새 세션", isPresented: $creating) {
                    TextField("세션 제목", text: sessionTitle)
                    Button("취소", role: .cancel) { title = nil }
                    Button("만들기") {
                        create(template, content: selectedContent, title: sessionTitle.wrappedValue)
                        title = nil
                    }
                    .disabled(sessionTitle.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                ContentUnavailableView("측정 템플릿 준비 중", image: "clipboard-list",
                                       description: Text("실험 자료가 확보되면 이 실험의 입력 항목이 추가됩니다."))
            }
        }
        .navigationTitle("\(project.title) · 분석 세션")
        .confirmationDialog("세션과 하위 측정값을 삭제할까요?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { session in
            Button("삭제", role: .destructive) {
                do { try RecordSyncStore.delete(session, in: context) }
                catch { failed = true }
                deleting = nil
            }
        }
        .alert("세션 변경을 저장하지 못했습니다", isPresented: $failed) {
            Button("확인", role: .cancel) {}
        }
    }

    private func create(_ template: AnalysisTemplate, content: PublishedKHP?, title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            let session = try MeasurementSession.capturing(title: name, template: template, content: content,
                                                       reagents: project.recordID != nil ? reagents : nil)
            session.projectID = project.recordID
            context.insert(session)
            try RecordSyncStore.save(in: context) { [try SyncRecord.session(session)] }
            open(session)
        } catch {
            context.rollback()
            failed = true
        }
    }
}


struct AnalysisSessionEditor: View {
    let session: MeasurementSession
    let templates: [AnalysisTemplate]
    let reagents: ReagentCatalog

    var body: some View {
        if let (template, catalog) = session.analysisSnapshot(templates: templates, reagents: reagents) {
            AnalysisEditor(session: session, template: template, catalog: catalog)
        } else {
            ContentUnavailableView("이 세션의 측정 템플릿을 열 수 없습니다", image: "triangle-alert")
        }
    }
}

@MainActor extension MeasurementSession {
    static func capturing(title: String, template: AnalysisTemplate, content: PublishedKHP?, reagents: ReagentCatalog? = nil) throws -> MeasurementSession {
        let encoder = JSONEncoder()
        let session = MeasurementSession(week: template.week, title: title)
        session.templateWeek = template.week
        session.templateVersion = template.version
        session.templateData = try encoder.encode(template)
        if let content {
            session.releaseID = content.releaseID
            session.contentVersion = content.package.experimentVersion
            session.reagentData = try encoder.encode(content.reagents)
        } else if let reagents {
            session.reagentData = try encoder.encode(reagents)
        }
        return session
    }

    func analysisSnapshot(templates: [AnalysisTemplate], reagents: ReagentCatalog) -> (AnalysisTemplate, ReagentCatalog)? {
        let decoder = JSONDecoder()
        let snapshot = templateData.flatMap { try? decoder.decode(AnalysisTemplate.self, from: $0) }
        if releaseID != nil {
            guard let snapshot, let reagentData,
                  let saved = try? decoder.decode(ReagentCatalog.self, from: reagentData) else { return nil }
            return (snapshot, saved)
        }
        let bundled = templates.first {
            $0.week == (templateWeek ?? week) && (templateVersion == nil || $0.version == templateVersion)
        }
        let saved = reagentData.flatMap { try? decoder.decode(ReagentCatalog.self, from: $0) }
        return (snapshot ?? bundled).map { ($0, saved ?? reagents) }
    }
}

#if os(macOS)
extension FocusedValues {
    @Entry var newAnalysisSession: Binding<Bool>?
}

struct AnalysisCommands: Commands {
    @FocusedValue(\.newAnalysisSession) private var newSession

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("새 세션") { newSession?.wrappedValue = true }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(newSession == nil)
        }
    }
}
#endif
