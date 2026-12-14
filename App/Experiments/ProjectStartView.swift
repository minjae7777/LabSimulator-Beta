import SwiftUI

struct ProjectStartView: View {
    let isHome: Bool
    let projects: [ExperimentProject]
    let folders: [ProjectFolder]
    let experiments: [Experiment]
    let lastOpened: [String: Date]
    let newProject: (Experiment?) -> Void
    let newFolder: () -> Void
    let editProject: (ExperimentProject) -> Void
    var openFile: (() -> Void)? = nil

    private enum Scope: String, CaseIterable {
        case all = "모든 프로젝트"
        case recent = "최근에 열기"
        case folders = "폴더"
    }

    @AppStorage("workspace.showTemplates") private var showTemplates = true
    @State private var scope = Scope.all
    @State private var search = ""
    @FocusState private var searching: Bool

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var visibleProjects: [ExperimentProject] {
        guard scope != .folders else { return [] }
        let matches = projects.filter { project in
            (scope != .recent || lastOpened[project.id] != nil)
                && (query.isEmpty || [project.title, detail(for: project)].contains { $0.localizedStandardContains(query) })
        }
        if scope == .recent {
            return matches.sorted { lastOpened[$0.id, default: .distantPast] > lastOpened[$1.id, default: .distantPast] }
        }
        return matches.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var visibleFolders: [ProjectFolder] {
        guard scope != .recent else { return [] }
        return folders.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                pageHeader
                if showTemplates { templateGallery }
                library
            }
            .padding(.horizontal, 30)
            .padding(.top, 25)
            .padding(.bottom, 30)
            .frame(maxWidth: 1600)
            .frame(maxWidth: .infinity)
        }
        .background(DS.Palette.workspace)
        .navigationTitle("LabSimulator")
        .accessibilityIdentifier(isHome ? "project-home-list" : "destination-experiments")
    }

    private var pageHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                pageHeading.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                pageActions
            }
            VStack(alignment: .leading, spacing: 14) {
                pageHeading
                pageActions
            }
        }
    }

    private var pageHeading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("실험 프로젝트")
                .font(.system(size: 30, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(isHome ? "destination-home" : "project-library-heading")
            Text("템플릿으로 리허설을 준비하고, 프로젝트별로 기록을 관리하세요.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var pageActions: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image("search").accessibilityHidden(true).foregroundStyle(.secondary)
                TextField("프로젝트 및 폴더 검색", text: $search)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .accessibilityIdentifier("project-search")
                if !search.isEmpty {
                    Button("검색 지우기", image: .circleX) {
                        search = ""
                        searching = true
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 11)
            .frame(width: 240, height: 34)
            .background(DS.Palette.workspacePanel, in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(searching ? DS.Palette.accent : DS.Palette.divider)
                    .allowsHitTesting(false)
            }
            if !showTemplates {
                Button("새 프로젝트", image: .plus) { newProject(nil) }
                    .controlSize(.large)
                    .accessibilityIdentifier("project-new")
            }
            Button("새 폴더", image: .folderPlus, action: newFolder)
                .controlSize(.large)
                .accessibilityIdentifier("project-new-folder")
            if let openFile {
                Button("파일 열기…", image: .folderOpen, action: openFile)
                    .controlSize(.large)
                    .accessibilityIdentifier("project-open-file")
            }
        }
    }

    private var templateGallery: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("실험 템플릿").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            let templates = experiments.filter(\.engineImplemented)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 14)], spacing: 12) {
                templateCard(nil)
                ForEach(templates) { templateCard($0) }
            }
        }
    }

    private func templateCard(_ experiment: Experiment?) -> some View {
        let preview = experiment.flatMap { TemplatePreview(week: $0.week) }
        let title = preview?.title ?? experiment?.title ?? "새 프로젝트"
        return Button {
            newProject(experiment)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.aspectRatio(1.72, contentMode: .fit)
                    .overlay {
                        ZStack {
                            DS.Palette.workspaceHeader
                            Image(experiment == nil ? "plus" : "flask-conical")
                                .accessibilityHidden(true)
                                .font(.system(size: 23, weight: .medium))
                                .foregroundStyle(DS.Palette.accent700)
                                .frame(width: 44, height: 44)
                                .background(DS.Palette.workspacePanel, in: .circle)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(experiment == nil ? DS.Palette.accent : DS.Palette.divider,
                                          lineWidth: experiment == nil ? 1.5 : 1)
                    }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(preview?.detail ?? (experiment == nil ? "빈 프로젝트" : "시뮬레이터"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ProjectHoverStyle())
        .help(experiment?.title ?? "빈 프로젝트 만들기")
        .accessibilityIdentifier(experiment.map { "project-template-\($0.week)" } ?? "project-new")
    }

    private var library: some View {
        let displayedFolders = visibleFolders
        let displayedProjects = visibleProjects
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("프로젝트 보기", selection: $scope) {
                    ForEach(Scope.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("project-scope")

                Spacer()
                Text("\(displayedProjects.count)개 프로젝트 · \(displayedFolders.count)개 폴더")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                columns {
                    Text("이름").frame(maxWidth: .infinity, alignment: .leading)
                    Text("위치").frame(width: 150, alignment: .leading)
                    Text("마지막으로 연 시간").frame(width: 165, alignment: .leading)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.vertical, 9)
                .background(DS.Palette.workspaceHeader)

                if displayedFolders.isEmpty && displayedProjects.isEmpty {
                    if scope == .all && query.isEmpty && folders.isEmpty && projects.isEmpty {
                        ContentUnavailableView {
                            Label("아직 프로젝트가 없습니다", image: "folder")
                        } description: {
                            Text("템플릿으로 새 프로젝트를 만들거나 프로젝트 파일을 여세요.")
                        } actions: {
                            HStack(spacing: 12) {
                                Button("새 프로젝트", image: .plus) { newProject(nil) }
                                    .buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("project-new-empty")
                                if let openFile {
                                    Button("파일 열기…", image: .folderOpen, action: openFile)
                                        .accessibilityIdentifier("project-open-file-empty")
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 142)
                    } else {
                    ContentUnavailableView(
                        query.isEmpty ? (scope == .recent ? "최근에 연 프로젝트가 없습니다" : "폴더가 없습니다") : "검색 결과가 없습니다",
                        image: query.isEmpty ? (scope == .recent ? "clock" : "folder") : "search"
                    )
                    .frame(maxWidth: .infinity, minHeight: 142)
                    }
                }

                LazyVStack(spacing: 0) {
                    ForEach(Array(displayedFolders.enumerated()), id: \.element.id) { index, folder in
                        let count = projects.count { $0.folderID == folder.id }
                        NavigationLink(value: RootView.Route.folder(folder.id)) {
                            row(icon: "folder-open", title: folder.name, detail: "프로젝트 \(count)개",
                                location: "폴더", date: nil, striped: index.isMultiple(of: 2) == false)
                        }
                        .buttonStyle(ProjectHoverStyle())
                        .accessibilityIdentifier("project-folder-\(folder.id.uuidString)")
                    }
                    projectRows(displayedProjects.filter { $0.catalogWeek == nil }, offset: displayedFolders.count)
                    let previous = displayedProjects.filter { $0.catalogWeek != nil }
                    if !previous.isEmpty {
                        Text("이전 기록")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 9)
                            .background(DS.Palette.workspaceHeader)
                        projectRows(previous, offset: 0)
                    }
                }
            }
            .background(DS.Palette.workspacePanel)
            .clipShape(.rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(DS.Palette.divider)
                    .allowsHitTesting(false)
            }
        }
    }

    private func projectRows(_ rows: [ExperimentProject], offset: Int) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, project in
            NavigationLink(value: RootView.Route.project(project.id)) {
                row(icon: "flask-conical", title: project.title, detail: detail(for: project),
                    location: folderName(for: project) ?? (project.catalogWeek == nil ? "프로젝트 보관함" : "이전 기록"),
                    date: lastOpened[project.id],
                    striped: !(index + offset).isMultiple(of: 2))
            }
            .buttonStyle(ProjectHoverStyle())
            .contextMenu {
                Button("이름 · 폴더 변경", image: .pencil) { editProject(project) }
            }
            .accessibilityIdentifier(project.catalogWeek.map { "experiment-week-\($0)" } ?? "project-\(project.id)")
        }
    }

    private func columns(@ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 18, content: content).padding(.horizontal, 15)
    }

    private func row(icon: String, title: String, detail: String, location: String, date: Date?, striped: Bool) -> some View {
        columns {
            HStack(spacing: 10) {
                Image(icon).accessibilityHidden(true)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Palette.accent700)
                    .frame(width: 31, height: 31)
                    .background(DS.Palette.accentTint, in: .rect(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Text(location)
                .lineLimit(1)
                .frame(width: 150, alignment: .leading)
                .foregroundStyle(.secondary)
            Group {
                if let date { Text(date, format: .dateTime.month().day().hour().minute()) }
                else { Text("—").accessibilityLabel("열기 기록 없음") }
            }
            .frame(width: 165, alignment: .leading)
            .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.vertical, 8)
        .background(striped ? DS.Palette.workspaceStripe : DS.Palette.workspacePanel)
        .overlay(alignment: .bottom) { Rectangle().fill(DS.Palette.rowRule).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(date.map { "\(detail), \(location), \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "\(detail), \(location)")
    }

    private func folderName(for project: ExperimentProject) -> String? {
        folders.first { $0.id == project.folderID }?.name
    }

    private func detail(for project: ExperimentProject) -> String {
        guard let experiment = experiments.first(where: { $0.week == project.templateWeek }) else { return "빈 프로젝트" }
        return experiment.subtitle ?? experiment.title
    }
}

private struct ProjectHoverStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .overlay {
                if hovered || configuration.isPressed {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(configuration.isPressed ? DS.Palette.pressed : DS.Palette.hover)
                        .allowsHitTesting(false)
                }
            }
            .onHover { hovered = $0 }
    }
}

private struct TemplatePreview {
    let title: String
    let detail: String

    init?(week: Int) {
        switch week {
        case 2: (title, detail) = ("부피 기구 검정", "피펫·뷰렛")
        case 3: (title, detail) = ("화학양론", "한계반응물·수득률")
        case 4: (title, detail) = ("KHP–NaOH 표준화", "산·염기 적정")
        case 5: (title, detail) = ("지시약 비교 적정", "아세트산·NaOH")
        case 6: (title, detail) = ("완충용액", "제조·pH 확인")
        case 7: (title, detail) = ("산화·환원 적정", "과망간산칼륨법")
        default: return nil
        }
    }
}
