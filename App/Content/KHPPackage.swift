import ChemCore
import Foundation

struct KHPPackage: Codable {
    struct Condition: Codable {
        let value: Double
        let unit: String
        let source: SourceKind
        let sourceDetail: String

        var sourced: SourcedValue {
            SourcedValue(value: value, unit: unit, source: source, sourceDetail: sourceDetail,
                         needsConfirmation: false, alternatives: [])
        }
    }

    struct Conditions: Codable {
        let sampleVolume: Condition
        let khpMass: Condition
        let baseConcentration: Condition
        let buretteCapacity: Condition
    }

    struct Step: Codable {
        let kind: String
        let instruction: String
    }

    struct TemplateReference: Codable {
        let logicalId: String
        let version: Int
    }

    static let engineRequirements = ["acidBaseTitration": 1]
    static let stepKinds = ["prepare-base", "dissolve-khp", "add-indicator", "titrate"]
    static let baseRange = 0.060...0.300

    let schemaVersion: Int
    let experimentId: String
    let experimentVersion: Int
    let engineId: String
    let engineVersion: Int
    let conditions: Conditions
    let steps: [Step]
    let reagentIds: [String]
    let template: TemplateReference
    let modelIds: [String]
    let procedureSource: String

    func simulationConditions() throws -> SimulationConditions {
        let capacity = conditions.buretteCapacity.value
        guard capacity == 25 || capacity == 50, let burette = BuretteCapacity(rawValue: Int(capacity)) else {
            throw FlaskReleaseCache.ValidationError.invalidPackage
        }
        return SimulationConditions(sampleML: conditions.sampleVolume.value, acidMolarity: 0,
                                    baseMolarity: conditions.baseConcentration.value, buretteCapacity: burette,
                                    sampleMass: conditions.khpMass.value)
    }

    static func validate(_ packageData: Data, templateData: Data, releaseID: UUID, bundle: Bundle = .main) throws -> PublishedKHP {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let package = try decoder.decode(Self.self, from: packageData)
        let templates = try JSONDecoder().decode(AnalysisTemplateCatalog.self, from: templateData)
        let baseline = try AnalysisTemplateCatalog.load(in: bundle).templates.first { $0.week == 4 }
        let experiment = try CatalogLoader.experiments(in: bundle).experiments.first { $0.week == 4 }
        let reagents = try CatalogLoader.reagents(in: bundle)
        let modelIDs = Set(["Burette", "BuretteStand", FlaskReleaseCache.modelID])
        guard package.schemaVersion == 1, package.experimentId == "khp-naoh", package.experimentVersion > 0,
              engineRequirements[package.engineId] == package.engineVersion,
              package.steps.map(\.kind) == stepKinds,
              package.steps.allSatisfy({ validText($0.instruction) }), validText(package.procedureSource),
              let experiment, experiment.engine.rawValue == package.engineId,
              sameIDs(package.reagentIds, Set(experiment.reagentIds)),
              Set(package.reagentIds).isSubset(of: Set(reagents.reagents.map(\.id))),
              sameIDs(package.modelIds, modelIDs),
              ["Burette", "BuretteStand"].allSatisfy({ bundle.url(forResource: $0, withExtension: "usdz") != nil }),
              templates.schemaVersion == 1, templates.templates.count == 1,
              let template = templates.templates.first, let baseline,
              template.week == 4, template.version >= baseline.version,
              package.template.logicalId == "templates", package.template.version == template.version,
              try compatibleTemplate(template, baseline: baseline),
              template.references.allSatisfy({ $0.resolve(in: reagents)?.value?.isFinite == true }),
              validCondition(package.conditions.sampleVolume, unit: "mL", range: 1...250),
              validCondition(package.conditions.khpMass, unit: "g", range: 0.1...10),
              validCondition(package.conditions.baseConcentration, unit: "M", range: baseRange),
              validCondition(package.conditions.buretteCapacity, unit: "mL", range: 25...50),
              let khp = reagents.reagents.first(where: { $0.id == "khp" }),
              let indicator = SimulationIndicatorScale(reagents.reagents.first(where: { $0.id == "phenolphthalein" })?.indicator) else {
            throw FlaskReleaseCache.ValidationError.invalidPackage
        }
        let conditions = try package.simulationConditions()
        let maximum = 2 * conditions.buretteCapacity.milliliters
        guard conditions.sampleML + maximum <= 250 else { throw FlaskReleaseCache.ValidationError.invalidPackage }
        let curve = try SimulationScenario.standardization.curve(conditions, reagent: khp)
        guard curve.equivalenceML < maximum, let finalPH = curve.values.last, finalPH >= indicator.range.upperBound else {
            throw FlaskReleaseCache.ValidationError.invalidPackage
        }
        return PublishedKHP(releaseID: releaseID, package: package, template: template, reagents: reagents)
    }

    private static func validText(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= 1000
    }

    private static func sameIDs(_ values: [String], _ expected: Set<String>) -> Bool {
        values.count == expected.count && Set(values) == expected
    }

    private static func validCondition(_ condition: Condition, unit: String, range: ClosedRange<Double>) -> Bool {
        condition.unit == unit && range.contains(condition.value) && condition.source != .chemicals && validText(condition.sourceDetail)
    }

    // Version 1 can revise presentation while retaining the verified baseline calculation and reference graph.
    private static func compatibleTemplate(_ template: AnalysisTemplate, baseline: AnalysisTemplate) throws -> Bool {
        func structure(_ template: AnalysisTemplate) throws -> NSDictionary {
            let encoded = try JSONEncoder().encode(template)
            guard var value = try JSONSerialization.jsonObject(with: encoded) as? [String: Any],
                  validText(template.basis) else { throw FlaskReleaseCache.ValidationError.invalidPackage }
            value.removeValue(forKey: "version")
            value.removeValue(forKey: "basis")
            for (section, key) in [("groups", "labelKo"), ("inputs", "labelKo"), ("derived", "labelKo"),
                                   ("tables", "title"), ("charts", "title")] {
                guard var items = value[section] as? [[String: Any]] else { throw FlaskReleaseCache.ValidationError.invalidPackage }
                for index in items.indices {
                    guard let label = items[index].removeValue(forKey: key) as? String, validText(label) else {
                        throw FlaskReleaseCache.ValidationError.invalidPackage
                    }
                }
                value[section] = items
            }
            return NSDictionary(dictionary: value)
        }
        return try structure(template) == structure(baseline)
    }
}

struct PublishedKHP {
    let releaseID: UUID
    let package: KHPPackage
    let template: AnalysisTemplate
    let reagents: ReagentCatalog
}
