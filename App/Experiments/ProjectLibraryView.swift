import SwiftUI
import UniformTypeIdentifiers

struct ProjectLibraryView: View {
    let projects: [ExperimentProject]
    let folders: [ProjectFolder]
    var folder: ProjectFolder? = nil
    var isHome = false
    let newProject: (UUID?) -> Void
    let editProject: (ExperimentProject) -> Void
    let editFolder: (ProjectFolder) -> Void

    private func projectLink(_ project: ExperimentProject) -> some View {
        NavigationLink(value: RootView.Route.project(project.id)) {
            Label(project.title, image: "flask-conical")
        }
        .contextMenu {
            Button("이름 · 폴더 변경", image: .pencil) { editProject(project) }
        }
        .accessibilityIdentifier(project.catalogWeek.map { "experiment-week-\($0)" } ?? "project-\(project.id)")
    }

    var body: some View {
        List {
            if isHome {
                Text("실험 프로젝트").dsFont(DS.TypeScale.h1)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("destination-home")
            }
            Section {
                Button("새 프로젝트", image: .plus, action: { newProject(folder?.id) })
                    .accessibilityIdentifier("project-new")
                if folder == nil {
                    Button("새 폴더", image: .folderPlus, action: { editFolder(ProjectFolder()) })
                        .accessibilityIdentifier("project-new-folder")
                } else if let folder {
                    Button("폴더 이름 변경", image: .pencil, action: { editFolder(folder) })
                        .accessibilityIdentifier("project-rename-folder")
                }
            }
            if folder == nil {
                Text("프로젝트 구성과 새 프로젝트의 기록은 이 기기에 저장됩니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if folder == nil && !folders.isEmpty {
                Section("폴더") {
                    ForEach(folders) { folder in
                        NavigationLink(value: RootView.Route.folder(folder.id)) {
                            Label(folder.name, image: "folder")
                        }
                    }
                }
            }
            let here = projects.filter { $0.folderID == folder?.id }
            // 최상위(폴더 밖)에서만 catalog 프로젝트를 「이전 기록」으로 분리합니다. 폴더 안에서는 그대로 섞어 보입니다.
            let contents = folder == nil ? here.filter { $0.catalogWeek == nil } : here
            let previous = folder == nil ? here.filter { $0.catalogWeek != nil } : []
            Section(folder == nil ? "폴더에 속하지 않은 프로젝트" : "폴더의 프로젝트") {
                if contents.isEmpty && previous.isEmpty {
                    Text(folder == nil && folders.isEmpty ? "아직 프로젝트가 없습니다." : "이 위치에 프로젝트가 없습니다.")
                        .foregroundStyle(.secondary)
                }
                ForEach(contents, content: projectLink)
            }
            if !previous.isEmpty {
                Section("이전 기록") { ForEach(previous, content: projectLink) }
            }
        }
        .navigationTitle(folder?.name ?? (isHome ? "홈" : "실험 프로젝트"))
        .accessibilityIdentifier(isHome ? "project-home-list" : "destination-experiments")
    }
}

struct ExperimentProjectEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: ExperimentProject
    let isNew: Bool
    let experiments: [Experiment]
    let folders: [ProjectFolder]
    /// 두 번째 인자: 새 프로젝트를 저장할 폴더(macOS에서 새로 만들 때만 값이 있습니다).
    let save: (ExperimentProject, URL?) throws -> Void
    @State private var failed = false
    @State private var reason = ""
    @State private var folder: URL?
    @State private var choosingFolder = false

    private var needsFolder: Bool {
        #if os(macOS)
        isNew
        #else
        false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
            Text(isNew ? "새 실험 프로젝트" : "프로젝트 편집").dsFont(DS.TypeScale.h4)
                .accessibilityAddTraits(.isHeader)
            TextField("프로젝트 이름", text: $draft.title).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("project-name")
            if isNew || draft.templateWeek == nil {
                Picker("실험 유형", selection: $draft.templateWeek) {
                    Text("빈 프로젝트").tag(nil as Int?)
                    ForEach(experiments.filter(\.engineImplemented)) { experiment in
                        Text(experiment.title).tag(Optional(experiment.week))
                    }
                }
                Text(draft.templateWeek == nil
                     ? "실험 계획을 메모하고 나중에 실험 유형을 선택할 수 있습니다."
                     : "선택한 유형의 시뮬레이터를 사용합니다. 기록은 이 프로젝트에 따로 저장됩니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("폴더", selection: $draft.folderID) {
                Text("폴더 없음").tag(nil as UUID?)
                ForEach(folders) { folder in
                    Text(folder.name).tag(Optional(folder.id))
                }
            }
            .accessibilityIdentifier("project-folder-picker")
            #if os(macOS)
            if isNew { storageSection }
            #endif
            HStack {
                Spacer()
                Button("취소", role: .cancel) { dismiss() }
                Button(isNew ? "만들기" : "저장") {
                    draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    do { try save(draft, folder); dismiss() } catch { reason = error.localizedDescription; failed = true }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (needsFolder && folder == nil))
                .accessibilityIdentifier("project-save")
            }
        }
        .padding(DS.Space.s6)
        #if os(macOS)
        .frame(width: 480)
        #endif
        .alert("프로젝트를 저장하지 못했습니다", isPresented: $failed) { Button("확인", role: .cancel) {} } message: { Text(reason) }
    }

