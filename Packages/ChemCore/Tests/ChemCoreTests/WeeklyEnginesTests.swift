import Foundation
import Testing
@testable import ChemCore

@Suite("9~13주차 엔진")
struct WeeklyEnginesTests {
    @Test func linearFitRecoversLine() throws {
        let fit = try linearFit(x: [0, 1, 2, 3], y: [1, 3, 5, 7])
        #expect(abs(fit.slope - 2) < 1e-12 && abs(fit.intercept - 1) < 1e-12 && abs(fit.rSquared - 1) < 1e-12)
        let noisy = try linearFit(x: [0, 1, 2], y: [0, 2, 1])
        #expect(noisy.rSquared > 0 && noisy.rSquared < 1)
        #expect(try linearFit(x: [0, 1], y: [5, 5]).rSquared == 1)
    }

    @Test func linearFitRejectsBadInput() {
        #expect(throws: ChemCoreError.self) { try linearFit(x: [1], y: [1]) }
        #expect(throws: ChemCoreError.self) { try linearFit(x: [], y: []) }
        #expect(throws: ChemCoreError.self) { try linearFit(x: [1, 2], y: [1]) }
        #expect(throws: ChemCoreError.self) { try linearFit(x: [2, 2, 2], y: [1, 2, 3]) }
        #expect(throws: ChemCoreError.self) { try linearFit(x: [1, .nan], y: [1, 2]) }
    }

    @Test func reactionOrders() throws {
        #expect(abs(try reactionOrder(concentration1: 0.1, time1: 40, concentration2: 0.2, time2: 20) - 1) < 1e-12)
        #expect(abs(try reactionOrder(concentration1: 0.1, time1: 40, concentration2: 0.2, time2: 10) - 2) < 1e-12)
        #expect(try reactionOrder(concentration1: 0.1, time1: 40, concentration2: 0.2, time2: 40) == 0)
        #expect(throws: ChemCoreError.self) { try reactionOrder(concentration1: 0.1, time1: 40, concentration2: 0.1, time2: 20) }
        #expect(throws: ChemCoreError.self) { try reactionOrder(concentration1: 0, time1: 40, concentration2: 0.2, time2: 20) }
        #expect(throws: ChemCoreError.self) { try reactionOrder(concentration1: 0.1, time1: -1, concentration2: 0.2, time2: 20) }
    }

    @Test func arrhenius() throws {
        #expect(gasConstant == 8.314462618)
        // ln k = −Ea/R · (1/T) + ln A 로 만든 합성 데이터에서 Ea 복원.
        let ea = 50_000.0
        let temps = [288.15, 298.15, 308.15, 318.15]
        let fit = try linearFit(x: temps.map { 1 / $0 }, y: temps.map { -ea / (gasConstant * $0) + 20 })
        #expect(abs(try activationEnergy(slope: fit.slope) - ea) < 1e-6)
        #expect(try activationEnergy(slope: 0) == 0)
        #expect(throws: ChemCoreError.self) { try activationEnergy(slope: .infinity) }
    }

    @Test func calorimeter() throws {
        #expect(abs(try heat(mass: 100, specificHeat: 4.18, deltaT: 5) - 2090) < 1e-9)
        #expect(try heat(mass: 100, specificHeat: 4.18, deltaT: 0) == 0)
        // 열 손실이 없으면 상수 0.
        #expect(abs(try calorimeterConstant(hotMass: 50, hotTemperature: 60, coldMass: 50, coldTemperature: 20,
                                            finalTemperature: 40, specificHeat: 4.18)) < 1e-9)
        // 합성: C = 20 이면 T_f = (m c T_h + (m c + C) T_c) / (2 m c + C).
        let mc = 50 * 4.18
        let finalT = (mc * 60 + (mc + 20) * 20) / (2 * mc + 20)
        #expect(abs(try calorimeterConstant(hotMass: 50, hotTemperature: 60, coldMass: 50, coldTemperature: 20,
                                            finalTemperature: finalT, specificHeat: 4.18) - 20) < 1e-9)
        #expect(throws: ChemCoreError.self) {
            try calorimeterConstant(hotMass: 50, hotTemperature: 60, coldMass: 50, coldTemperature: 20,
                                    finalTemperature: 20, specificHeat: 4.18)
        }
        #expect(throws: ChemCoreError.self) { try heat(mass: -1, specificHeat: 4.18, deltaT: 1) }
        #expect(throws: ChemCoreError.self) { try heat(mass: 1, specificHeat: 4.18, deltaT: .nan) }
    }

    @Test func neutralizationRoundTrip() throws {
        // 문헌값 −57.3 kJ/mol 로 합성한 ΔT 를 넣으면 −57.3 이 재현됩니다.
        let moles = 0.05, mass = 100.0, c = 4.18, cal = 20.0
        let deltaT = 57.3 * 1000 * moles / (mass * c + cal)
        let q = try reactionHeat(solutionMass: mass, specificHeat: c, calorimeterConstant: cal, deltaT: deltaT)
        #expect(abs(try molarEnthalpy(heatJoules: q, moles: moles) - (-57.3)) < 1e-9)
        #expect(try reactionHeat(solutionMass: mass, specificHeat: c, calorimeterConstant: 0, deltaT: 0) == 0 )
        #expect(abs(try reactionHeat(solutionMass: mass, specificHeat: c, calorimeterConstant: 0, deltaT: 1) + 418) < 1e-9)
        #expect(throws: ChemCoreError.self) { try molarEnthalpy(heatJoules: 1, moles: 0) }
        #expect(throws: ChemCoreError.self) { try reactionHeat(solutionMass: -1, specificHeat: c, calorimeterConstant: 0, deltaT: 1) }
    }

    @Test func metalDisplacement() throws {
        #expect(try displaces(metalPotential: -0.76, ionPotential: 0.34))
        #expect(try !displaces(metalPotential: 0.34, ionPotential: -0.76))
        #expect(try !displaces(metalPotential: 0.34, ionPotential: 0.34))
        #expect(throws: ChemCoreError.self) { try displaces(metalPotential: .nan, ionPotential: 0) }
    }

    @Test func idealGas() throws {
        #expect(abs(gasConstantLAtm - 0.082057366) < 1e-8)
        let volume = try idealGasVolumeL(pressureAtm: 1, moles: 1, kelvin: 273.15)
        #expect(abs(volume - 22.414) < 1e-3)
        #expect(abs(try idealGasMoles(pressureAtm: 1, volumeL: volume, kelvin: 273.15) - 1) < 1e-12)
        #expect(abs(try molarVolume(volumeL: volume, moles: 1) - volume) < 1e-12)
        #expect(try idealGasMoles(pressureAtm: 1, volumeL: 0, kelvin: 300) == 0)
        #expect(try dryGasPressure(total: 760, vapor: 19.8) == 740.2)
        #expect(try dryGasPressure(total: 20, vapor: 20) == 0)
        #expect(throws: ChemCoreError.self) { try dryGasPressure(total: 10, vapor: 20) }
        #expect(throws: ChemCoreError.self) { try idealGasMoles(pressureAtm: 1, volumeL: 1, kelvin: 0) }
        #expect(throws: ChemCoreError.self) { try idealGasMoles(pressureAtm: -1, volumeL: 1, kelvin: 300) }
        #expect(throws: ChemCoreError.self) { try idealGasVolumeL(pressureAtm: 0, moles: 1, kelvin: 300) }
        #expect(throws: ChemCoreError.self) { try molarVolume(volumeL: 1, moles: 0) }
    }
}
