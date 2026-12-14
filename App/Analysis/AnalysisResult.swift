import ChemCore
import Foundation

struct AnalysisCell: Hashable {
    let group: String
    let key: String
    let trial: Int
}

struct AnalysisSource: Hashable {
    let text: String
    let needsConfirmation: Bool
}

struct AnalysisResult {
    struct Reading {
        let raw: String
        let number: Double?
        let sources: Set<AnalysisSource>
        let id: UUID
        let kind: ReportKind
    }

    struct Number {
        let value: Double
        let text: String
        let unit: String
        let sources: Set<AnalysisSource>
        let derivedFrom: Set<UUID>
        var quantity: String { unit.isEmpty ? text : "\(text) \(unit)" }
    }

    struct SeriesPoint: Identifiable {
        let trial: Int
        let number: Number
        let excluded: Bool
        var id: Int { trial }
    }

    struct Problem {
        let cell: AnalysisCell
        let label: String
        let inputs: [AnalysisCell]
    }

    /// 회차 간 선형 회귀(ln k – 1/T 등)의 결과. 계산하지 못했으면 reason에 이유가 있습니다.
    struct RegressionOutput: Identifiable {
        let spec: AnalysisTemplate.Regression
        let count: Int
        var slope: Number?
        var intercept: Number?
        var rSquared: Number?
        var activationEnergy: Number?
        var reason: String?
        var id: String { spec.id }
    }

    let template: AnalysisTemplate
    private(set) var regressions: [RegressionOutput] = []
    private(set) var readings: [AnalysisCell: Reading] = [:]
    private(set) var calculated: [AnalysisCell: Number] = [:]
    private(set) var problems: [Problem] = []
    private var references: [String: Number] = [:]

