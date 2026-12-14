// AnalysisSimulatedImport.swift
// 실험대 모의 결과를 분석 세션으로 불러옵니다(F4-1). 모의값은 kind == .simulated 인 Measurement 로만 저장하며,
// 실측 입력칸·AnalysisResult·ReportBuilder 는 simulated 를 읽지 않으므로 계산·통계·보고서 표에 들어가지 않습니다.
// 같은 프로젝트(기본 제공 실험이면 projectID nil)·같은 주차의 가장 최근 완료 기록(SimulationRun)만 사용합니다.

import ChemCore
import SwiftData
import SwiftUI

enum SimulatedAnalysisImport {
    enum Failure: Error, Equatable {
        case unsupported, noRun, noMatchingValues

        var message: String {
            switch self {
            case .unsupported: "이 세션의 분석 템플릿에서는 실험대 모의 결과를 불러올 수 없습니다"
            case .noRun: "같은 프로젝트와 실험의 완료한 리허설 기록이 없습니다. 실험대에서 리허설 완료를 기록한 뒤 불러오세요"
            case .noMatchingValues: "완료 기록에서 옮길 값이 없습니다"
            }
        }
    }

    static let note = "실험대 모의 결과"

    /// 같은 주차·프로젝트·시나리오의 가장 최근 완료 기록의 실험대 상태.
    static func latestRun(definition: LabBenchDefinition, projectID: String?, in context: ModelContext) throws
        -> (state: LabBenchState, recordedAt: Date)? {
        let week = definition.week, scenario = definition.scenarioRaw
        var request = FetchDescriptor<SimulationRun>(
            predicate: #Predicate { $0.week == week && $0.scenarioRaw == scenario && $0.projectID == projectID },
            sortBy: [SortDescriptor(\.recordedAt, order: .reverse)])
        request.fetchLimit = 1
        guard let run = try context.fetch(request).first,
              let state = try? JSONDecoder().decode(LabBenchState.self, from: run.conditionsData),
              state.recorded else { return nil }
        return (state, run.recordedAt)
    }

    static func simulated(in session: MeasurementSession) -> [Measurement] {
        (session.measurements ?? []).filter { $0.kind == .simulated }
    }

    /// 이전에 불러온 모의값만 교체합니다. 실측 Measurement 는 건드리지 않습니다. 돌려주는 값은 새로 저장한 개수.
    @discardableResult
    static func load(into session: MeasurementSession, template: AnalysisTemplate, in context: ModelContext) throws -> Int {
        guard session.week == template.week, let definition = LabBenchDefinition.definition(week: template.week),
              definition.importsToAnalysis, template.version >= definition.analysisTemplateVersion else { throw Failure.unsupported }
        guard let source = try latestRun(definition: definition, projectID: session.projectID, in: context) else { throw Failure.noRun }
        let values = definition.analysisValues(source.state).filter { value in
            template.inputs.contains { $0.group == value.group && $0.key == value.key }
                && (1...template.trialCount(in: value.group)).contains(value.trial)
        }
        guard !values.isEmpty else { throw Failure.noMatchingValues }
        let old = simulated(in: session)
        let removed = old.map { SyncRecord(key: SyncKey(.measurement, $0.id), body: nil) }
        var created: [Measurement] = []
        do {
            for record in old { context.delete(record) }
            for value in values {
                let input = template.inputs.first { $0.group == value.group && $0.key == value.key }
                let measurement = Measurement(quantityKey: value.key, trial: value.trial, value: value.number ?? 0,
                                              unit: value.unit.isEmpty ? "—" : value.unit, kind: .simulated)
                measurement.groupKey = value.group
                measurement.valueType = input?.valueType.rawValue ?? "observation"
                measurement.rawText = value.text ?? value.number.flatMap { try? formatSignificant($0, digits: 4) } ?? ""
                measurement.textValue = value.text
                measurement.isEstimate = value.estimated
                measurement.note = note
                measurement.recordedAt = source.recordedAt
                measurement.session = session
                context.insert(measurement)
                created.append(measurement)
            }
            try RecordSyncStore.save(in: context) { try removed + created.map { try SyncRecord.measurement($0) } }
        } catch {
            context.rollback()
            throw error
        }
        return created.count
    }

    static func clear(session: MeasurementSession, in context: ModelContext) throws {
        let old = simulated(in: session)
        let removed = old.map { SyncRecord(key: SyncKey(.measurement, $0.id), body: nil) }
        for record in old { context.delete(record) }
        try RecordSyncStore.save(in: context) { removed }
    }

