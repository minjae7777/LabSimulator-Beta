import Foundation
import Testing
@testable import ChemCore

@Suite("산-염기")
struct AcidBaseTests {
    let pKa = 4.76

    @Test func pureWaterAndStrong() throws {
        #expect(abs(try solvePH(totalWeakAcid: 0, pKa: pKa) - 7.0) < 1e-6)
        #expect(abs(try solvePH(totalWeakAcid: 0, pKa: pKa, netStrongCation: -0.01) - 2.0) < 1e-3)
        #expect(abs(try solvePH(totalWeakAcid: 0, pKa: pKa, netStrongCation: 0.1) - 13.0) < 1e-3)
    }

    @Test func weakAcid() throws {
        // h = (−Ka + √(Ka² + 4·Ka·C)) / 2 (Kw 무시)
        let ka = pow(10, -pKa), c = 0.1
        let expected = -log10((-ka + (ka * ka + 4 * ka * c).squareRoot()) / 2)
        #expect(abs(try solvePH(totalWeakAcid: c, pKa: pKa) - expected) < 1e-4)
    }

    @Test func halfEquivalenceAndEquivalence() throws {
        let half = try solvePH(totalWeakAcid: 0.1, pKa: pKa, netStrongCation: 0.05)
        #expect(abs(half - pKa) < 0.01)
        #expect(abs(half - (try hendersonHasselbalchPH(pKa: pKa, acid: 0.05, base: 0.05))) < 0.01)
        // 당량점: pH ≈ 14 + log10(√(Kb·C)), 총농도 0.05
        let kb = 1e-14 / pow(10, -pKa)
        let approx = 14 + log10((kb * 0.05).squareRoot())
        #expect(abs(try solvePH(totalWeakAcid: 0.05, pKa: pKa, netStrongCation: 0.05) - approx) < 0.005)
    }

    @Test func buffer() throws {
        let p = try solvePH(totalWeakAcid: 0.15, pKa: pKa, netStrongCation: 0.05)
        let hh = try hendersonHasselbalchPH(pKa: pKa, acid: 0.1, base: 0.05)
        #expect(abs(hh - 4.4590) < 1e-3)
        #expect(abs(p - hh) < 0.01)
    }

    @Test func monotonicInS() throws {
        // 지시서는 "S 증가 시 pH 감소"였으나 S>0은 염기 쪽이라 pH는 엄격 증가가 맞음 (보고 참고).
        var prev = try solvePH(totalWeakAcid: 0.1, pKa: pKa, netStrongCation: -0.05)
        for i in 1...30 {
            let s = -0.05 + Double(i) * 0.005
            let p = try solvePH(totalWeakAcid: 0.1, pKa: pKa, netStrongCation: s)
            #expect(p > prev)
            prev = p
        }
    }

    @Test func invalid() {
        #expect(throws: ChemCoreError.invalidInput("총농도")) { try solvePH(totalWeakAcid: .nan, pKa: pKa) }
        #expect(throws: ChemCoreError.self) { try solvePH(totalWeakAcid: -0.1, pKa: pKa) }
        #expect(throws: ChemCoreError.self) { try solvePH(totalWeakAcid: 0.1, pKa: .nan) }
        #expect(throws: ChemCoreError.self) { try solvePH(totalWeakAcid: 0.1, pKa: pKa, netStrongCation: .infinity) }
        #expect(throws: ChemCoreError.noSolution) { try solvePH(totalWeakAcid: 0, pKa: pKa, netStrongCation: -1000) }
        #expect(throws: ChemCoreError.noSolution) { try solvePH(totalWeakAcid: 0, pKa: pKa, netStrongCation: 1000) }
        #expect(throws: ChemCoreError.self) { try hendersonHasselbalchPH(pKa: pKa, acid: 0, base: 1) }
        #expect(throws: ChemCoreError.self) { try hendersonHasselbalchPH(pKa: pKa, acid: 1, base: -1) }
    }
}
