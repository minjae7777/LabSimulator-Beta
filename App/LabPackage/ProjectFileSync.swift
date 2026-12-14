// ProjectFileSync.swift
// 파일(.labproj)과 작업 사본(SwiftData)을 맞추는 조립부. PackageStore는 여기서만 부른다.
// 패키지 URL을 직접 받는다(보안 범위 북마크는 호출자가 감싼다).
#if os(macOS)
import ChemCore
import Foundation
import SwiftData

@MainActor enum ProjectFileSync {
    struct Catalog {
        var experiments: [Experiment]
        var reagents: ReagentCatalog
        var templates: [AnalysisTemplate]
    }

    struct Opened {
        var action: ProjectSyncAction
        var project: ExperimentProject
        var missing: ProjectContentResolver.Report
        var writer: ProjectFile.Writer
        var changedResults: [UUID]
    }

    private struct Loaded {
        var token: String
        var meta: ProjectFile
        var records: RecordsFile
        var digest: String
    }

    // MARK: - 공개

    static func create(_ project: ExperimentProject, at url: URL, catalog: Catalog,
                       in context: ModelContext) throws -> ExperimentProject {
        try requireUUID(project)
        return try write(project, at: url, expected: nil, catalog: catalog, in: context)
    }

    static func open(_ project: ExperimentProject, at url: URL, catalog: Catalog,
                     in context: ModelContext) throws -> Opened {
        let file = try load(project, at: url)
        let hasLocal = try ProjectRecords.hasLocal(projectID: project.id, in: context)
        let local = hasLocal ? try localDigest(project, catalog: catalog, in: context) : ""
        let action = ProjectSyncState.decide(fileToken: file.token, fileDigest: file.digest, baseline: project.baseline,
                                             localDigest: local, hasLocal: hasLocal)
        switch action {
        case .adoptFile:
            return try adopt(project, file, catalog: catalog, in: context)
        case .clean:
            var updated = project
            if updated.baseline == nil { updated.baseline = SyncBaseline(token: file.token, digest: local) }
            return try opened(.clean, updated, file, catalog: catalog, in: context, checkResults: true)
        case .dirty, .conflict:
            return try opened(action, project, file, catalog: catalog, in: context, checkResults: false)
        }
    }

    /// 파일을 검증하고(manifest·해시·project/records 디코드) documentID와 제목만 읽는다. SwiftData는 건드리지 않는다.
    nonisolated static func inspect(_ url: URL) throws -> (documentID: String, title: String) {
        let contents = try PackageStore.read(url)
        guard UUID(uuidString: contents.documentID) != nil else { throw PackageIssue.invalidDocumentID }
        guard let projectData = contents.files[PackageFormat.projectName],
              let recordsData = contents.files[PackageFormat.recordsName] else { throw PackageIssue.invalidMemberSet }
        let meta = try ProjectFile.decode(projectData)
        _ = try RecordsFile.decode(recordsData)
        return (contents.documentID, meta.title)
    }

    /// 작업 사본을 파일에 쓴다(expected = baseline.token). baseline이 없거나 낡았으면 `PackageIssue.conflict`.
    static func save(_ project: ExperimentProject, at url: URL, catalog: Catalog,
                     in context: ModelContext) throws -> ExperimentProject {
        try requireUUID(project)
        guard let baseline = project.baseline else { throw PackageIssue.conflict }
        return try write(project, at: url, expected: baseline.token, catalog: catalog, in: context)
    }

    /// 충돌 해결 1: 파일 내용을 쓴다(작업 사본 교체).
    static func adoptFile(_ project: ExperimentProject, at url: URL, catalog: Catalog,
                          in context: ModelContext) throws -> Opened {
        try adopt(project, try load(project, at: url), catalog: catalog, in: context)
    }

