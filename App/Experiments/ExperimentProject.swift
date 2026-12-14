import SwiftUI

nonisolated enum ProjectStorage: Codable, Equatable, Sendable {
    case local(bookmark: Data, fileName: String)   // 북마크는 부모 폴더, fileName은 "<이름>.labproj"
    case cloud                                      // 5단계용. 지금은 만들지 않는다
}

nonisolated struct SyncBaseline: Codable, Equatable, Sendable {
    var token: String    // 마지막으로 맞춘 시점의 파일 token
    var digest: String   // 그 시점의 작업 사본 내용 digest
}

struct ExperimentProject: Codable, Identifiable {
    var id = UUID().uuidString
    var title = ""
    var templateWeek: Int?
    var folderID: UUID?
    var memo = ""
    var scheduledDate: Date?
    var storage: ProjectStorage? = nil
    var baseline: SyncBaseline? = nil

    var catalogWeek: Int? {
        guard id.hasPrefix("catalog-") else { return nil }
        return Int(id.dropFirst("catalog-".count))
    }

    var recordID: String? { catalogWeek == nil ? id : nil }

    static func catalog(_ experiment: Experiment) -> Self {
        Self(id: "catalog-\(experiment.week)", title: experiment.title, templateWeek: experiment.week)
    }
}

struct ProjectFolder: Codable, Identifiable {
    var id = UUID()
    var name = ""
}

struct ProjectLibrary: Codable {
    private var savedProjects: [ExperimentProject] = []
    private(set) var folders: [ProjectFolder] = []
    private(set) var lastOpened: [String: Date]?

    mutating func markOpened(_ project: ExperimentProject, at date: Date = .now) {
        var dates = lastOpened ?? [:]
        dates[project.id] = date
        lastOpened = dates
    }

    /// 기록이 있는 주차만 catalog 프로젝트(「이전 기록」)로 돌려주고, 사용자 프로젝트는 항상 뒤에 붙입니다.
    /// 기록 없는 주차의 저장된 덮어쓰기(제목·폴더)는 `savedProjects`에 남아 있다가 기록이 생기면 다시 나타납니다.
    func projects(for experiments: [Experiment], recordedWeeks: Set<Int>) -> [ExperimentProject] {
        experiments.filter { recordedWeeks.contains($0.week) }.map { experiment in
            let original = ExperimentProject.catalog(experiment)
            return savedProjects.first { $0.id == original.id } ?? original
        } + savedProjects.filter { $0.catalogWeek == nil }
    }

    /// 기본 주차(projectID nil)에 사용자 기록이 하나라도 있는 주차. 진행 정보 행, 측정값이 있는 세션, 시뮬레이션 실행.
    /// 실험대 상태 측정값도 기록으로 칩니다: 실험대를 열기만 하면 측정값 없는 세션만 생기고, 상태는 조작할 때 저장되므로
    /// 완료 전의 진행 중 실험대 작업에도 「이전 기록」으로 다시 들어갈 수 있어야 합니다.
    static func recordedWeeks(progress: [ExperimentProgress], sessions: [MeasurementSession],
                              runs: [SimulationRun]) -> Set<Int> {
        Set(progress.map(\.week))
            .union(sessions.filter { $0.projectID == nil && !($0.measurements ?? []).isEmpty }.map(\.week))
            .union(runs.filter { $0.projectID == nil }.map(\.week))
    }

    mutating func save(_ project: ExperimentProject) {
        if let index = savedProjects.firstIndex(where: { $0.id == project.id }) {
            savedProjects[index] = project
        } else {
            savedProjects.append(project)
        }
    }

    mutating func save(_ folder: ProjectFolder) {
        if let index = folders.firstIndex(where: { $0.id == folder.id }) {
            folders[index] = folder
        } else {
            folders.append(folder)
        }
    }
}

extension EnvironmentValues {
    @Entry var activeExperimentProject: ExperimentProject?
}