    init(template: AnalysisTemplate, records: [Measurement], catalog: ReagentCatalog) {
        self.template = template
        let measured = Set(ReportBuilder.values(from: records).filter { $0.kind == .measured }.map(\.id))
        for record in records.sorted(by: { $0.recordedAt < $1.recordedAt }) where measured.contains(record.id) {
            let matching = template.inputs.filter { $0.key == record.quantityKey }
            guard let input = matching.first(where: { $0.group == record.groupKey }) ??
                      (record.groupKey == nil && matching.count == 1 ? matching.first : nil),
                  (1...template.trialCount(in: input.group)).contains(record.trial) else { continue }
            let cell = AnalysisCell(group: input.group, key: input.key, trial: record.trial)
            let raw = record.rawText.isEmpty ? record.textValue ?? String(record.value) : record.rawText
            var number: Double? = nil
            var sources: Set<AnalysisSource> = []
            switch input.valueType {
            case .numeric:
                number = AnalysisTemplate.Input.number(raw)
            case .reference:
                if let source = record.referenceSource, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    number = AnalysisTemplate.Input.number(raw)
                    sources = [.init(text: "\(input.labelKo) \(raw) \(input.unit) · \(source)", needsConfirmation: false)]
                }
            case .observation, .choice: break
            }
            readings[cell] = .init(raw: raw, number: number, sources: sources, id: record.id, kind: .measured)
        }
        for reference in template.references {
            guard let sourced = reference.resolve(in: catalog), let value = sourced.value else { continue }
            let name = catalog.reagents.first { $0.id == reference.reagentId }?.nameKo
                ?? catalog.products.first { $0.id == reference.reagentId }?.nameKo ?? reference.reagentId
            let detail = "\(name) \(value) \(sourced.unit) · \(sourced.sourceDetail)"
            references[reference.key] = Number(value: value, text: String(value), unit: sourced.unit, sources: [
                .init(text: detail, needsConfirmation: sourced.needsConfirmation)
            ], derivedFrom: [])
        }
        for constant in template.constants {
            references[constant.key] = Number(value: constant.value, text: String(constant.value), unit: constant.unit, sources: [
                .init(text: constant.basis, needsConfirmation: false)
            ], derivedFrom: [])
        }
        for definition in template.derived {
            let trials = definition.summary == true ? [0] : Array(1...template.trialCount(in: definition.group))
            for trial in trials {
                let operands = definition.inputs.compactMap { operand($0, group: definition.group, trial: trial) }
                guard operands.count == definition.inputs.count else { continue }
                do {
                    let value = try definition.formula.evaluate(operands.map(\.value))
                    calculated[.init(group: definition.group, key: definition.key, trial: trial)] =
                        combine(value, text: definition.display.render(value), unit: definition.unit, from: operands)
                } catch {
                    let group = template.groups.first { $0.key == definition.group }?.labelKo ?? definition.group
                    let contributingIDs = Set(operands.flatMap(\.derivedFrom))
                    let inputs = template.inputs.flatMap { input in
                        (1...template.trialCount(in: input.group)).compactMap { index -> AnalysisCell? in
                            let cell = AnalysisCell(group: input.group, key: input.key, trial: index)
                            guard let reading = readings[cell], contributingIDs.contains(reading.id) else { return nil }
                            return cell
                        }
                    }
                    problems.append(.init(cell: .init(group: definition.group, key: definition.key, trial: trial),
                                          label: "\(group) · \(definition.labelKo)" + (trial == 0 ? "" : " · \(trial)회"),
                                          inputs: inputs))
                }
            }
        }
        regressions = (template.regressions ?? []).map { fit($0) }
    }

    /// 실측으로 계산된 두 값(x, y)이 모두 있는 회차만 짝지어 ChemCore linearFit으로 회귀합니다.
    private func fit(_ spec: AnalysisTemplate.Regression) -> RegressionOutput {
        let pairs = (1...template.trialCount(in: spec.group)).compactMap { trial -> (x: Number, y: Number)? in
            guard let x = calculated[.init(group: spec.group, key: spec.x, trial: trial)],
                  let y = calculated[.init(group: spec.group, key: spec.y, trial: trial)] else { return nil }
            return (x, y)
        }
        var output = RegressionOutput(spec: spec, count: pairs.count)
        guard pairs.count >= 2 else {
            output.reason = "2점 이상 필요 (현재 \(pairs.count)점)"
            return output
        }
        let numbers = pairs.flatMap { [$0.x, $0.y] }
        do {
            let line = try linearFit(x: pairs.map(\.x.value), y: pairs.map(\.y.value))
            func make(_ value: Double, _ text: String?, _ unit: String) -> Number {
                combine(value, text: text ?? "—", unit: unit, from: numbers)
            }
            output.slope = make(line.slope, try? formatSignificant(line.slope, digits: 4), "K")
            output.intercept = make(line.intercept, try? formatSignificant(line.intercept, digits: 4), "")
            output.rSquared = make(line.rSquared, try? formatFixed(line.rSquared, decimals: 4), "")
            if spec.activationEnergy == true {
                let kilojoules = try activationEnergy(slope: line.slope) / 1000
                output.activationEnergy = make(kilojoules, try? formatSignificant(kilojoules, digits: 3), "kJ/mol")
            }
        } catch {
            output.reason = "온도가 모두 같아 계산 불가"
        }
        return output
    }

    var confirmationNotes: [AnalysisSource] {
        Set(calculated.values.flatMap(\.sources)).filter(\.needsConfirmation).sorted { $0.text < $1.text }
    }

    func operand(_ expression: String, group: String, trial: Int) -> Number? {
        for option in expression.split(separator: "|").map(String.init) {
            if let reference = references[option] { return reference }
            let useMean = option.hasPrefix("mean:")
            let name = useMean ? String(option.dropFirst(5)) : option
            let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
            let groupKey = parts.count == 2 ? parts[0] : group
            let key = parts.last ?? name
            if useMean {
                if let value = statistic(.mean, of: key, group: groupKey) { return value }
                continue
            }
            let actualTrial = template.trialCount(in: groupKey) == 1 ? 1 : trial
            let cell = AnalysisCell(group: groupKey, key: key, trial: actualTrial)
            if let value = calculated[cell] ?? calculated[.init(group: groupKey, key: key, trial: 0)] { return value }
            if let reading = readings[cell], let value = reading.number,
               let input = template.inputs.first(where: { $0.group == groupKey && $0.key == key }) {
                return .init(value: value, text: reading.raw, unit: input.unit, sources: reading.sources, derivedFrom: [reading.id])
            }
        }
        return nil
    }

    func points(of key: String, group: String) -> [SeriesPoint] {
        let excludeKey = template.statistics.first { $0.group == group && $0.of == key }?.excludeWhen
        return (1...template.trialCount(in: group)).compactMap { trial in
            guard let number = calculated[.init(group: group, key: key, trial: trial)] else { return nil }
            let excluded = excludeKey.map { readings[.init(group: group, key: $0, trial: trial)]?.raw == "제외" } ?? false
            return .init(trial: trial, number: number, excluded: excluded)
        }
    }

    func statistic(_ item: AnalysisTemplate.Statistic.Item, of key: String, group: String) -> Number? {
        let numbers = points(of: key, group: group).filter { !$0.excluded }.map(\.number)
        let data = numbers.map(\.value)
        guard let first = numbers.first else { return nil }
        let value: Double?
        switch item {
        case .mean: value = try? arithmeticMean(data)
        case .sd: value = try? sampleStandardDeviation(data)
        case .rsd: value = try? relativeStandardDeviationPercent(data)
        }
        guard let value, value.isFinite else { return nil }
        let format = template.statistics.first { $0.of == key && $0.group == group }?.display[item.rawValue]
        let text = format?.render(value) ?? ((try? formatSignificant(value, digits: 3)) ?? "—")
        return combine(value, text: text, unit: item == .rsd ? "%" : first.unit, from: numbers)
    }

    private func combine(_ value: Double, text: String, unit: String, from numbers: [Number]) -> Number {
        .init(value: value, text: text, unit: unit,
              sources: Set(numbers.flatMap(\.sources)), derivedFrom: Set(numbers.flatMap(\.derivedFrom)))
    }
}