    /// 충돌 해결 2: 내 수정안을 새 documentID의 사본 패키지로 보존한다. 원래 프로젝트의 작업 사본은 그대로 둔다.
    static func saveCopy(of project: ExperimentProject, title: String, at url: URL, catalog: Catalog,
                         in context: ModelContext) throws -> ExperimentProject {
        try requireUUID(project)
        let newID = UUID().uuidString
        var records = try ProjectRecords.export(projectID: project.id, in: context, freezing: (catalog.templates, catalog.reagents))
        let oldMarker = Data(UUID(uuidString: project.id)!.uuidString.utf8)
        for index in records.sessions.indices {
            var ids: [UUID: UUID] = [:]
            records.sessions[index].syncID = UUID()
            // KHP 실험대 세션은 templateData에 프로젝트 id를 담아 찾는다.
            if records.sessions[index].templateVersion == KHPBenchRecords.sessionVersion,
               records.sessions[index].templateData == oldMarker {
                records.sessions[index].templateData = Data(newID.utf8)
            }
            for m in records.sessions[index].measurements.indices {
                let fresh = UUID()
                ids[records.sessions[index].measurements[m].id] = fresh
                records.sessions[index].measurements[m].id = fresh
            }
            for m in records.sessions[index].measurements.indices {
                records.sessions[index].measurements[m].derivedFrom =
                    records.sessions[index].measurements[m].derivedFrom.map { ids[$0] ?? $0 }
            }
        }
        for index in records.runs.indices { records.runs[index].syncID = UUID() }

        var copy = project
        copy.id = newID
        copy.title = title
        copy.storage = nil
        copy.baseline = nil
        try ProjectRecords.replace(projectID: newID, with: records, in: context)
        do {
            return try create(copy, at: url, catalog: catalog, in: context)
        } catch {
            try? ProjectRecords.replace(projectID: newID, with: RecordsFile(sessions: [], runs: []), in: context)
            throw error
        }
    }

    /// 작업 사본 digest != baseline.digest. baseline이 없으면 true.
    static func isDirty(_ project: ExperimentProject, in context: ModelContext) throws -> Bool {
        guard let baseline = project.baseline else { return true }
        let records = try ProjectRecords.export(projectID: project.id, in: context)
        return try ProjectSyncState.digest(meta: meta(project), records: records) != baseline.digest
    }

    // MARK: - 내부

    private static func requireUUID(_ project: ExperimentProject) throws {
        guard UUID(uuidString: project.id) != nil else { throw PackageIssue.invalidDocumentID }
    }

    private static func writer() -> ProjectFile.Writer {
        let info = Bundle.main.infoDictionary
        return ProjectFile.Writer(
            formatVersion: PackageFormat.version,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "",
            appBuild: info?["CFBundleVersion"] as? String ?? "",
            engineVersion: ChemCore.engineVersion, contentReleaseID: nil, contentVersion: nil)
    }

    private static func meta(_ project: ExperimentProject, reagentIDs: [String] = []) -> ProjectFile {
        ProjectFile(title: project.title, templateWeek: project.templateWeek, memo: project.memo,
                    scheduledDate: project.scheduledDate?.timeIntervalSinceReferenceDate,
                    contentRefs: .init(reagentIDs: reagentIDs), writer: writer())
    }

    private static func localDigest(_ project: ExperimentProject, catalog: Catalog, in context: ModelContext) throws -> String {
        let records = try ProjectRecords.export(projectID: project.id, in: context, freezing: (catalog.templates, catalog.reagents))
        return try ProjectSyncState.digest(meta: meta(project), records: records)
    }

    private static func write(_ project: ExperimentProject, at url: URL, expected: String?, catalog: Catalog,
                              in context: ModelContext) throws -> ExperimentProject {
        var records = try ProjectRecords.export(projectID: project.id, in: context, freezing: (catalog.templates, catalog.reagents))
        let digest = try ProjectSyncState.digest(meta: meta(project), records: records)
        let sessions = try sessionsBySyncID(project.id, in: context)
        for index in records.sessions.indices {
            records.sessions[index].resultDigest = sessions[records.sessions[index].syncID].flatMap { resultDigest($0, catalog) }
        }
        let file = meta(project, reagentIDs: ProjectContentResolver.reagentIDs(templateWeek: project.templateWeek,
                                                                                experiments: catalog.experiments))
        let token = try PackageStore.write([PackageFormat.projectName: file.encoded(), PackageFormat.recordsName: records.encoded()],
                                           documentID: project.id, to: url, expected: expected)
        var updated = project
        updated.baseline = SyncBaseline(token: token, digest: digest)
        return updated
    }

