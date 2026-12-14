// LocalProjectController.swift
// 로컬 .labproj를 화면에 연결하는 상태와 동작(열기·저장·충돌 해결·dirty 추적). 목록 저장은 호출자(RootView)가 한다:
// 동작은 목록에 저장할 `ExperimentProject`를 돌려준다(새 baseline·갱신된 북마크 포함).
#if os(macOS)
import ChemCore
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 프로젝트 화면의 경고(누락·버전 차이)와 읽기 전용 여부를 만드는 순수 함수.
enum LocalProjectNotice {
    struct Notice: Equatable {
        var projectID: String
        var lines: [String]
        var locked: Bool
    }

    /// 현재 보이는 경로의 마지막 Route가 가리키는 프로젝트 id. 프로젝트와 무관한 화면이면 nil.
    static func projectID(of route: RootView.Route?) -> String? {
        switch route {
        case .project(let id), .rehearsal(let id), .bench(let id), .analysis(let id), .analysisSession(_, let id): id
        default: nil
        }
    }

    static func make(projectID: String, missing: ProjectContentResolver.Report, writerEngine: String,
                     currentEngine: String = ChemCore.engineVersion, changedResults: Int) -> Notice? {
        var lines: [String] = []
        if missing.missingTemplateWeek != nil { lines.append("이 앱에 없는 실험 유형을 참조합니다.") }
        if !missing.missingReagentIDs.isEmpty {
            lines.append("이 앱에 없는 시약을 참조합니다: \(missing.missingReagentIDs.joined(separator: ", "))")
        }
        if !missing.isComplete { lines.append("앱을 업데이트한 뒤 여세요. 그때까지 이 프로젝트는 읽기 전용입니다.") }
        if writerEngine != currentEngine {
            lines.append("이 파일은 다른 버전(엔진 \(writerEngine))에서 저장되어 계산 결과가 달라질 수 있습니다.")
        }
        if changedResults > 0 { lines.append("분석 세션 \(changedResults)개의 계산 결과가 저장 당시와 다릅니다.") }
        return lines.isEmpty ? nil : Notice(projectID: projectID, lines: lines, locked: !missing.isComplete)
    }
}

@MainActor @Observable final class LocalProjectController {
    struct Alert: Identifiable {
        let id = UUID()
        var title: String
        var message: String
    }

    private(set) var unsaved = false
    private(set) var notice: LocalProjectNotice.Notice?
    var alert: Alert?
    /// 충돌 시트에 보일 프로젝트(nil이면 시트 없음).
    var conflict: ExperimentProject?

    func notice(for id: String) -> LocalProjectNotice.Notice? { notice?.projectID == id ? notice : nil }

    // MARK: - 만들기

    static func create(_ project: ExperimentProject, folder: URL, catalog: ProjectFileSync.Catalog,
                       in context: ModelContext) throws -> ExperimentProject {
        let fileName = LocalProjectAccess.fileName(for: project.title)
        return try LocalProjectAccess.withAccess(folder) {
            let storage = try LocalProjectAccess.storage(folder: folder, fileName: fileName)
            var created = try ProjectFileSync.create(project, at: folder.appendingPathComponent(fileName),
                                                     catalog: catalog, in: context)
            created.storage = storage
            return created
        }
    }

    // MARK: - 열기

    func open(_ project: ExperimentProject, catalog: ProjectFileSync.Catalog, in context: ModelContext) -> ExperimentProject? {
        do {
            let updated = try adopt(project) { url in
                try ProjectFileSync.open(project, at: url, catalog: catalog, in: context)
            }
            if conflict == nil, updated.action == .conflict { conflict = updated.project }
            refreshDirty(updated.project, in: context)
            return updated.project
        } catch {
            notice = nil
            alert = Alert(title: "프로젝트 파일을 열 수 없습니다",
                          message: "\(error.localizedDescription)\n파일은 열리지 않았지만, 이 Mac의 작업 사본(마지막으로 저장한 상태와 다를 수 있음)은 그대로 사용할 수 있습니다.")
            refreshDirty(project, in: context)
            return nil
        }
    }

    /// `ProjectFileSync`의 Opened를 돌려주는 동작을 접근 범위 안에서 실행하고, 경고·북마크 갱신을 반영한다.
    private func adopt(_ project: ExperimentProject,
                       _ body: (URL) throws -> ProjectFileSync.Opened) throws -> (action: ProjectSyncAction, project: ExperimentProject) {
        let (opened, refreshed) = try LocalProjectAccess.withPackageURL(project, body)
        var updated = opened.project
        if let refreshed { updated.storage = refreshed }
        notice = LocalProjectNotice.make(projectID: updated.id, missing: opened.missing, writerEngine: opened.writer.engineVersion,
                                         changedResults: opened.changedResults.count)
        return (opened.action, updated)
    }

    // MARK: - 저장

    func save(_ project: ExperimentProject, catalog: ProjectFileSync.Catalog, in context: ModelContext) -> ExperimentProject? {
        if notice(for: project.id)?.locked == true { return nil }
        do {
            let (saved, refreshed) = try LocalProjectAccess.withPackageURL(project) { url in
                try ProjectFileSync.save(project, at: url, catalog: catalog, in: context)
            }
            var updated = saved
            if let refreshed { updated.storage = refreshed }
            refreshDirty(updated, in: context)
            return updated
        } catch let issue as PackageIssue where issue == .conflict {
            conflict = project
        } catch {
            alert = Alert(title: "프로젝트 파일에 저장하지 못했습니다",
                          message: "\(error.localizedDescription)\n이 Mac의 작업 사본은 그대로입니다.")
        }
        return nil
    }

