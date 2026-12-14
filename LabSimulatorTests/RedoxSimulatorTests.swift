import ChemCore
import Foundation
import Testing
@testable import LabSimulator

struct RedoxSimulatorTests {
    private func model(_ part: RedoxPart, _ conditions: RedoxConditions = .init()) -> RedoxModel {
        RedoxModel(part: part, conditions: conditions, ratio: 0.4, oxalateMolarMass: 134.00, peroxideMolarMass: 34.01)
    }

    /// 예시 절차 4.1 「0.166 g → 약 25 mL」, 4.4 「약 17~18 mL」.
    @Test func equivalenceMatchesHandoutEstimates() {
        let standardization = model(.standardization).equivalenceML
        #expect(abs(standardization - 0.166 / 134.00 * 0.4 / 0.020 * 1000) < 1e-9)
        #expect((24...25).contains(standardization))
        #expect((17...18).contains(model(.peroxide).equivalenceML))
    }

    /// 당량점 전에는 무색이고 탈색 시간이 있으며, 한 방울 과량부터 색과 지속성이 생긴다.
    @Test func colorAppearsOnlyAfterEquivalence() {
        let redox = model(.standardization)
        let equivalence = redox.equivalenceML
        #expect(redox.flaskColor(at: equivalence - 0.05).opacity == 0)
        #expect(redox.fadeSeconds(at: equivalence - 0.05) != nil)
        #expect(redox.flaskColor(at: equivalence + 0.05).opacity > 0.1)
        #expect(redox.fadeSeconds(at: equivalence + 0.05) == nil)
        // 자동촉매: 초기 탈색이 후반보다 느리고, 가열하지 않으면 더 느리다.
        #expect(redox.fadeSeconds(at: 0)! > redox.fadeSeconds(at: equivalence * 0.9)!)
        var cold = RedoxConditions()
        cold.heated = false
        #expect(model(.standardization, cold).fadeSeconds(at: 0)! > redox.fadeSeconds(at: 0)!)
    }

    /// 예시 기록값: 0.1660 g, 24.80 mL → 0.01998 M.
    @Test func standardizationFormulaReproducesHandoutExample() throws {
        let molarity = try AnalysisFormula.redoxStandardization.evaluate([0.1660, 134.00, 24.80, 0.4])
        #expect(abs(molarity - 0.01998) < 0.000005)
    }
}
