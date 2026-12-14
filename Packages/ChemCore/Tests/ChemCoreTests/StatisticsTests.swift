import Testing
@testable import ChemCore

@Suite("통계")
struct StatisticsTests {
    let v = [2.0, 4.0, 4.0, 4.0, 5.0, 5.0, 7.0, 9.0]

    @Test func meanSDRSD() throws {
        #expect(try arithmeticMean(v) == 5.0)
        // 제곱편차합 32, n−1 = 7
        let sd = try sampleStandardDeviation(v)
        #expect(abs(sd - (32.0 / 7).squareRoot()) < 1e-12)
        #expect(abs(try relativeStandardDeviationPercent(v) - 100 * sd / 5) < 1e-12)
    }

    @Test func invalid() {
        #expect(throws: ChemCoreError.self) { try arithmeticMean([]) }
        #expect(throws: ChemCoreError.self) { try sampleStandardDeviation([1]) }
        #expect(throws: ChemCoreError.self) { try relativeStandardDeviationPercent([1, -1]) }
        #expect(throws: ChemCoreError.self) { try arithmeticMean([1, .nan]) }
        #expect(throws: ChemCoreError.self) { try sampleStandardDeviation([1, .infinity]) }
    }
}
