import ChemCore
import Foundation

struct AnalysisTemplate: Codable, Identifiable {
    enum Status: String, Codable { case confirmed, draft }
    enum ValueType: String, Codable { case numeric, observation, choice, reference }

    struct Display: Codable {
        enum Mode: String, Codable { case dec, sig, scientific, criterion, options }
        let mode: Mode
        let digits: Int?
        let labels: [String]?

        func render(_ value: Double) -> String {
            switch mode {
            case .dec: return (try? formatFixed(value, decimals: digits ?? 2)) ?? "—"
            case .sig: return (try? formatSignificant(value, digits: digits ?? 3)) ?? "—"
            case .scientific: return (try? formatScientific(value, digits: digits ?? 4)) ?? "—"
            case .criterion: return value == 1 ? "이내" : "초과"
            case .options: return labels?.enumerated().first { Double($0.offset) == value }?.element ?? "—"
            }
        }
    }

    struct Group: Codable, Identifiable {
        let key: String
        let labelKo: String
        let trials: Int?
        var id: String { key }
    }

    struct Input: Codable, Identifiable {
        let key: String
        let labelKo: String
        let unit: String
        let valueType: ValueType
        let group: String
        let precision: Int?
        let choices: [String]?
        let isEstimate: Bool?
        var id: String { "\(group).\(key)" }
        var heading: String { unit.isEmpty ? labelKo : "\(labelKo) (\(unit))" }

        var tag: String {
            switch valueType {
            case .observation, .choice: "관찰"
            case .reference: "문헌값"
            case .numeric: isEstimate == true ? "추정치" : "실험 측정값"
            }
        }

        func accepts(_ raw: String) -> Bool {
            if raw.isEmpty { return true }
            switch valueType {
            case .numeric, .reference: return Self.number(raw) != nil
            case .choice: return choices?.contains(raw) == true
            case .observation: return true
            }
        }

        func matchesPrecision(_ raw: String) -> Bool {
            guard let precision, Self.number(raw) != nil else { return true }
            return (raw.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0) == precision
        }

        static func number(_ raw: String) -> Double? {
            let normalized = raw.replacingOccurrences(of: "−", with: "-")
            guard normalized.range(of: #"^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$"#,
                                   options: .regularExpression) != nil,
                  let value = Double(normalized), value.isFinite else { return nil }
            return value
        }
    }

    struct Reference: Codable {
        let key: String
        let reagentId: String
        let field: String

        func resolve(in catalog: ReagentCatalog) -> SourcedValue? {
            if let reagent = catalog.reagents.first(where: { $0.id == reagentId }) {
                switch field {
                case "molarMass": return reagent.molarMass
                case "purity": return reagent.purity
                case "pKa": return reagent.pKa
                default: return reagent.properties[field]
                }
            }
            return field == "molarMass" ? catalog.products.first { $0.id == reagentId }?.molarMass : nil
        }
    }

    struct Constant: Codable {
        let key: String
        let value: Double
        let unit: String
        let basis: String
    }

    struct Derived: Codable, Identifiable {
        let key: String
        let labelKo: String
        let unit: String
        let group: String
        let formula: AnalysisFormula
        let inputs: [String]
        let display: Display
        let summary: Bool?
        var id: String { "\(group).\(key)" }
        var heading: String { unit.isEmpty ? labelKo : "\(labelKo) (\(unit))" }
    }

    struct Statistic: Codable, Identifiable {
        enum Item: String, Codable, Hashable {
            case mean, sd, rsd
            var label: String {
                switch self {
                case .mean: "평균"
                case .sd: "표준편차"
                case .rsd: "RSD"
                }
            }
        }
        let of: String
        let group: String
        let items: [Item]
        let display: [String: Display]
        let excludeWhen: String?
        var id: String { "\(group).\(of)" }
    }

    struct TableSpec: Codable, Identifiable {
        enum Kind: String, Codable { case readings, statistics, discussion, regression }
        let key: String
        let title: String
        let kind: Kind
        let keys: [String]
        var id: String { key }
    }

    /// 회차 간 계산: 한 그룹의 계산값 두 개(x, y)를 회차별로 짝지어 선형 회귀합니다. activationEnergy이면 기울기에서 Ea를 구합니다(ln k – 1/T).
    struct Regression: Codable, Identifiable {
        let key: String
        let labelKo: String
        let group: String
        let x: String
        let y: String
        let activationEnergy: Bool?
        var id: String { "\(group).\(key)" }
    }

    struct ChartSpec: Codable, Identifiable {
        enum Kind: String, Codable { case distribution, comparison }
        let key: String
        let kind: Kind
        let title: String
        let of: [String]
        let baseline: String?
        var id: String { key }
    }

    let week: Int
    let version: Int
    let status: Status
    let basis: String
    let groups: [Group]
    let trials: Int
    let inputs: [Input]
    let references: [Reference]
    let constants: [Constant]
    let derived: [Derived]
    let statistics: [Statistic]
    let tables: [TableSpec]
    let charts: [ChartSpec]
    /// 선택 블록. 없는 템플릿(이전 사본 포함)은 회귀 없이 기존과 똑같이 동작합니다.
    var regressions: [Regression]? = nil
    var id: Int { week }

    func trialCount(in group: String) -> Int {
        groups.first { $0.key == group }?.trials ?? trials
    }

    var maxTrials: Int { groups.map { $0.trials ?? trials }.max() ?? trials }
}

struct AnalysisTemplateCatalog: Codable {
    let schemaVersion: Int
    let templates: [AnalysisTemplate]

    static func load(in bundle: Bundle = .main) throws -> Self {
        guard let url = bundle.url(forResource: "templates", withExtension: "json") else {
            throw CatalogLoader.LoadError.missingResource("templates")
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}
