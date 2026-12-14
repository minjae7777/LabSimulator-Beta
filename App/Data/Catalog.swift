// Catalog.swift
// Phase 2: 번들 JSON(reagents.json, experiments.json)의 Codable 모델과 로더. 규격은 Docs/phase2.md 3~5장.
// 순수 데이터 타입이라 기본 MainActor 격리를 풀기 위해 nonisolated로 선언합니다.

import Foundation

/// 값의 출처. 우선순위는 Docs/phase2.md 3장 표 참고(chemicals는 alternatives에만 쓰임).
nonisolated enum SourceKind: String, Codable, CaseIterable {
    case handout, lecture, classInstruction, reagentLabel, reportStated, literature, assumption, appDefault, chemicals
}

nonisolated struct Alternative: Codable, Hashable {
    var value: Double
    var source: SourceKind
}

nonisolated struct SourcedValue: Codable, Hashable {
    var value: Double?            // null은 needsConfirmation == true일 때만
    var upperValue: Double?       // 순도 범위 상한(KHP 100.2)
    var qualifier: String?        // "이상" / "범위"
    var unit: String
    var source: SourceKind
    var sourceDetail: String
    var needsConfirmation: Bool
    var alternatives: [Alternative]
}

nonisolated struct ColorStep: Codable, Hashable {
    var pH: String
    var color: String
}

nonisolated struct Indicator: Codable, Hashable {
    var rangeLow: Double?
    var rangeHigh: Double?
    var colorLow: String?
    var colorHigh: String?
    var colorTable: [ColorStep]?  // 범용지시약 전용
    var source: SourceKind        // 변색 범위 출처
    var colorSource: SourceKind   // 색 출처
    var colorSourceDetail: String?
    var needsConfirmation: Bool
}

nonisolated struct Usage: Codable, Hashable {
    var week: Int
    var description: String
}

nonisolated struct Reagent: Codable, Identifiable, Hashable {
    var id: String
    var nameKo: String
    var aliasesKo: [String]
    var formula: String?
    var cas: String?
    var molarMass: SourcedValue?
    var purity: SourcedValue?
    var pKa: SourcedValue?
    var indicator: Indicator?
    var properties: [String: SourcedValue]   // 항상 존재(빈 객체 가능)
    var usages: [Usage]
    var notes: String
}

nonisolated struct Product: Codable, Identifiable, Hashable {
    var id: String
    var nameKo: String
    var formula: String
    var cas: String?
    var molarMass: SourcedValue
}

nonisolated struct ReagentCatalog: Codable {
    let schemaVersion: Int
    let reagents: [Reagent]
    let products: [Product]
}

nonisolated enum ExperimentEngine: String, Codable, CaseIterable {
    case measurementStats, stoichiometry, acidBaseTitration, buffer, redoxTitration
    case equilibrium, kinetics, calorimetry, recrystallization, metalReactivity, gasLaws
}

nonisolated struct Experiment: Codable, Identifiable, Hashable {
    let week: Int
    let title: String
    let subtitle: String?
    let lectureTitle: String
    let date: String?             // "yyyy-MM-dd" 문자열 그대로. Date로 파싱하지 않습니다.
    let engine: ExperimentEngine
    let engineImplemented: Bool
    let reagentIds: [String]
    var id: Int { week }
}

nonisolated struct ExperimentCatalog: Codable {
    let schemaVersion: Int
    let experiments: [Experiment]
}

/// 테스트에서 `Bundle(for: CatalogBundleAnchor.self)`로 앱 번들을 찾기 위한 닻.
final class CatalogBundleAnchor {}

nonisolated enum CatalogLoader {
    enum LoadError: Error { case missingResource(String) }

    static func reagents(in bundle: Bundle = .main) throws -> ReagentCatalog {
        try load(ReagentCatalog.self, "reagents", in: bundle)
    }

    static func experiments(in bundle: Bundle = .main) throws -> ExperimentCatalog {
        try load(ExperimentCatalog.self, "experiments", in: bundle)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ name: String, in bundle: Bundle) throws -> T {
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            throw LoadError.missingResource(name)
        }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}
