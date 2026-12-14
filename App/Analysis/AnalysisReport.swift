import ChemCore

import Foundation

struct AnalysisReportTable {
    struct Row {
        let cells: [String]
        var section = false
    }

    let caption: String
    let headings: [String]
    let rows: [Row]
    let notes: [String]

    var plainText: String {
        let lines = [headings] + rows.map(\.cells)
        let tabular = lines.map { row in
            row.map { $0.replacingOccurrences(of: #"\s*([\r\n\t])\s*"#, with: " ", options: .regularExpression) }
                .joined(separator: "\t")
        }
        return ([caption] + tabular + notes).joined(separator: "\n")
    }

    var html: String {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "\n", with: "<br>")
        }
        let border = "border:0.5pt solid #000;padding:4pt;text-align:center"
        let head = headings.map { "<th style=\"\(border);font-weight:bold;background-color:#D9E2F3\">\(escape($0))</th>" }.joined()
        let body = rows.map { row in
            if row.section {
                return "<tr><td colspan=\"\(headings.count)\" style=\"\(border);font-weight:bold\">\(escape(row.cells[0]))</td></tr>"
            }
            return "<tr>" + row.cells.map { "<td style=\"\(border)\">\(escape($0))</td>" }.joined() + "</tr>"
        }.joined(separator: "\n")
        return """
        <!doctype html>
        <html lang="ko"><head><meta charset="utf-8"></head><body style="font-size:10pt">
        <p style="font-weight:bold">\(escape(caption))</p>
        <table style="border-collapse:collapse;width:100%;font-size:10pt"><thead><tr>\(head)</tr></thead>
        <tbody>\(body)</tbody></table>
        \(notes.map { "<p>\(escape($0))</p>" }.joined(separator: "\n"))
        </body></html>
        """
    }