    struct Row: Identifiable {
        let id: UUID
        let group: String
        let trial: Int
        let heading: String
        let text: String
        let estimated: Bool
        var order: [Int] = []
    }

    static func rows(in session: MeasurementSession, template: AnalysisTemplate) -> [Row] {
        simulated(in: session).compactMap { record -> Row? in
            guard let group = record.groupKey,
                  let input = template.inputs.first(where: { $0.group == group && $0.key == record.quantityKey }) else { return nil }
            let label = template.groups.first { $0.key == group }?.labelKo ?? group
            let value = record.rawText.isEmpty ? record.textValue ?? String(record.value) : record.rawText
            let order = [template.groups.firstIndex { $0.key == group } ?? 0, record.trial,
                         template.inputs.firstIndex { $0.group == group && $0.key == record.quantityKey } ?? 0]
            return Row(id: record.id, group: label, trial: record.trial, heading: input.heading,
                       text: input.unit.isEmpty || input.valueType != .numeric ? value : "\(value) \(input.unit)",
                       estimated: record.isEstimate, order: order)
        }.sorted { $0.order.lexicographicallyPrecedes($1.order) }
    }
}

/// 세션 화면의 "모의 결과 (실험대 리허설)" 내용. 실측 입력표와 분리하며 값마다 모의 표기를 붙입니다.
struct AnalysisSimulatedContent: View {
    let rows: [SimulatedAnalysisImport.Row]
    let loadedAt: Date?
    let estimatedNotice: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            HStack(spacing: DS.Space.s2) {
                Text("모의 결과 (실험대 리허설)").dsFont(DS.TypeScale.h4)
                BenchOriginBadge(origin: .simulated)
            }
            Text("실험대 리허설의 모의 값입니다. 실측 입력칸·계산 결과·통계·보고서 표에는 들어가지 않습니다.")
                .font(.caption).foregroundStyle(DS.Palette.textLabel)
            if estimatedNotice {
                Text("교육용 추정값 · 실제 실험 조건이나 측정값이 아닙니다")
                    .font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent700)
            }
            if let loadedAt {
                Text("불러온 완료 기록: \(loadedAt.formatted(.dateTime.year().month().day().hour().minute()))")
                    .font(.caption)
            }
            if rows.isEmpty {
                Text("불러온 모의 결과가 없습니다").foregroundStyle(DS.Palette.textLabel)
            }
            ForEach(rows.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, id: \.self) { group in
                Text(group).dsFont(DS.TypeScale.h5)
                ForEach(rows.filter { $0.group == group }) { row in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s2) {
                        Text("\(row.trial)회 · \(row.heading)").font(.caption).foregroundStyle(DS.Palette.textLabel)
                        Text(row.text)
                        BenchOriginBadge(origin: .simulated)
                        if row.estimated { SourceBadge(source: .appDefault, needsConfirmation: false) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("모의 값, \(row.trial)회 \(row.heading), \(row.text)" + (row.estimated ? ", 추정 색 모델" : ""))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AnalysisSimulatedSection: View {
    @Environment(\.modelContext) private var context
    let session: MeasurementSession
    let template: AnalysisTemplate
    @State private var message: String?

    var body: some View {
        let rows = SimulatedAnalysisImport.rows(in: session, template: template)
        let definition = LabBenchDefinition.definition(week: template.week)
        let loadedAt = SimulatedAnalysisImport.simulated(in: session).map(\.recordedAt).max()
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            AnalysisSimulatedContent(rows: rows, loadedAt: loadedAt, estimatedNotice: definition?.estimated == true)
            Button("실험대 모의 결과 불러오기", image: .download) {
                do { message = "모의 값 \(try SimulatedAnalysisImport.load(into: session, template: template, in: context))개를 불러왔습니다" }
                catch let failure as SimulatedAnalysisImport.Failure { message = failure.message }
                catch { message = "모의 결과를 불러오지 못했습니다. 아무것도 바뀌지 않았습니다" }
            }
            .frame(minHeight: DS.Layout.minimumTarget, alignment: .leading)
            .accessibilityIdentifier("analysis-load-simulated")
            if !rows.isEmpty {
                Button("모의 결과 지우기", image: .trash2, role: .destructive) {
                    do { try SimulatedAnalysisImport.clear(session: session, in: context); message = "모의 결과를 지웠습니다" }
                    catch { message = "모의 결과를 지우지 못했습니다" }
                }
                .frame(minHeight: DS.Layout.minimumTarget, alignment: .leading)
                .accessibilityIdentifier("analysis-clear-simulated")
            }
            if let message { Text(message).font(.caption).accessibilityIdentifier("analysis-simulated-message") }
        }
    }
}
