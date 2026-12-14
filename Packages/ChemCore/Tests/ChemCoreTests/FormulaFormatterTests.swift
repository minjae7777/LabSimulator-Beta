import Testing
@testable import ChemCore

@Suite("화학식")
struct FormulaFormatterTests {
    @Test(arguments: [
        // 회귀: `^` 없는 "숫자+부호"는 아래첨자 + 1가 (MnO4-, NH4+, Fe3+ → Fe₃⁺). 2가 이상은 `^숫자부호`.
        ("CaCO3", "CaCO₃"), ("FeSCN^2+", "FeSCN²⁺"), ("CH3COO-", "CH₃COO⁻"),
        ("Fe^3+", "Fe³⁺"), ("Fe3", "Fe₃"), ("Fe3+", "Fe₃⁺"), ("KMnO4", "KMnO₄"), ("Na+", "Na⁺"),
        ("H+", "H⁺"), ("MnO4-", "MnO₄⁻"), ("NH4+", "NH₄⁺"), ("SO4^2-", "SO₄²⁻"),
        ("Cr2O7^2-", "Cr₂O₇²⁻"), ("PO4^3-", "PO₄³⁻"), ("Fe^1+", "Fe⁺"),
    ])
    func formats(input: String, expected: String) throws {
        #expect(try formatChemicalFormula(input) == expected)
    }

    @Test(arguments: ["", "ca", "CaCO3!", "2H2O", "+", "Ca(OH)2", "H 2O", "^2+", "Fe^", "Fe^2", "Fe^+", "Fe^0+", "Fe^03+", "Fe^2+x", "F^2e^2+", "Fe2^3+^"])
    func rejects(input: String) {
        #expect(throws: ChemCoreError.self) { try formatChemicalFormula(input) }
    }
}
