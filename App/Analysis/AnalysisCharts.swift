import Charts
import SwiftUI

struct AnalysisChart: Identifiable {
    struct Category: Identifiable {
        let label: String
        let mean: AnalysisResult.Number
        let sd: AnalysisResult.Number?
        var id: String { label }
    }

    let id: String
    let title: String
    let unit: String
    var points: [AnalysisResult.SeriesPoint] = []
    var categories: [Category] = []
    var mean: AnalysisResult.Number?
    var sd: AnalysisResult.Number?
    var baseline: AnalysisResult.Number?
}

extension AnalysisResult {
    var charts: [AnalysisChart] {
        let requested = Set(template.charts.filter { $0.kind == .distribution }.flatMap(\.of))
        var charts: [AnalysisChart] = []
        for spec in template.charts {
            if spec.kind == .comparison {
                let categories = spec.of.compactMap { id -> AnalysisChart.Category? in
                    guard let rule = template.derived.first(where: { $0.id == id }),
                          let mean = statistic(.mean, of: rule.key, group: rule.group) else { return nil }
                    return .init(label: groupLabel(rule.group), mean: mean, sd: statistic(.sd, of: rule.key, group: rule.group))
                }
                if let first = categories.first {
                    charts.append(.init(id: spec.key, title: spec.title, unit: first.mean.unit, categories: categories))
                }
                continue
            }
            for id in spec.of {
                guard let rule = template.derived.first(where: { $0.id == id }),
                      let chart = distribution(rule, title: spec.of.count == 1 ? spec.title : nil, baseline: spec.baseline) else { continue }
                charts.append(chart)
            }
        }
        for rule in template.derived where rule.summary != true && !requested.contains(rule.id)
            && rule.display.mode != .criterion && rule.display.mode != .options {
            if let chart = distribution(rule, title: nil, baseline: nil) { charts.append(chart) }
        }
        return charts
    }

    private func distribution(_ rule: AnalysisTemplate.Derived, title: String?, baseline: String?) -> AnalysisChart? {
        let data = points(of: rule.key, group: rule.group)
        guard template.trialCount(in: rule.group) > 1, !data.isEmpty else { return nil }
        return .init(id: rule.id, title: title ?? "\(groupLabel(rule.group)) · \(rule.labelKo)", unit: rule.unit,
                     points: data, mean: statistic(.mean, of: rule.key, group: rule.group),
                     sd: statistic(.sd, of: rule.key, group: rule.group),
                     baseline: baseline.flatMap { operand($0, group: rule.group, trial: 0) })
    }
}

struct AnalysisChartView: View {
    let model: AnalysisChart
    let caption: Int
    let showBaseline: Bool
    var simulation: Double? = nil
    var wrapLegend = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            if model.categories.isEmpty {
                distribution
                let legend = wrapLegend ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s1))
                    : AnyLayout(HStackLayout(spacing: DS.Space.s3))
                legend {
                    if model.mean != nil { Text("평균").foregroundStyle(DS.Palette.accent700) }
                    if model.sd != nil { Text("음영 · 평균 ± s") }
                    if showBaseline && model.baseline != nil { Text("점선 · 기준값") }
                    if simulation != nil { Text("긴 점선 · 시뮬레이션") }
                    if model.points.contains(where: \.excluded) { Text("회색 · 평균에서 제외") }
                }
                .font(.caption)
            } else {
                comparison
            }
            Text("그림 \(caption). \(model.title)").font(.caption)
        }
        .padding(DS.Space.s3)
    }

    private var axisY: String { model.unit.isEmpty ? "값" : "값 (\(model.unit))" }

    private var distribution: some View {
        Chart {
            if let mean = model.mean {
                if let sd = model.sd {
                    RectangleMark(yStart: .value("평균 − s", mean.value - sd.value),
                                  yEnd: .value("평균 + s", mean.value + sd.value))
                        .foregroundStyle(DS.Palette.accentFill)
                        .accessibilityHidden(true)
                }
                RuleMark(y: .value("평균", mean.value)).foregroundStyle(DS.Palette.accent700)
            }
            if showBaseline, let baseline = model.baseline {
                RuleMark(y: .value("기준값", baseline.value))
                    .foregroundStyle(DS.Palette.textLabel)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            if let simulation {
                RuleMark(y: .value("시뮬레이션", simulation))
                    .foregroundStyle(DS.Palette.text)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [8, 4]))
                    .accessibilityLabel("시뮬레이션 이론값")
            }
            ForEach(model.points) { point in
                PointMark(x: .value("회차", "\(point.trial)회"), y: .value(axisY, point.number.value))
                    .foregroundStyle(point.excluded ? DS.Palette.neutral600 : DS.Palette.accent700)
                    .accessibilityValue(point.number.quantity + (point.excluded ? " · 평균에서 제외" : ""))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxisLabel("회차")
        .chartYAxisLabel(axisY)
        .frame(height: DS.Layout.analysisChartHeight)
    }

    private var comparison: some View {
        Chart(model.categories) { group in
            BarMark(x: .value("기구", group.label), y: .value(axisY, group.mean.value))
                .foregroundStyle(DS.Palette.accent700)
            if let sd = group.sd {
                RuleMark(x: .value("기구", group.label),
                         yStart: .value("평균 − s", group.mean.value - sd.value),
                         yEnd: .value("평균 + s", group.mean.value + sd.value))
                    .foregroundStyle(DS.Palette.text)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .symbol(.square)
            }
        }
        .chartXAxisLabel("기구")
        .chartYAxisLabel(axisY)
        .frame(height: DS.Layout.analysisChartHeight)
    }
}
