// ProjectContentResolver.swift
// 파일이 가리키는 템플릿 주차·시약이 현재 카탈로그에 있는지 확인한다. 카탈로그는 호출자가 넘긴다.

import Foundation

nonisolated enum ProjectContentResolver {
    struct Report: Equatable, Sendable {
        var missingTemplateWeek: Int?
        var missingReagentIDs: [String]
        var isComplete: Bool { missingTemplateWeek == nil && missingReagentIDs.isEmpty }
    }

    static func reagentIDs(templateWeek: Int?, experiments: [Experiment]) -> [String] {
        guard let templateWeek, let experiment = experiments.first(where: { $0.week == templateWeek }) else { return [] }
        return Array(Set(experiment.reagentIds)).sorted()
    }

    static func check(_ file: ProjectFile, experiments: [Experiment], reagents: [Reagent]) -> Report {
        let known = Set(reagents.map(\.id))
        return Report(
            missingTemplateWeek: file.templateWeek.flatMap { week in experiments.contains { $0.week == week } ? nil : week },
            missingReagentIDs: file.contentRefs.reagentIDs.filter { !known.contains($0) }.sorted())
    }
}
