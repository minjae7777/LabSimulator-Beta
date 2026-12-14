import Testing
@testable import ChemCore

@Suite("르샤틀리에 정성 규칙")
struct LeChatelierTests {
    @Test func concentrationStresses() throws {
        #expect(try equilibriumShift(.addReactant) == .forward)
        #expect(try equilibriumShift(.removeProduct) == .forward)
        #expect(try equilibriumShift(.removeReactant) == .reverse)
        #expect(try equilibriumShift(.addProduct) == .reverse)
        // 흡열 여부를 줘도 농도 자극은 바뀌지 않습니다.
        #expect(try equilibriumShift(.addReactant, forwardIsEndothermic: false) == .forward)
        #expect(try equilibriumShift(.addProduct, forwardIsEndothermic: true) == .reverse)
    }

    @Test func temperatureStresses() throws {
        #expect(try equilibriumShift(.heat, forwardIsEndothermic: true) == .forward)
        #expect(try equilibriumShift(.cool, forwardIsEndothermic: true) == .reverse)
        #expect(try equilibriumShift(.heat, forwardIsEndothermic: false) == .reverse)
        #expect(try equilibriumShift(.cool, forwardIsEndothermic: false) == .forward)
    }

    @Test func temperatureNeedsEnthalpySign() {
        #expect(throws: ChemCoreError.self) { try equilibriumShift(.heat) }
        #expect(throws: ChemCoreError.self) { try equilibriumShift(.cool, forwardIsEndothermic: nil) }
    }
}