    #if os(macOS)
    private var storageSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text("저장 위치").dsFont(DS.TypeScale.cardTitle)
            HStack {
                Button("저장 폴더 선택…") { choosingFolder = true }
                    .accessibilityIdentifier("project-storage-choose")
                Group {
                    if let folder {
                        Text("\(folder.lastPathComponent) / \(LocalProjectAccess.fileName(for: draft.title.trimmingCharacters(in: .whitespacesAndNewlines)))")
                    } else {
                        Text("프로젝트 파일(.labproj)을 저장할 폴더를 선택해 주세요.")
                    }
                }
                .dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
                .lineLimit(1).truncationMode(.middle)
                .accessibilityIdentifier("project-storage-path")
            }
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { folder = url }
        }
        #if DEBUG
        .onAppear {
            // UI 테스트: 폴더 선택 패널을 조작할 수 없으므로 저장 위치를 미리 채웁니다.
            guard folder == nil, let id = ProcessInfo.processInfo.environment["LAB_UI_TEST_PROJECT_LIBRARY"] else { return }
            let url = URL.temporaryDirectory.appending(path: "LabSimulator-UI-\(id)", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            folder = url
        }
        #endif
    }
    #endif
}

struct ProjectMemo: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: String
    let save: (String) throws -> Void
    @State private var failed = false

    var body: some View {
        ExperimentEditSheet(title: "실험 메모", cancel: { dismiss() }, save: {
            do {
                try save(draft)
                dismiss()
            } catch {
                failed = true
            }
        }) {
            TextEditor(text: $draft)
                .accessibilityLabel("실험 메모")
                .accessibilityIdentifier("experiment-memo-field")
                .frame(minHeight: 120)
            if failed { Text("메모를 저장하지 못했습니다.").foregroundStyle(DS.Palette.accent700) }
        }
    }
}

struct BlankExperimentProject: View {
    let project: ExperimentProject
    let edit: () -> Void
    var openBench: () -> Void = {}
    let saveMemo: (String) throws -> Void
    var notice: [String] = []
    var locked = false
    @State private var editingMemo = false

    var body: some View {
        List {
            ProjectNoticeSection(lines: notice)
            Section {
                Text(project.title).dsFont(DS.TypeScale.h3)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("experiment-detail")
                Button("이름 · 폴더 · 유형 변경", image: .pencil, action: edit)
                    .disabled(locked)
                    .accessibilityIdentifier("project-edit")
                Label("「실험대 열기」는 기구만 놓아 보는 자유 실험대를 엽니다. 실험 유형을 선택하면 그 실험의 절차와 시약이 있는 실험대가 열립니다.",
                      image: "flask-conical")
                    .foregroundStyle(.secondary)
                Button("실험대 열기", image: .grid3X3, action: openBench)
                    .disabled(locked)
                    .accessibilityIdentifier("project-open-free-bench")
            }
            Section("실험 계획") {
                if !project.memo.isEmpty { Text(project.memo) }
                Button(project.memo.isEmpty ? "메모 쓰기" : "메모 편집", image: .squarePen) {
                    editingMemo = true
                }
                .disabled(locked)
            }
        }
        .navigationTitle(project.title)
        .sheet(isPresented: $editingMemo) { ProjectMemo(draft: project.memo, save: saveMemo) }
    }
}

struct ProjectFolderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: ProjectFolder
    let isNew: Bool
    let save: (ProjectFolder) throws -> Void
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
            Text(isNew ? "새 폴더" : "폴더 이름 변경").dsFont(DS.TypeScale.h4)
                .accessibilityAddTraits(.isHeader)
            TextField("폴더 이름", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("project-folder-name")
            HStack {
                Spacer()
                Button("취소", role: .cancel) { dismiss() }
                Button("저장") {
                    draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    do { try save(draft); dismiss() } catch { failed = true }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("project-folder-save")
            }
        }
        .padding(DS.Space.s6)
        #if os(macOS)
        .frame(width: 380)
        #endif
        .alert("폴더를 저장하지 못했습니다", isPresented: $failed) { Button("확인", role: .cancel) {} }
    }
}