    var rtf: Data {
        func encode(_ text: String) -> String {
            text.utf16.map { unit in
                switch unit {
                case 92, 123, 125: return "\\" + String(UnicodeScalar(unit)!)
                case 9: return #"\tab "#
                case 10: return #"\line "#
                case 13: return ""
                case 32...126: return String(UnicodeScalar(unit)!)
                default: return "\\u\(Int16(bitPattern: unit))?"
                }
            }.joined()
        }
        func row(_ cells: [String], header: Bool, section: Bool = false) -> String {
            let border = #"\clbrdrt\brdrs\brdrw10\clbrdrl\brdrs\brdrw10\clbrdrb\brdrs\brdrw10\clbrdrr\brdrs\brdrw10"#
            let width = 8800 / headings.count
            let ends = cells.indices.map { index in
                (header ? #"\clcbpat1"# : "") + border + "\\cellx\(section ? 8800 : width * (index + 1))"
            }.joined()
            let content = cells.map { cell in
                #"\pard\intbl\qc\fs20"# + (header || section ? #"\b "# : #"\b0 "#) + encode(cell) + #"\cell "#
            }.joined()
            return #"\trowd\trgaph70\trftsWidth2\trwWidth5000"# + ends + content + #"\row "#
        }
        let table = row(headings, header: true) + rows.map { row($0.cells, header: false, section: $0.section) }.joined()
        let footer = notes.map { #"\pard\b0 "# + encode($0) + #"\par "# }.joined()
        return Data((#"{\rtf1\ansi\uc1{\colortbl;\red217\green226\blue243;}\fs20\b "# +
                     encode(caption) + #"\par "# + table + footer + "}").utf8)
    }
}

extension AnalysisResult {
    func reportTable(_ spec: AnalysisTemplate.TableSpec, number: Int, combinedStats: Bool) -> AnalysisReportTable {
        let caption = "표 \(number). \(spec.title)"
        var notes: Set<AnalysisSource> = []
        if spec.kind == .regression {
            var rows: [AnalysisReportTable.Row] = []
            let shown = regressions.filter { spec.keys.isEmpty || spec.keys.contains($0.spec.key) }
            // 회차 표와 같은 "계산값" 구획 표기: 실측 입력으로 계산한 값임이 드러나게 합니다.
            if shown.contains(where: { $0.reason == nil }) { rows.append(.init(cells: ["계산값"], section: true)) }
            for output in shown {
                if shown.count > 1 { rows.append(.init(cells: [output.spec.labelKo], section: true)) }
                if let reason = output.reason {
                    rows.append(.init(cells: ["계산하지 않음", reason]))
                    continue
                }
                let items: [(String, Number?)] = [("기울기 (K)", output.slope), ("절편", output.intercept), ("R²", output.rSquared),
                                                  ("활성화에너지 Ea (kJ/mol)", output.activationEnergy)]
                rows.append(.init(cells: ["사용한 점 수", "\(output.count)"]))
                for (label, value) in items where value != nil {
                    rows.append(.init(cells: [label, value?.text ?? "—"]))
                    notes.formUnion(value?.sources ?? [])
                }
            }
            let footer = shown.contains { $0.spec.activationEnergy == true && $0.activationEnergy != nil }
                ? ["Ea = −기울기 × R, R = \(gasConstant) J/(mol·K)"] : []
            return .init(caption: caption, headings: ["항목", "값"], rows: rows, notes: footer + formattedNotes(notes))
        }
        if spec.kind == .statistics {
            let statistics = template.statistics.filter { spec.keys.isEmpty || spec.keys.contains($0.of) }
            let items: [AnalysisTemplate.Statistic.Item] = [.mean, .sd, .rsd].filter { item in
                statistics.contains { $0.items.contains(item) }
            }
            let showGroup = statistics.count > 1
            let single = statistics.first.flatMap { stat in template.derived.first { $0.id == stat.id } }
            let headings = (showGroup ? ["그룹", "항목"] : []) + (combinedStats ? ["평균 ± 편차", "RSD (%)"] :
                items.map { item in
                    let unit = item == .rsd ? "%" : single?.unit ?? ""
                    let name = item == .mean && single?.labelKo.contains("농도") == true ? "평균 농도" : item.label
                    return unit.isEmpty ? name : "\(name) (\(unit))"
                })
            let rows = statistics.map { stat -> AnalysisReportTable.Row in
                let definition = template.derived.first { $0.id == stat.id }
                let values = items.map { statistic($0, of: stat.of, group: stat.group) }
                notes.formUnion(values.compactMap { $0 }.flatMap(\.sources))
                var cells = showGroup ? [groupLabel(stat.group), definition?.heading ?? stat.of] : []
                if combinedStats {
                    let mean = statistic(.mean, of: stat.of, group: stat.group)
                    let deviation = statistic(.sd, of: stat.of, group: stat.group)
                    let unit = mean?.unit ?? ""
                    cells += ["\(mean?.text ?? "—") ± \(deviation?.text ?? "—")" + (unit.isEmpty ? "" : " \(unit)"),
                              statistic(.rsd, of: stat.of, group: stat.group)?.text ?? "—"]
                } else {
                    cells += values.map { $0?.text ?? "—" }
                }
                return .init(cells: cells)
            }
            var summary: [String] = []
            for rule in template.derived where rule.summary == true {
                if let value = operand(rule.key, group: rule.group, trial: 0) {
                    summary.append("\(groupLabel(rule.group)) · \(rule.labelKo) · \(value.quantity)")
                    notes.formUnion(value.sources)
                }
            }
            return .init(caption: caption, headings: headings, rows: rows, notes: summary + formattedNotes(notes))
        }

        let groups = template.groups.filter { group in
            template.inputs.contains { $0.group == group.key && (spec.keys.isEmpty || spec.keys.contains($0.key)) }
                || template.derived.contains { $0.group == group.key && (spec.keys.isEmpty || spec.keys.contains($0.key)) }
        }
        let grouped = groups.count > 1
        let count = groups.map { template.trialCount(in: $0.key) }.max() ?? 1
        let headings = (grouped ? ["그룹"] : []) + ["항목"] + (1...count).map { "\($0)회" }
        var rows: [AnalysisReportTable.Row] = []
        for group in groups {
            let fields = template.inputs.filter { $0.group == group.key && (spec.keys.isEmpty || spec.keys.contains($0.key)) }
            let tags = ["실험 측정값", "관찰", "추정치", "문헌값"]
            for tag in tags {
                let tagged = fields.filter { $0.tag == tag }
                guard !tagged.isEmpty else { continue }
                rows.append(.init(cells: [tag == "실험 측정값" ? "실험 측정값 (직접 기록)" : tag], section: true))
                for input in tagged {
                    let values = (1...count).map { readings[.init(group: group.key, key: input.key, trial: $0)] }
                    notes.formUnion(values.compactMap { $0 }.flatMap(\.sources))
                    rows.append(.init(cells: (grouped ? [group.labelKo] : []) + [input.heading] + values.map { $0?.raw ?? "—" }))
                }
            }
            let calculations = template.derived.filter {
                $0.group == group.key && $0.summary != true && (spec.keys.isEmpty || spec.keys.contains($0.key))
            }
            if !calculations.isEmpty { rows.append(.init(cells: ["계산값"], section: true)) }
            for definition in calculations {
                let values = (1...count).map { calculated[.init(group: group.key, key: definition.key, trial: $0)] }
                notes.formUnion(values.compactMap { $0 }.flatMap(\.sources))
                rows.append(.init(cells: (grouped ? [group.labelKo] : []) + [definition.heading] + values.map { $0?.text ?? "—" }))
            }
        }
        return .init(caption: caption, headings: headings, rows: rows, notes: formattedNotes(notes))
    }

    var calculationText: String {
        var lines: [String] = []
        var step = 0
        var massRules: Set<String> = []
        for rule in template.derived {
            let count = template.trialCount(in: rule.group)
            let trials = rule.summary == true ? [0] : Array(1...count)
            let values = trials.compactMap { trial -> (Int, Number, [Number])? in
                let key = AnalysisCell(group: rule.group, key: rule.key, trial: trial)
                guard let output = calculated[key] else { return nil }
                return (trial, output, rule.inputs.compactMap { operand($0, group: rule.group, trial: trial) })
            }
            guard !values.isEmpty else { continue }
            step += 1
            let title = rule.formula == .monoproticConcentration && massRules.contains(rule.group)
                ? "회차별 \(rule.labelKo)" : rule.labelKo
            lines.append("\(step)) \(title)")
            for (trial, output, operands) in values {
                if rule.formula == .massMoles {
                    let substance = rule.labelKo.replacingOccurrences(of: "의 몰수", with: "")
                    lines.append("n(\(substance)) = \(rule.formula.expression(operands.map(\.quantity))) = \(output.quantity)")
                    if values.allSatisfy({ $0.1.text == output.text }) { break }
                } else if rule.formula == .monoproticConcentration,
                          let massRule = template.derived.first(where: { $0.group == rule.group && $0.formula == .massMoles }),
                          let moles = calculated[.init(group: rule.group, key: massRule.key, trial: trial)] {
                    lines.append("\(trial)회: \(moles.quantity) ÷ (\(operands[2].quantity) × 10⁻³ L/mL) = \(output.quantity)")
                } else {
                    let prefix = count > 1 && trial > 0 ? "\(trial)회: " : ""
                    let quantity: String
                    if rule.formula == .percentDifference && output.value != 0 {
                        let magnitude = output.text.drop(while: { $0 == "−" })
                        quantity = "\(magnitude) % \(output.value < 0 ? "낮음" : "높음")"
                    } else {
                        quantity = output.quantity
                    }
                    lines.append(prefix + "\(rule.formula.expression(operands.map(\.quantity))) = \(quantity)")
                }
            }
            if rule.formula == .massMoles { massRules.insert(rule.group) }

            if let stat = template.statistics.first(where: { $0.id == rule.id }),
               let mean = statistic(.mean, of: stat.of, group: stat.group) {
                step += 1
                lines.append("\(step)) 평균·표준편차·RSD")
                let included = points(of: stat.of, group: stat.group).filter { !$0.excluded }
                let operands = included.map(\.number.text).joined(separator: " + ")
                lines.append("평균: x̄ = (\(operands)) ÷ \(included.count) = \(mean.quantity)")
                if let sd = statistic(.sd, of: stat.of, group: stat.group) {
                    lines.append("표준편차: s = \(sd.quantity)")
                    if let rsd = statistic(.rsd, of: stat.of, group: stat.group) {
                        lines.append("RSD = (\(sd.text) / \(mean.text)) × 100 = \(rsd.quantity)")
                    }
                }
            }
        }
        for output in regressions {
            guard let slope = output.slope, let intercept = output.intercept, let r2 = output.rSquared else { continue }
            step += 1
            lines.append("\(step)) \(output.spec.labelKo)")
            lines.append("기울기 = \(slope.quantity), 절편 = \(intercept.text), R² = \(r2.text) (\(output.count)점)")
            if let energy = output.activationEnergy {
                lines.append("Ea = −(\(slope.text) K) × \(gasConstant) J/(mol·K) ÷ (10³ J/kJ) = \(energy.quantity)")
            }
        }
        if !lines.isEmpty { lines.append("계산은 반올림하기 전의 값으로 수행하였다.") }
        return lines.joined(separator: "\n")
    }

    func groupLabel(_ key: String) -> String {
        template.groups.first { $0.key == key }?.labelKo ?? key
    }

    private func formattedNotes(_ notes: Set<AnalysisSource>) -> [String] {
        notes.sorted { $0.text < $1.text }.map { "* " + ($0.needsConfirmation ? "확인 필요 · " : "") + $0.text }
    }
}
