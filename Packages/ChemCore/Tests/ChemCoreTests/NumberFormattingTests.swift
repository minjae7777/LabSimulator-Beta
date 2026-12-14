import Testing
@testable import ChemCore

@Suite("숫자 표기")
struct NumberFormattingTests {
    @Test func fixed() throws {
        #expect(try formatFixed(60.85, decimals: 1) == "60.9")
        #expect(try formatFixed(10.02585, decimals: 2) == "10.03")
        #expect(try formatFixed(0.0709, decimals: 2) == "0.07")
        #expect(try formatFixed(-2.5, decimals: 0) == "\u{2212}3")
        #expect(try formatFixed(2, decimals: 2) == "2.00")
    }

    @Test func significant() throws {
        #expect(try formatSignificant(0.099932, digits: 3) == "0.0999")
        #expect(try formatSignificant(0.111288, digits: 3) == "0.111")
        #expect(try formatSignificant(0.005699, digits: 2) == "0.0057")
        #expect(try formatSignificant(9.995, digits: 3) == "10.0")
        #expect(try formatSignificant(0, digits: 3) == "0.00")
        #expect(try formatSignificant(1234, digits: 2) == "1200")
    }

    @Test func exponentNotation() throws {
        #expect(try formatFixed(1e-5, decimals: 6) == "0.000010")
        #expect(try formatFixed(1e16, decimals: 0) == "10000000000000000")
        #expect(try formatSignificant(1e-5, digits: 2) == "0.000010")
    }

    @Test func invalid() {
        #expect(throws: ChemCoreError.self) { try formatSignificant(1, digits: 0) }
        #expect(throws: ChemCoreError.self) { try formatFixed(1, decimals: -1) }
        #expect(throws: ChemCoreError.self) { try formatFixed(.nan, decimals: 1) }
        #expect(throws: ChemCoreError.self) { try formatSignificant(.infinity, digits: 3) }
    }
}
