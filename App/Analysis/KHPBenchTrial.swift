import ChemCore
import Foundation

struct KHPBenchTrial: Codable, Equatable {
    enum Source: String, Codable {
        case measured, simulated

        var kind: MeasurementKind { self == .measured ? .measured : .simulated }
    }

    enum Field: String, Codable, CaseIterable {
        case mass, initial, intermediate, refill, final

        var decimalPlaces: Int { self == .mass ? 4 : 2 }
    }

    enum InputError: Error, Equatable {
        case invalidNumber(Field), precision(Field), outsideBurette(Field)
        case incompleteRefill, readingsOutOfOrder
    }

    struct Edit: Codable, Equatable {
        let field: Field
        let previous: String
        let current: String
        let time: Date
    }

    let number: Int
    let source: Source
    var excluded = false
    private(set) var readings: [Field: String] = [:]
    private(set) var originals: [Field: String] = [:]
    private(set) var edits: [Edit] = []

    init(number: Int, source: Source) {
        self.number = number
        self.source = source
    }

    var missing: [Field] {
        [.mass, .initial, .final].filter { readings[$0] == nil }
    }

    var massOutsidePlan: Bool {
        guard let mass = number(for: .mass) else { return false }
        return !(0.4...0.6).contains(mass)
    }

    var consumedML: Double? {
        guard let initial = number(for: .initial), let final = number(for: .final) else { return nil }
        if let intermediate = number(for: .intermediate), let refill = number(for: .refill) {
            return NSDecimalNumber(decimal: (intermediate - initial) + (final - refill)).doubleValue
        }
        return NSDecimalNumber(decimal: final - initial).doubleValue
    }

    var concentration: Double? {
        guard let mass = number(for: .mass), mass > 0, let consumedML else { return nil }
        return try? AnalysisFormula.monoproticConcentration.evaluate([
            NSDecimalNumber(decimal: mass).doubleValue, 204.22, consumedML
        ])
    }

    mutating func edit(_ changes: [Field: String], at time: Date = .now) throws {
        var updated = readings
        for field in Field.allCases {
            guard let raw = changes[field] else { continue }
            updated[field] = raw.isEmpty ? nil : raw
        }
        try Self.validate(updated)

        for field in Field.allCases {
            let previous = readings[field] ?? ""
            let current = updated[field] ?? ""
            guard previous != current else { continue }
            if !previous.isEmpty, originals[field] == nil {
                originals[field] = previous
            }
            edits.append(.init(field: field, previous: previous, current: current, time: time))
        }
        readings = updated
    }

    func validate() throws {
        try Self.validate(readings)
    }

    private func number(for field: Field) -> Decimal? {
        readings[field].flatMap(Self.number)
    }

    private static func number(_ raw: String) -> Decimal? {
        Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func validate(_ readings: [Field: String]) throws {
        var numbers: [Field: Decimal] = [:]
        for field in Field.allCases {
            guard let raw = readings[field] else { continue }
            guard raw.wholeMatch(of: /(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)/) != nil,
                  let value = number(raw), !value.isNaN else {
                throw InputError.invalidNumber(field)
            }
            if let point = raw.firstIndex(of: "."),
               raw.distance(from: raw.index(after: point), to: raw.endIndex) > field.decimalPlaces {
                throw InputError.precision(field)
            }
            if field != .mass, value > 50 {
                throw InputError.outsideBurette(field)
            }
            numbers[field] = value
        }
        let initial = numbers[.initial]
        let intermediate = numbers[.intermediate]
        let refill = numbers[.refill]
        guard (intermediate == nil) == (refill == nil) else { throw InputError.incompleteRefill }
        if let initial, let intermediate, intermediate <= initial {
            throw InputError.readingsOutOfOrder
        }
        if let start = refill ?? initial, let final = numbers[.final], final <= start {
            throw InputError.readingsOutOfOrder
        }
    }
}

struct KHPBenchStatistics {
    let reportTrials: [KHPBenchTrial]
    let mean: Double?
    let standardDeviation: Double?
    let rsd: Double?

    init(trials: [KHPBenchTrial]) {
        let included = trials.filter { $0.source == .measured && !$0.excluded && $0.concentration != nil }
        let concentrations = included.compactMap(\.concentration)
        reportTrials = included
        mean = try? arithmeticMean(concentrations)
        standardDeviation = try? sampleStandardDeviation(concentrations)
        rsd = try? relativeStandardDeviationPercent(concentrations)
    }

    static func concentrationText(_ value: Double?) -> String {
        value.flatMap { try? formatSignificant($0, digits: 4) } ?? "—"
    }

    static func deviationText(_ value: Double?) -> String {
        value.flatMap { try? formatSignificant($0, digits: 2) } ?? "—"
    }

    static func fixedText(_ value: Double?) -> String {
        value.flatMap { try? formatFixed($0, decimals: 2) } ?? "—"
    }
}