    private static func load(_ project: ExperimentProject, at url: URL) throws -> Loaded {
        try requireUUID(project)
        let contents = try PackageStore.read(url)
        guard UUID(uuidString: contents.documentID) == UUID(uuidString: project.id) else { throw PackageIssue.invalidDocumentID }
        guard let projectData = contents.files[PackageFormat.projectName],
              let recordsData = contents.files[PackageFormat.recordsName] else { throw PackageIssue.invalidMemberSet }
        let meta = try ProjectFile.decode(projectData)
        let records = try RecordsFile.decode(recordsData)
        return Loaded(token: contents.token, meta: meta, records: records,
                      digest: try ProjectSyncState.digest(meta: meta, records: records))
    }

    private static func adopt(_ project: ExperimentProject, _ file: Loaded, catalog: Catalog,
                              in context: ModelContext) throws -> Opened {
        try ProjectRecords.replace(projectID: project.id, with: file.records, in: context)
        var updated = project
        updated.title = file.meta.title
        updated.templateWeek = file.meta.templateWeek
        updated.memo = file.meta.memo
        updated.scheduledDate = file.meta.scheduledDate.map(Date.init(timeIntervalSinceReferenceDate:))
        updated.baseline = SyncBaseline(token: file.token, digest: file.digest)
        return try opened(.adoptFile, updated, file, catalog: catalog, in: context, checkResults: true)
    }

    private static func opened(_ action: ProjectSyncAction, _ project: ExperimentProject, _ file: Loaded, catalog: Catalog,
                               in context: ModelContext, checkResults: Bool) throws -> Opened {
        var changed: [UUID] = []
        if checkResults {
            // 파일에 digest가 있는 세션만, 작업 사본(= 파일 내용)에서 다시 계산해 비교한다. dirty·conflict에서는 비교하지 않는다.
            let sessions = try sessionsBySyncID(project.id, in: context)
            changed = file.records.sessions.filter { record in
                record.resultDigest != nil && sessions[record.syncID].flatMap { resultDigest($0, catalog) } != record.resultDigest
            }.map(\.syncID)
        }
        return Opened(action: action, project: project,
                      missing: ProjectContentResolver.check(file.meta, experiments: catalog.experiments,
                                                            reagents: catalog.reagents.reagents),
                      writer: file.meta.writer, changedResults: changed)
    }

    private static func sessionsBySyncID(_ projectID: String, in context: ModelContext) throws -> [UUID: MeasurementSession] {
        let all = try context.fetch(FetchDescriptor<MeasurementSession>(predicate: #Predicate { $0.projectID == projectID }))
        return Dictionary(all.compactMap { session in session.syncID.map { ($0, session) } }, uniquingKeysWith: { first, _ in first })
    }

    /// 분석 세션의 계산 결과 텍스트(AnalysisResult.calculationText)의 SHA-256. 실험대 세션·스냅샷을 열 수 없는 세션은 nil.
    private static func resultDigest(_ session: MeasurementSession, _ catalog: Catalog) -> String? {
        guard session.templateVersion != KHPBenchRecords.sessionVersion,
              let (template, reagents) = session.analysisSnapshot(templates: catalog.templates, reagents: catalog.reagents)
        else { return nil }
        let records = (session.measurements ?? []).sorted { $0.id.uuidString < $1.id.uuidString }
        let text = AnalysisResult(template: template, records: records, catalog: reagents).calculationText
        return PackageCoding.digest(Data(text.utf8))
    }
}
#endif
