import Foundation

private func requireFinite(_ values: [Double]) throws {
    guard !values.isEmpty else { throw ChemCoreError.invalidInput("빈 배열") }
    guard values.allSatisfy(\.isFinite) else { throw ChemCoreError.invalidInput("비유한 값") }
}

public func arithmeticMean(_ values: [Double]) throws -> Double {
    try requireFinite(values)
    return values.reduce(0, +) / Double(values.count)
}

/// 표본표준편차 (n − 1).
public func sampleStandardDeviation(_ values: [Double]) throws -> Double {
    try requireFinite(values)
    guard values.count >= 2 else { throw ChemCoreError.invalidInput("표본이 2개 미만") }
    let mean = try arithmeticMean(values)
    let sumSq = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
    return (sumSq / Double(values.count - 1)).squareRoot()
}

/// 100 · SD / mean.
public func relativeStandardDeviationPercent(_ values: [Double]) throws -> Double {
    let mean = try arithmeticMean(values)
    guard mean != 0 else { throw ChemCoreError.invalidInput("평균이 0") }
    return 100 * (try sampleStandardDeviation(values)) / mean
}
