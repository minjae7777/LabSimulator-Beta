// KHPBenchAnalysisWindows.swift
// ⌥7 회차별 NaOH 농도, ⌥8 pH 적정 곡선. 모두 KHPBenchOutput의 실측 원본을 읽습니다.

import Charts
import ChemCore
import SwiftUI

// MARK: - ⌥7 회차별 NaOH 농도

/// 그림 1. 화면과 PNG 내보내기가 같은 뷰를 씁니다.
struct BenchTrendChart: View {
    let output: KHPBenchOutput
    var selected: Int?

    var body: some View {
        let points = output.points
        let values = points.map(\.value) + [KHPBenchOutput.nominalM]
        // 시안의 기본 범위를 쓰되, 벗어난 값이 있으면 넓혀 점이 잘리지 않게 합니다.
        let low = min(0.0995, values.min()! - 0.0003), high = max(0.1020, values.max()! + 0.0003)
        Chart {
            if let band = output.band {
                RectangleMark(yStart: .value("평균 − s", band.lowerBound), yEnd: .value("평균 + s", band.upperBound))
                    .foregroundStyle(BenchTone.accent.opacity(0.09))
            }
            RuleMark(y: .value("제조 농도", KHPBenchOutput.nominalM))
                .lineStyle(.init(lineWidth: 1, dash: [4, 3])).foregroundStyle(BenchTone.muted)
            if let mean = output.statistics.mean {
                RuleMark(y: .value("평균", mean)).lineStyle(.init(lineWidth: 1.5)).foregroundStyle(BenchTone.text)
            }
            ForEach(points) { point in
                PointMark(x: .value("회차", "\(point.trial)회"), y: .value("NaOH 농도", point.value))
                    .symbolSize(point.trial == selected ? 190 : 80)
                    .foregroundStyle(BenchTone.accent)
            }
        }
        .chartXScale(domain: ["1회", "2회", "3회"])
        .chartYScale(domain: low...high)
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(number.formatted(.number.precision(.fractionLength(4))))
                    }
                }
            }
        }
        .chartXAxisLabel("회차")
        .chartYAxisLabel("NaOH 농도 (M)")
        .accessibilityLabel("회차별 NaOH 농도 그래프. \(output.statisticsLine)")
    }
}

/// 회차를 고르는 버튼 줄. 그래프에서 점이 겹쳐도 회차를 정확히 고를 수 있습니다.
private struct BenchTrialPicker: View {
    let model: KHPBenchModel
    let name: String
    let label: (KHPBenchTrial) -> String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(model.output.trials, id: \.number) { trial in
                let on = model.cell?.trial == trial.number
                Button(label(trial)) { model.select(.init(trial: trial.number, row: .concentration)) }
                    .buttonStyle(.plain)
                    .benchFont(12, on ? .semibold : .regular)
                    .strikethrough(trial.excluded)
                    .foregroundStyle(on ? BenchTone.accent : BenchTone.text)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(on ? BenchTone.selected : BenchTone.app, in: .rect(cornerRadius: 4))
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("bench-\(name)-trial-\(trial.number)")
            }
            Spacer(minLength: 0)
        }
    }
}

struct BenchTrendWindow: View {
    let model: KHPBenchModel
    @State private var picked: String?

    var body: some View {
        let output = model.output
        VStack(alignment: .leading, spacing: 8) {
            #if os(macOS)
            trialControls(output)
            trendChart(output)
            #else
            trendChart(output)
            trialControls(output)
            #endif
        }
    }

    private func trendChart(_ output: KHPBenchOutput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BenchTrendChart(output: output, selected: model.cell?.trial)
                .chartXSelection(value: $picked)
                .frame(height: 210)
                .onChange(of: picked) {
                    guard let trial = picked?.first?.wholeNumberValue else { return }
                    model.select(.init(trial: trial, row: .concentration))
                }
            caption("● 실측 기반 계산값 · ─ 평균 · 띠 ±s · ┄ 제조 농도 0.1 M · 점을 눌러 원본 기록으로")
        }
    }

    private func trialControls(_ output: KHPBenchOutput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BenchTrialPicker(model: model, name: "trend") { trial in
                "\(trial.number)회 " + (trial.excluded ? "제외" : trial.concentration == nil ? "값 없음"
                                        : "\(KHPBenchStatistics.concentrationText(trial.concentration)) M")
            }
            if let cell = model.cell, let trial = output.trial(cell.trial) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(trial.number)회차").benchFont(12, .bold)
                    Text(summary(trial)).benchFont(12).lineLimit(3)
                        .accessibilityIdentifier("bench-trend-summary")
                    Spacer(minLength: 0)
                    Button("표에서 이 회차 열기 ›") {
                        model.reveal(.init(trial: trial.number,
                                           row: trial.missing.first.map { .init(rawValue: $0.rawValue)! } ?? .final))
                    }
                    .buttonStyle(.plain).benchFont(12, .semibold).foregroundStyle(BenchTone.accent)
                    .accessibilityIdentifier("bench-trend-open")
                }
            }
        }
    }

    private func summary(_ trial: KHPBenchTrial) -> String {
        guard trial.concentration != nil, let mass = trial.readings[.mass] else {
            let names = trial.missing.map { KHPBenchCell.Row(rawValue: $0.rawValue)!.title }.joined(separator: "·")
            return "값 없음 · \(names) 비어 있음"
        }
        let reading = trial.readings[.refill] == nil
            ? "\(trial.readings[.final] ?? "") − \(trial.readings[.initial] ?? "")"
            : "분할: \(trial.readings[.intermediate] ?? "") − \(trial.readings[.initial] ?? "") 와 \(trial.readings[.final] ?? "") − \(trial.readings[.refill] ?? "")"
        return "\(KHPBenchStatistics.concentrationText(trial.concentration)) M = KHP \(mass) g, 부피 \(KHPBenchStatistics.fixedText(trial.consumedML)) mL (\(reading))"
            + (trial.excluded ? " · 제외됨" : "")
    }
}