    // MARK: - 충돌 해결

    func useFile(_ project: ExperimentProject, catalog: ProjectFileSync.Catalog, in context: ModelContext) -> ExperimentProject? {
        conflict = nil
        do {
            let updated = try adopt(project) { url in
                try ProjectFileSync.adoptFile(project, at: url, catalog: catalog, in: context)
            }.project
            refreshDirty(updated, in: context)
            return updated
        } catch {
            alert = Alert(title: "파일 내용을 사용하지 못했습니다", message: error.localizedDescription)
            return nil
        }
    }

    /// 사본 패키지를 만들고 원래 프로젝트에 파일 내용을 적용한다. 목록에 저장할 프로젝트들(사본 먼저)을 돌려준다.
    /// 사본 만들기가 실패하면 원래 프로젝트는 건드리지 않는다.
    func keepCopy(_ project: ExperimentProject, in folder: URL, catalog: ProjectFileSync.Catalog,
                  in context: ModelContext) -> [ExperimentProject] {
        conflict = nil
        let title = "\(project.title) 사본"
        let fileName = LocalProjectAccess.fileName(for: title)
        let copy: ExperimentProject
        do {
            copy = try LocalProjectAccess.withAccess(folder) {
                let storage = try LocalProjectAccess.storage(folder: folder, fileName: fileName)
                var made = try ProjectFileSync.saveCopy(of: project, title: title, at: folder.appendingPathComponent(fileName),
                                                        catalog: catalog, in: context)
                made.storage = storage
                return made
            }
        } catch {
            alert = Alert(title: "사본을 만들지 못했습니다",
                          message: "\(error.localizedDescription)\n원래 프로젝트는 바뀌지 않았습니다.")
            return []
        }
        if let updated = useFile(project, catalog: catalog, in: context) { return [copy, updated] }
        return [copy]
    }

    // MARK: - dirty

    /// 계산 실패는 dirty로 본다.
    func refreshDirty(_ project: ExperimentProject, in context: ModelContext) {
        unsaved = (try? ProjectFileSync.isDirty(project, in: context)) ?? true
    }

    /// 다른 컨텍스트의 `ModelContext.didSave`를 0.3초 디바운스로 받아 `refresh`를 부른다. 호출한 태스크가 취소되면 끝난다.
    func watch(refresh: @escaping @MainActor () -> Void) async {
        refresh()
        var pending: Task<Void, Never>?
        for await _ in NotificationCenter.default.notifications(named: ModelContext.didSave) {
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { refresh() }
            }
        }
        pending?.cancel()
    }
}

// MARK: - 충돌 시트

struct ProjectConflictSheet: View {
    let useFile: () -> Void
    let keepCopy: (URL) -> Void
    let cancel: () -> Void
    @State private var choosingFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
            Text("파일과 이 Mac의 내용이 서로 다릅니다").dsFont(DS.TypeScale.h4)
                .accessibilityAddTraits(.isHeader)
            Text("프로젝트 파일이 다른 곳에서 바뀌었고, 이 Mac의 작업 사본도 바뀌었습니다. 어느 쪽을 쓸지 선택해 주세요.")
            Text("파일 내용을 사용하면 이 Mac의 작업 사본에서 저장하지 않은 수정 내용은 사라집니다. 사본으로 보존하면 이 Mac의 작업 사본을 새 프로젝트 파일로 저장한 뒤, 원래 프로젝트에는 파일 내용을 적용합니다. 취소하면 아무것도 바꾸지 않습니다.")
                .dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
            HStack {
                Button("취소", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("project-conflict-cancel")
                Spacer()
                // 수정 내용을 버리는 선택이므로 기본 버튼으로 두지 않는다.
                Button("파일 내용 사용", role: .destructive, action: useFile)
                    .accessibilityIdentifier("project-conflict-use-file")
                Button("내 수정안을 사본으로 보존") { choosingFolder = true }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("project-conflict-keep-copy")
            }
        }
        .padding(DS.Space.s6)
        .frame(width: 520)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result { keepCopy(folder) }
        }
    }
}

// MARK: - ⌘S

/// 클로저는 비교할 수 없어 프로젝트 id로 동등성을 정한다.
struct LocalProjectSaveAction: Equatable {
    var projectID: String
    var run: () -> Void
    static func == (a: Self, b: Self) -> Bool { a.projectID == b.projectID }
}

extension FocusedValues {
    @Entry var saveLocalProject: LocalProjectSaveAction?
    @Entry var openLocalProject: Binding<Bool>?
}

struct LocalProjectCommands: Commands {
    @FocusedValue(\.saveLocalProject) private var save
    @FocusedValue(\.openLocalProject) private var openFile

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("열기…") { openFile?.wrappedValue = true }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(openFile == nil)
        }
        // ponytail: 지시는 replacing: .saveItem이지만 그 그룹에는 「닫기」(⌘W)도 있어 before로 둔다.
        CommandGroup(before: .saveItem) {
            Button("저장") { save?.run() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(save == nil)
        }
    }
}
#endif
