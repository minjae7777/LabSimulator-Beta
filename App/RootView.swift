import SwiftData
import UniformTypeIdentifiers
import SwiftUI

enum Destination: String, CaseIterable {
    case home = "홈", experiments = "실험", data = "데이터", equipment = "기구장", reagents = "시약 정보", settings = "설정"

    var title: String {
        switch self {
        case .reagents: "시약장"
        case .experiments: "실험 프로젝트"
        default: rawValue
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .experiments: "flask-conical"
        case .data: "chart-line"
        case .equipment: "beaker-line"
        case .reagents: "bottle"
        case .settings: "settings"
        }
    }

    /// UI 테스트 식별자(`workspace-nav-…`)의 키. 아이콘 이름과 분리해 아이콘을 바꿔도 식별자가 유지됩니다.
    var navID: String {
        switch self {
        case .home: "house"
        case .experiments: "flask"
        case .data: "chart.xyaxis.line"
        case .equipment: "shippingbox"
        case .reagents: "book"
        case .settings: "gearshape"
        }
    }

    #if os(macOS)
    var shortcut: KeyEquivalent {
        switch self {
        case .home: "1"
        case .experiments: "2"
        case .data: "3"
        case .reagents: "4"
        case .settings: "5"
        case .equipment: "6"
        }
    }
    #endif
}

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.legacyRecordContext) private var legacyContext
    @Environment(RecordSyncAccount.self) private var syncAccount
    @Query private var progress: [ExperimentProgress]
    // 기본 주차 기록은 recordsContext(catalog) == modelContext(로그인 시 계정 저장소)에 쓰이므로, 같은 컨테이너를 읽는 @Query와 일치합니다.
    @Query(filter: #Predicate<MeasurementSession> { $0.projectID == nil }) private var defaultSessions: [MeasurementSession]
    @Query(filter: #Predicate<SimulationRun> { $0.projectID == nil }) private var defaultRuns: [SimulationRun]
    @SceneStorage("phase3.destination") private var storedDestination = Destination.home.rawValue
    #if os(macOS)
    @State private var experimentPath: [Route] = RootView.launchPath
    @State private var analysisPath: [Route] = []
    @State private var utilityPath: [Route] = []
    @State private var experimentDestination: Destination = .home
    @State private var benchModel: KHPBenchModel?
    @State private var projectBenchModel: KHPBenchModel?
    @State private var benchProjectID: String?
    @State private var local = LocalProjectController()
    @State private var showImporter = false
    /// 폴더 선택 단계를 기다리는 열기. nil이면 가져오기 패널은 .labproj 선택용.
    @State private var pendingOpen: PendingOpen?
    #else
    @State private var mobilePaths: [Destination: [Route]] = [.home: RootView.launchPath]
    #endif
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var creatingAnalysisSession = false
    @State private var editingDate: ExperimentSchedule?
    @State private var dateProject: ExperimentProject?
    @AppStorage("experimentProjects.v1") private var libraryData = Data()
    @State private var editingProject: ExperimentProject?
    @State private var editingFolder: ProjectFolder?

    private var library: ProjectLibrary? {
        libraryData.isEmpty ? ProjectLibrary() : try? JSONDecoder().decode(ProjectLibrary.self, from: libraryData)
    }

    private var experiments: [Experiment] { (try? catalogs.get().0) ?? [] }
    private var projects: [ExperimentProject] { (library ?? ProjectLibrary()).projects(
        for: experiments,
        recordedWeeks: ProjectLibrary.recordedWeeks(progress: progress, sessions: defaultSessions, runs: defaultRuns)) }
    private var folders: [ProjectFolder] { library?.folders ?? [] }

    private func saveLibrary(_ update: (inout ProjectLibrary) -> Void) throws {
        guard var library else { throw CocoaError(.fileReadCorruptFile) }
        update(&library)
        libraryData = try JSONEncoder().encode(library)
    }

    private func saveProject(_ project: ExperimentProject) throws {
        try saveLibrary { $0.save(project) }
    }

    private func editProject(_ project: ExperimentProject) {
        editingProject = project
    }

    private func editFolder(_ folder: ProjectFolder) {
        editingFolder = folder
    }
    private let templates = (try? AnalysisTemplateCatalog.load().templates) ?? []
    private let catalogs = Result { (try CatalogLoader.experiments().experiments, try CatalogLoader.reagents()) }

    enum Route: Hashable {
        case project(String)
        case folder(UUID)
        case rehearsal(String)
        case bench(String)
        case analysis(String)
        case analysisSession(PersistentIdentifier, String)
        case equipment(EquipmentItem)
        case equipmentCabinet
        case reagentCabinet
    }

    /// DEBUG UI 검증용: LAB_UI_TEST_BENCH=record|rehearsal이면 4주차 실험대에서 시작합니다.
    private static var launchPath: [Route] {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["LAB_UI_TEST_BENCH"] {
        case "record": return [.bench("catalog-4")]
        case "rehearsal": return [.rehearsal("catalog-4")]
        default: break
        }
        #endif
        return []
    }

    private var destination: Destination { Destination(rawValue: storedDestination) ?? .home }

    #if os(macOS)
    private var selection: Binding<Destination?> {
        Binding(get: { destination }, set: { value in
            guard let value else { return }
            if value == .home || value == .experiments { experimentPath = [] }
            if value == .data { analysisPath = [] }
            openDocument(value)
        })
    }
    #endif

    var body: some View {
        Group {
            #if os(iOS)
            mobileTabs
                .onAppear {
                    if !Self.launchPath.isEmpty { storedDestination = Destination.home.rawValue }
                }
            #else
            macWorkspace
                .focusedSceneValue(\.labDestination, selection)
                .focusedSceneValue(\.newAnalysisSession,
                                   canCreateAnalysisSession ? $creatingAnalysisSession : nil)
                .focusedSceneValue(\.openLocalProject, openPanel)
                .focusedSceneValue(\.saveLocalProject,
                                   canSaveLocalProject ? currentLocalProject.map { LocalProjectSaveAction(projectID: $0.id) { saveLocalProject() } } : nil)
                .onAppear {
                    if destination == .experiments { experimentDestination = .experiments }
                    if !Self.launchPath.isEmpty { storedDestination = Destination.home.rawValue }
                }
            #endif
        }
        .tint(DS.Palette.accent700)
        #if os(macOS)
        .onOpenURL { if $0.isFileURL { openLabproj($0) } }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: pendingOpen == nil ? [LocalProjectAccess.projectType] : [.folder]) { result in
            handleImport(result)
        }
        .fileDialogMessage(pendingOpen.map { "이 파일이 있는 폴더를 선택해 주세요: \($0.url.lastPathComponent)" } ?? "")
        // 폴더 선택은 그 파일이 있는 폴더에서 시작해 「열기」만 누르면 되게 한다.
        .fileDialogDefaultDirectory(pendingOpen?.url.deletingLastPathComponent())
        .task(id: currentLocalProject?.id) {
            guard currentLocalProject != nil else { return }
            await local.watch { refreshLocalDirty() }
        }
        .onChange(of: libraryData) { refreshLocalDirty() }
        .sheet(item: $local.conflict) { project in
            ProjectConflictSheet(useFile: { resolveConflict(project, folder: nil) },
                                 keepCopy: { resolveConflict(project, folder: $0) },
                                 cancel: { local.conflict = nil })
        }
        .alert(local.alert?.title ?? "", isPresented: Binding(get: { local.alert != nil }, set: { if !$0 { local.alert = nil } }),
               presenting: local.alert) { _ in
            Button("확인", role: .cancel) {}
        } message: { Text($0.message) }
        #endif
        .sheet(item: $editingDate) { schedule in
            ScheduleDateEditor(schedule: schedule) { date in
                let day = ExperimentSchedule.calendar.startOfDay(for: date)
                if var project = dateProject, project.recordID != nil {
                    project.scheduledDate = day
                    try saveProject(project)
                } else {
                    try updateProgress(schedule.id) { $0.scheduledDate = day }
                }
            }
        }
        .sheet(item: $editingProject) { project in
            // sheet 안에서 별도 @State를 읽으면 이전 값이 남을 수 있어, 목록에 없는 id를 새 프로젝트로 봅니다.
            let isNew = !projects.contains { $0.id == project.id }
            ExperimentProjectEditor(draft: project, isNew: isNew, experiments: experiments,
                                    folders: folders) { updated, folder in
                var updated = updated
                #if os(macOS)
                if isNew { updated = try createLocalProject(updated, folder: folder) }
                #endif
                try saveProject(updated)
                if isNew || project.folderID != updated.folderID {
                    #if os(macOS)
                    showProjectLocation(updated, in: $experimentPath)
                    #else
                    showProjectLocation(updated, in: mobilePath(for: destination))
                    #endif
                }
            }
        }
        .sheet(item: $editingFolder) { folder in
            ProjectFolderEditor(draft: folder, isNew: folder.name.isEmpty) { updated in
                try saveLibrary { $0.save(updated) }
            }
        }
    }

    /// 프로젝트 화면에 들어갈 때: 로컬 프로젝트는 파일과 맞춘 뒤, 최근 연 시각과 함께 목록에 한 번에 저장합니다.
    private func openProject(_ project: ExperimentProject) {
        #if os(macOS)
        if case .local? = project.storage, let catalog = localCatalog,
           let updated = local.open(project, catalog: catalog, in: recordsContext(project)) {
            try? saveLibrary { $0.markOpened(updated); $0.save(updated) }
            return
        }
        #endif
        try? saveLibrary { $0.markOpened(project) }
    }

    private func openNotice(_ project: ExperimentProject) -> (lines: [String], locked: Bool) {
        #if os(macOS)
        let notice = local.notice(for: project.id)
        return (notice?.lines ?? [], notice?.locked ?? false)
        #else
        return ([], false)
        #endif
    }

    private func showProjectLocation(_ project: ExperimentProject, in path: Binding<[Route]>) {
        path.wrappedValue = (project.folderID.map { [.folder($0)] } ?? []) + [.project(project.id)]
    }

    #if os(macOS)
    private func openDocument(_ value: Destination) {
        switch value {
        case .home, .experiments: experimentDestination = value
        case .data: break
        case .equipment, .reagents, .settings:
            if value != destination { utilityPath = [] }
        }
        creatingAnalysisSession = false
        storedDestination = value.rawValue
    }

    private var activePath: Binding<[Route]> {
        switch destination {
        case .home, .experiments: $experimentPath
        case .data: $analysisPath
        case .equipment, .reagents, .settings: $utilityPath
        }
    }

    private var canCreateAnalysisSession: Bool {
        guard case .analysis(let id) = activePath.wrappedValue.last,
              let week = projects.first(where: { $0.id == id })?.templateWeek else { return false }
        return templates.contains { $0.week == week }
    }

    private var openProjectTitle: String? {
        switch experimentPath.last {
        case .project(let id), .rehearsal(let id), .bench(let id):
            projects.first { $0.id == id }?.title
        default: nil
        }
    }

    private var macWorkspace: some View {
        navigationStack(for: destination, path: activePath)
            .id(activeDocument)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    HStack(spacing: DS.Space.s2) {
                        Text("LabSimulator")
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityIdentifier("workspace-toolbar-title")
                        Divider().frame(height: DS.Space.s3)
                        HStack(spacing: DS.Space.s1) {
                            ForEach([Destination.home, .experiments, .data], id: \.self) { item in
                                toolbarDestination(item)
                            }
                        }
                    }
                    .fixedSize()
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarSpacer(.flexible, placement: .primaryAction)

                if currentLocalProject != nil {
                    ToolbarItem(placement: .primaryAction) {
                        HStack(spacing: DS.Space.s2) {
                            if local.unsaved {
                                Text("저장 안 됨")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(DS.Palette.accent700)
                                    .accessibilityLabel("저장 안 됨")
                                    .accessibilityIdentifier("project-file-unsaved")
                            }
                            Button { saveLocalProject() } label: {
                                Image("download")
                                    .font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, DS.Space.s1)
                                    .padding(.vertical, DS.Space.s2)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSaveLocalProject)
                            .help("프로젝트 파일에 저장 (⌘S)")
                            .accessibilityLabel("저장")
                            .accessibilityIdentifier("project-file-save")
                        }
                        .fixedSize()
                    }
                    .sharedBackgroundVisibility(.hidden)
                }

                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: DS.Space.s2) {
                        workspaceTabs
                        Divider().frame(height: DS.Space.s3)
                        HStack(spacing: DS.Space.s1) {
                            ForEach([Destination.equipment, .reagents, .settings], id: \.self) { item in
                                toolbarDestination(item)
                            }
                        }
                    }
                    .fixedSize()
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }

    /// 지금 보이는 프로젝트 화면의 로컬(.labproj) 프로젝트. 기존 프로젝트·`catalog-N`·프로젝트 밖 화면이면 nil.
    private var currentLocalProject: ExperimentProject? {
        guard let id = LocalProjectNotice.projectID(of: activePath.wrappedValue.last),
              let project = projects.first(where: { $0.id == id }), case .local? = project.storage else { return nil }
        return project
    }

    private var canSaveLocalProject: Bool {
        guard let project = currentLocalProject else { return false }
        return local.notice(for: project.id)?.locked != true
    }

    private struct PendingOpen {
        var url: URL
        var documentID: String
        var title: String
        var existing: ExperimentProject?   // relink 대상(nil이면 add)
    }

    private var openPanel: Binding<Bool> {
        Binding(get: { showImporter && pendingOpen == nil }, set: { if $0 { pendingOpen = nil; showImporter = true } })
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { pendingOpen = nil; return }
        if let pending = pendingOpen {
            pendingOpen = nil
            attach(pending, folder: url)
        } else {
            openLabproj(url)
        }
    }

    private func openFailure(_ title: String, _ reason: String) {
        local.alert = .init(title: title, message: reason)
    }

    /// 파일 선택·Finder에서 받은 .labproj를 목록과 맞춰 연다.
    private func openLabproj(_ url: URL) {
        let info: (documentID: String, title: String)
        do { info = try LocalProjectAccess.withAccess(url) { try ProjectFileSync.inspect(url) } }
        catch {
            openFailure("프로젝트 파일을 열 수 없습니다", "\(error.localizedDescription)\n프로젝트 목록과 이 Mac의 작업 사본은 바뀌지 않았습니다.")
            return
        }
        let existing = projects.first { UUID(uuidString: $0.id) == UUID(uuidString: info.documentID) }
        let place = existing.map(LocalProjectAccess.location(of:))
        switch LocalProjectOpenRule.decide(existingPath: place?.path, existingExists: place?.exists ?? false,
                                           pickedPath: url.path) {
        case .openExisting:
            if let existing { showOpened(existing) }
        case .refuseOtherLocation:
            let where_ = (place?.path).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
                .map { "기존 위치: ‘\($0.deletingLastPathComponent().lastPathComponent)’ 폴더의 ‘\($0.lastPathComponent)’" }
                ?? "기존 프로젝트는 프로젝트 파일에 연결되어 있지 않습니다."
            openFailure("같은 프로젝트가 이미 다른 위치에 있습니다",
                        "\(where_)\n사본이 필요하면 원래 프로젝트에서 충돌 해결의 ‘사본으로 보존’을 쓰세요.")
        case .add, .relink:
            let pending = PendingOpen(url: url, documentID: info.documentID, title: info.title,
                                      existing: existing)
            // 샌드박스는 열기 패널이 준 패키지 하나만 허용하므로, 부모 폴더를 한 번 더 고르게 한다.
            pendingOpen = pending
            Task {
                try? await Task.sleep(for: .milliseconds(300))   // ponytail: 패널 닫힘 직후 같은 modifier를 다시 켜기 위한 대기
                showImporter = true
            }
        }
    }

    /// 고른 폴더가 파일의 실제 부모 폴더일 때만 북마크를 만들어 목록에 추가(add)하거나 연결을 바꾼다(relink).
    private func attach(_ pending: PendingOpen, folder: URL) {
        let fileName = pending.url.lastPathComponent
        guard LocalProjectOpenRule.normalized(folder.path) == LocalProjectOpenRule.normalized(pending.url.deletingLastPathComponent().path) else {
            openFailure("폴더가 맞지 않습니다", "‘\(fileName)’이 들어 있는 폴더를 선택해 주세요. 프로젝트 목록은 바뀌지 않았습니다.")
            return
        }
        do {
            let storage = try LocalProjectAccess.withAccess(folder) { try LocalProjectAccess.storage(folder: folder, fileName: fileName) }
            var project = pending.existing ?? ExperimentProject(id: pending.documentID, title: pending.title)
            project.storage = storage
            try saveLibrary { $0.save(project) }
            showOpened(project)
        } catch {
            openFailure("프로젝트 파일을 열 수 없습니다", "\(error.localizedDescription)\n프로젝트 목록은 바뀌지 않았습니다.")
        }
    }

    /// 어느 화면에 있든 실험 화면으로 가서 프로젝트를 연다. 진입 시 `openProject`가 파일과 맞춘다.
    private func showOpened(_ project: ExperimentProject) {
        openDocument(.experiments)
        showProjectLocation(project, in: $experimentPath)
    }

    private var localCatalog: ProjectFileSync.Catalog? {
        guard case let .success((experiments, reagents)) = catalogs else { return nil }
        return .init(experiments: experiments, reagents: reagents, templates: templates)
    }

    private func refreshLocalDirty() {
        guard let project = currentLocalProject else { return }
        local.refreshDirty(project, in: recordsContext(project))
    }

    private func saveLocalProject() {
        guard canSaveLocalProject, let project = currentLocalProject, let catalog = localCatalog else { return }
        if let saved = local.save(project, catalog: catalog, in: recordsContext(project)) { try? saveProject(saved) }
    }

    private func createLocalProject(_ project: ExperimentProject, folder: URL?) throws -> ExperimentProject {
        guard let folder, let catalog = localCatalog else { throw CocoaError(.fileNoSuchFile) }
        return try LocalProjectController.create(project, folder: folder, catalog: catalog, in: recordsContext(project))
    }

    /// folder == nil: 파일 내용 사용. 그 외: 내 수정안을 folder에 사본으로 보존한 뒤 파일 내용 적용.
    private func resolveConflict(_ project: ExperimentProject, folder: URL?) {
        guard let catalog = localCatalog else { return }
        let context = recordsContext(project)
        let results = if let folder { local.keepCopy(project, in: folder, catalog: catalog, in: context) }
                      else { local.useFile(project, catalog: catalog, in: context).map { [$0] } ?? [] }
        try? saveLibrary { library in results.forEach { library.save($0) } }
    }

    private var workspaceTabs: some View {
        let experimentActive = destination == .home || destination == .experiments
        return HStack(spacing: DS.Space.tagY) {
            workspaceButton(openProjectTitle ?? "실험 작업공간",
                            icon: "flask-conical", selected: experimentActive, id: "workspace-document-experiment") {
                openDocument(experimentDestination)
            }
            workspaceButton("데이터 · 분석 세션", icon: "chart-line",
                            selected: destination == .data, id: "workspace-document-data") {
                openDocument(.data)
            }
        }
        .padding(DS.Space.tagY)
        .background(DS.Palette.workspace, in: .rect(cornerRadius: DS.Radius.lg * 2))
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.lg * 2)
                .strokeBorder(DS.Palette.divider)
                .allowsHitTesting(false)
        }
    }

    private func toolbarDestination(_ item: Destination) -> some View {
        let selected = item == destination && (item != .home || openProjectTitle == nil)
        // 보관함과 설정은 아이콘만, 나머지는 아이콘과 이름을 함께 보여 줍니다. 이름은 도움말과 접근성 레이블로 남깁니다.
        let iconOnly = [Destination.equipment, .reagents, .settings].contains(item)
        return Button {
            selection.wrappedValue = item
        } label: {
            HStack(spacing: DS.Space.s1) {
                Image(item.icon)
                    .font(.system(size: iconOnly ? 15 : 13))
                    .accessibilityHidden(true)
                if !iconOnly { Text(item.title) }
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? DS.Palette.accent700 : DS.Palette.text)
            .padding(.horizontal, iconOnly ? DS.Space.s2 : DS.Space.s1)
            .padding(.vertical, DS.Space.s2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("workspace-nav-\(item.navID)")
    }

    private var activeDocument: Destination {
        switch destination {
        case .home, .experiments: .experiments
        default: destination
        }
    }

    private func workspaceButton(_ title: String, icon: String, selected: Bool, id: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DS.Space.s1) {
                Image(icon)
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
                Text(title)
                    .lineLimit(1)
                    .frame(maxWidth: 150)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .padding(.horizontal, DS.Space.s2)
            .padding(.vertical, DS.Space.s1)
            .foregroundStyle(selected ? DS.Palette.accent700 : DS.Palette.text)
            .background(selected ? DS.Palette.accentTint : .clear, in: .rect(cornerRadius: DS.Radius.lg))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
    #else
    private var mobileTabs: some View {
        let items = simulationAvailable
            ? Destination.allCases : [.home, .experiments, .data, .equipment, .settings]
        return TabView(selection: Binding(
            get: { !simulationAvailable && destination == .reagents ? .equipment : destination },
            set: { storedDestination = $0.rawValue }
        )) {
            ForEach(items, id: \.self) { item in
                let title = switch item {
                case .experiments: item.rawValue
                case .equipment where !simulationAvailable: "보관함"
                default: item.title
                }
                Tab(title, image: item.icon, value: item) {
                    navigationStack(for: item, path: mobilePath(for: item))
                }
            }
        }
        .tabViewStyle(.tabBarOnly)
    }
    private func mobilePath(for item: Destination) -> Binding<[Route]> {
        Binding(get: { mobilePaths[item, default: []] }, set: { mobilePaths[item] = $0 })
    }
    #endif


    private func navigationStack(for item: Destination, path: Binding<[Route]>) -> some View {
        NavigationStack(path: path) {
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                let now = experimentDate(timeline.date)
                switch catalogs {
                case let .success((experiments, reagents)):
                    let schedules = experiments.map { experiment in
                        let record = progress.first { $0.week == experiment.week }
                        return ExperimentSchedule(experiment, scheduledDate: record?.scheduledDate,
                                                  rehearsalCompletedAt: record?.rehearsalCompletedAt, now: now)
                    }
                    destinationView(item, schedules: schedules, reagents: reagents, now: now, path: path)
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .equipmentCabinet:
                                EquipmentCabinet()
                            case .reagentCabinet:
                                ReagentList(catalog: reagents)
                            case .equipment(let item):
                                EquipmentDetail(item: item)
                            case .folder(let id):
                                if let folder = folders.first(where: { $0.id == id }) {
                                    projectLibrary(folder: folder)
                                }
                            case .project(let id):
                                if let project = projects.first(where: { $0.id == id }) {
                                    projectDetail(project, schedules: schedules, reagents: reagents, now: now, path: path)
                                        .onAppear { openProject(project) }
                                }
                            case .analysis(let id):
                                if let project = projects.first(where: { $0.id == id }),
                                   let experiment = experiments.first(where: { $0.week == project.templateWeek }) {
                                    AnalysisSessions(project: project, experiment: experiment, templates: templates, reagents: reagents,
                                                     creating: $creatingAnalysisSession) { session in
                                        path.wrappedValue.append(.analysisSession(session.persistentModelID, id))
                                    }
                                    .environment(\.modelContext, recordsContext(project))
                                }
                            case .analysisSession(let sessionID, let id):
                                if let project = projects.first(where: { $0.id == id }),
                                   let session = analysisSession(sessionID, project: project),
                                   session.projectID == project.recordID, !session.isDeleted {
                                    AnalysisSessionEditor(session: session, templates: templates, reagents: reagents)
                                        .environment(\.modelContext, recordsContext(project))
                                } else {
                                    ContentUnavailableView("세션을 찾을 수 없습니다", image: "clipboard-list")
                                }
                            case .rehearsal(let id), .bench(let id):
                                if let project = projects.first(where: { $0.id == id }) {
                                    projectSimulation(project, mode: route == .bench(id) ? .record : .rehearsal, reagents: reagents)
                                        .id(id)
                                        .environment(\.activeExperimentProject, project)
                                        .environment(\.modelContext, recordsContext(project))
                                }
                            }
                        }
                case .failure:
                    ContentUnavailableView("실험 자료를 불러오지 못했습니다", image: "triangle-alert")
                }
            }
        }
    }

    private func experimentDate(_ date: Date) -> Date {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["LAB_UI_TEST_DATE"].flatMap(Double.init) {
            return Date(timeIntervalSince1970: value)
        }
        #endif
        return date
    }

    private func openAnalysis(_ id: String) {
        #if os(macOS)
        analysisPath = [.analysis(id)]
        openDocument(.data)
        #else
        mobilePaths[.data] = [.analysis(id)]
        storedDestination = Destination.data.rawValue
        #endif
    }

    private func updateProgress(_ week: Int, expectedRevision: (ExperimentProgress) -> Int64? = { _ in nil },
                                update: (ExperimentProgress) -> Void) throws {
        let existing = try modelContext.fetch(FetchDescriptor<ExperimentProgress>(predicate: #Predicate { $0.week == week })).first
        let record = existing ?? ExperimentProgress(week: week)
        if existing == nil { modelContext.insert(record) }
        let revision = expectedRevision(record)
        update(record)
        try RecordSyncStore.save(in: modelContext) {
            var change = try SyncRecord.progress(record)
            change.expectedRevision = revision
            return [change]
        }
    }

    @ViewBuilder
    private func destinationView(_ item: Destination, schedules: [ExperimentSchedule], reagents: ReagentCatalog,
                                 now: Date, path: Binding<[Route]>) -> some View {
        switch item {
        case .home, .experiments:
            #if os(macOS)
            projectStart(isHome: item == .home)
            #else
            if simulationAvailable {
                GeometryReader { geometry in
                    if geometry.size.width >= 680 && !typeSize.isAccessibilitySize {
                        projectStart(isHome: item == .home)
                    } else {
                        projectLibrary(isHome: item == .home)
                    }
                }
                .navigationTitle("LabSimulator")
                .navigationBarTitleDisplayMode(.inline)
            } else {
                if item == .home {
                    HomeView(schedules: schedules, now: now, editDate: { editDate($0, project: nil) },
                             open: { openCatalog($0, path: path, route: .project("catalog-\($0)")) },
                             rehearse: { openCatalog($0, path: path, route: .rehearsal("catalog-\($0)")) })
                } else {
                    projectLibrary()
                }
            }
            #endif
        case .data:
            let visibleTemplates = syncAccount.content.khp.map { content in
                templates.filter { $0.week != 4 } + [content.template]
            } ?? templates
            AnalysisProjectList(projects: projects.filter { $0.templateWeek != nil }, templates: visibleTemplates)
        case .equipment:
            if simulationAvailable {
                EquipmentCabinet()
            } else {
                List {
                    NavigationLink(value: Route.equipmentCabinet) {
                        Label(Destination.equipment.title, image: Destination.equipment.icon)
                    }
                    .accessibilityIdentifier("cabinet-equipment")
                    NavigationLink(value: Route.reagentCabinet) {
                        Label(Destination.reagents.title, image: Destination.reagents.icon)
                    }
                    .accessibilityIdentifier("cabinet-reagents")
                }
                .symbolRenderingMode(.hierarchical)
                .navigationTitle("보관함")
            }
        case .reagents:
            ReagentList(catalog: reagents)
        case .settings:
            if DS.Layout.isPhone { AppSettings(simulationAvailable: simulationAvailable) }
            else { AppSettingsView(simulationAvailable: simulationAvailable) }
        }
    }

    /// 기록 없는 주차는 catalog 프로젝트가 목록에 없으므로, 빈 화면 대신 그 주차 템플릿으로 새 프로젝트 시트를 엽니다.
    private func openCatalog(_ week: Int, path: Binding<[Route]>, route: Route) {
        if projects.contains(where: { $0.id == "catalog-\(week)" }) {
            path.wrappedValue.append(route)
        } else if let experiment = experiments.first(where: { $0.week == week }) {
            editProject(ExperimentProject(title: experiment.title, templateWeek: week))
        }
    }

    private var openFileAction: (() -> Void)? {
        #if os(macOS)
        { openPanel.wrappedValue = true }
        #else
        nil
        #endif
    }

    private func projectStart(isHome: Bool) -> some View {
        ProjectStartView(isHome: isHome, projects: projects, folders: folders,
                         experiments: experiments, lastOpened: library?.lastOpened ?? [:],
                         newProject: { experiment in
                             editProject(ExperimentProject(title: experiment?.title ?? "",
                                                           templateWeek: experiment?.week))
                         },
                         newFolder: { editFolder(ProjectFolder()) },
                         editProject: { editProject($0) },
                         openFile: openFileAction)
    }

    private func projectLibrary(folder: ProjectFolder? = nil, isHome: Bool = false) -> some View {
        ProjectLibraryView(projects: projects, folders: folders, folder: folder, isHome: isHome,
                           newProject: { editProject(ExperimentProject(folderID: $0)) },
                           editProject: { editProject($0) }, editFolder: editFolder)
    }

    private func analysisSession(_ id: PersistentIdentifier, project: ExperimentProject) -> MeasurementSession? {
        let descriptor = FetchDescriptor<MeasurementSession>(predicate: #Predicate { $0.persistentModelID == id })
        return (try? recordsContext(project).fetch(descriptor))?.first
    }

    private func recordsContext(_ project: ExperimentProject) -> ModelContext {
        project.recordID == nil ? modelContext : legacyContext ?? modelContext
    }

    private func editDate(_ schedule: ExperimentSchedule, project: ExperimentProject?) {
        dateProject = project
        editingDate = schedule
    }

    @ViewBuilder
    private func projectDetail(_ project: ExperimentProject, schedules: [ExperimentSchedule],
                               reagents: ReagentCatalog, now: Date, path: Binding<[Route]>) -> some View {
        if let original = schedules.first(where: { $0.id == project.templateWeek }) {
            let week = original.id
            let isCatalog = project.catalogWeek != nil
            let schedule = isCatalog ? original : ExperimentSchedule(original.experiment, scheduledDate: project.scheduledDate,
                                                                      useCatalogDate: false, now: now)
            ExperimentDetail(project: project, editProject: { editProject(project) }, schedule: schedule,
                             reagents: schedule.experiment.reagentIds.compactMap { id in reagents.reagents.first { $0.id == id } },
                             memo: isCatalog ? progress.first { $0.week == week }?.memo ?? "" : project.memo,
                             memoRevision: {
                                 guard isCatalog, let store = syncAccount.store else { return nil }
                                 let key = SyncKey(.progress, try SyncRecord.experimentID(week))
                                 return try store.state().revisions[key] ?? 0
                             },
                             saveMemo: { text, baseline, revision in
                                 if isCatalog {
                                     try updateProgress(week, expectedRevision: { $0.memo == baseline ? nil : revision }) { $0.memo = text }
                                 } else {
                                     var updated = project
                                     updated.memo = text
                                     try saveProject(updated)
                                 }
                             },
                             editDate: { editDate(schedule, project: project) },
                             rehearse: { openBench(.rehearsal(project.id), in: path) },
                             record: week == 4 ? { openBench(.bench(project.id), in: path) } : nil,
                             analysisAvailable: AnalysisSessions.availableTemplate(
                                 for: week, templates: templates, content: syncAccount.content.khp
                             ) != nil,
                             analysis: { openAnalysis(project.id) },
                             notice: openNotice(project).lines, locked: openNotice(project).locked)
                .environment(\.modelContext, recordsContext(project))
        } else {
            BlankExperimentProject(project: project, edit: { editProject(project) },
                                   openBench: { openBench(.rehearsal(project.id), in: path) }, saveMemo: { memo in
                var updated = project
                updated.memo = memo
                try saveProject(updated)
            }, notice: openNotice(project).lines, locked: openNotice(project).locked)
        }
    }

    private func openBench(_ route: Route, in path: Binding<[Route]>) {
        #if os(macOS)
        switch route {
        case .rehearsal(let id), .bench(let id):
            let mode: BenchMode = route == .bench(id) ? .record : .rehearsal
            if id == "catalog-4" { benchModel?.setMode(mode) }
            else if benchProjectID == id { projectBenchModel?.setMode(mode) }
            else {
                benchProjectID = id
                projectBenchModel = nil
            }
        default: break
        }
        #endif
        path.wrappedValue.append(route)
    }

    @ViewBuilder
    private func projectSimulation(_ project: ExperimentProject, mode: BenchMode, reagents: ReagentCatalog) -> some View {
        let week = project.templateWeek
        if week == 4 && (simulationAvailable || mode == .record) {
            #if os(macOS)
            KHPBenchScreen(mode: mode, retainedModel: project.recordID == nil ? $benchModel : $projectBenchModel)
            #else
            if simulationAvailable { KHPBenchScreen(mode: mode) }
            else { KHPFieldLogScreen() }
            #endif
        } else if simulationAvailable, let week, let definition = LabBenchDefinition.definition(week: week) {
            LabBenchScreen(definition: definition)
        } else if simulationAvailable, week == nil {
            LabBenchScreen(definition: .free)
        } else {
            ContentUnavailableView("iPad·Mac에서 이용", image: "flask-conical",
                                   description: Text("시뮬레이터는 iPad와 Mac에서 열 수 있습니다."))
                .accessibilityIdentifier("sim-device-notice")
        }
    }

    private var simulationAvailable: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        true
        #endif
    }


}

#if os(macOS)
extension FocusedValues {
    @Entry var labDestination: Binding<Destination?>?
}

struct LabNavigationCommands: Commands {
    @FocusedValue(\.labDestination) private var selection

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button("설정…") { selection?.wrappedValue = .settings }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(selection == nil)
        }
        CommandMenu("이동") {
            ForEach(Destination.allCases, id: \.self) { destination in
                Button(destination.title) { selection?.wrappedValue = destination }
                    .keyboardShortcut(destination.shortcut, modifiers: .command)
                    .disabled(selection == nil)
            }
        }
    }
}
#endif