// MARK: - ⌥8 pH 적정 곡선

struct BenchPHWindow: View {
    let model: KHPBenchModel

    var body: some View {
        let output = model.output
        // 곡선의 시료 조건: 활성 회차의 실측 질량, 없으면 계획값 0.5 g(모의 입력).
        let measuredMass = model.measuredTrial.readings[.mass].flatMap(Double.init)
        let mass = measuredMass ?? 0.5
        let titrant = output.titrant
        let equivalence = try? khpEquivalenceML(massG: mass, titrantM: titrant.molarity)
        let current = model.addedCS.map { min(30, max(0, Double($0) / 100)) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                BenchOriginBadge(origin: .simulated)
                Text("\(model.trial)회차 조건 · KHP \(measuredMass == nil ? "0.5 g(계획값)" : "\(model.measuredTrial.readings[.mass] ?? "") g(실측)") · NaOH \(KHPBenchStatistics.concentrationText(titrant.molarity)) M(\(titrant.simulatedInput ? "모의 입력" : "실측 평균"))")
                    .benchFont(11).foregroundStyle(BenchTone.muted).lineLimit(2)
                    .accessibilityIdentifier("bench-ph-conditions")
            }
            Chart {
                RectangleMark(yStart: .value("변색 시작", 8.2), yEnd: .value("변색 끝", 10.0))
                    .foregroundStyle(Color.pink.opacity(0.10))
                ForEach(KHPBenchOutput.curve(massG: mass, titrantM: titrant.molarity)) { point in
                    LineMark(x: .value("가한 NaOH 부피", point.volume), y: .value("pH", point.pH))
                        .foregroundStyle(BenchTone.muted)
                }
                if let equivalence, KHPBenchOutput.curveRange.contains(equivalence) {
                    RuleMark(x: .value("이론 당량점", equivalence))
                        .lineStyle(.init(lineWidth: 1, dash: [4, 3])).foregroundStyle(BenchTone.text)
                }
                if let current {
                    RuleMark(x: .value("현재 위치", current)).lineStyle(.init(lineWidth: 1.5))
                        .foregroundStyle(BenchTone.accent)
                }
                ForEach(output.endpoints) { point in
                    PointMark(x: .value("실측 소비 부피", point.value), y: .value("표시 기준", KHPBenchOutput.markerPH))
                        .symbol(.diamond.strokeBorder(lineWidth: point.trial == model.cell?.trial ? 3 : 1.5))
                        .symbolSize(point.trial == model.cell?.trial ? 200 : 110)
                        .foregroundStyle(output.trial(point.trial)?.excluded == true ? BenchTone.disabled : BenchTone.text)
                }
            }
            .chartXScale(domain: KHPBenchOutput.curveRange)
            .chartYScale(domain: 0...14)
            .chartXAxis { AxisMarks(values: .stride(by: 5)) }
            .chartYAxis { AxisMarks(values: .stride(by: 2)) }
            .chartXAxisLabel("가한 NaOH 부피 (mL)")
            .chartYAxisLabel("pH (모의)")
            .frame(height: 170)
            .accessibilityLabel("모의 pH 적정 곡선. 이론 당량점 \(KHPBenchStatistics.fixedText(equivalence)) mL")
            Text("─ 모의 곡선 · ┄ 이론 당량점 \(KHPBenchStatistics.fixedText(equivalence)) mL · ◇ 실측 종말 위치 · 파란 선 현재 위치 · 분홍 띠 변색 범위 8.2–10. ◇는 가로 위치만 실측 소비 부피(분할은 누적)이고, 세로 위치는 표시용 기준이며 측정한 pH가 아닙니다.")
                .benchFont(11).foregroundStyle(BenchTone.muted)
            BenchTrialPicker(model: model, name: "ph") { trial in
                "◇ \(trial.number)회 " + (trial.consumedML.map { "\(KHPBenchStatistics.fixedText($0)) mL" } ?? "값 없음")
            }
        }
    }
}
