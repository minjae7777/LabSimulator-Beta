// Calorimetry.swift
// 열량계 상수와 반응열. 순수 함수이며 중간 반올림을 하지 않습니다. 비열은 호출자가 넘깁니다.

import Foundation

private func requireNonNegative(_ values: [Double], _ name: String) throws {
    guard values.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw ChemCoreError.invalidInput(name) }
}

/// q = m·c·ΔT (J). ΔT는 부호가 있습니다.
public func heat(mass: Double, specificHeat: Double, deltaT: Double) throws -> Double {
    try requireNonNegative([mass, specificHeat], "질량·비열")
    guard deltaT.isFinite else { throw ChemCoreError.invalidInput("ΔT") }
    return mass * specificHeat * deltaT
}

/// 온수·냉수 혼합으로 구한 열량계 상수 (J/℃) = [m_h·c·(T_h−T_f) − m_c·c·(T_f−T_c)] / (T_f−T_c).
public func calorimeterConstant(hotMass: Double, hotTemperature: Double, coldMass: Double, coldTemperature: Double,
                                finalTemperature: Double, specificHeat: Double) throws -> Double {
    try requireNonNegative([hotMass, coldMass, specificHeat], "질량·비열")
    guard [hotTemperature, coldTemperature, finalTemperature].allSatisfy(\.isFinite) else {
        throw ChemCoreError.invalidInput("온도")
    }
    let rise = finalTemperature - coldTemperature
    guard rise != 0 else { throw ChemCoreError.invalidInput("T_f − T_c가 0") }
    return (hotMass * specificHeat * (hotTemperature - finalTemperature)
            - coldMass * specificHeat * rise) / rise
}

/// q_반응 = −(m·c·ΔT + C_cal·ΔT) (J).
public func reactionHeat(solutionMass: Double, specificHeat: Double, calorimeterConstant: Double, deltaT: Double) throws -> Double {
    try requireNonNegative([solutionMass, specificHeat], "질량·비열")
    guard calorimeterConstant.isFinite, deltaT.isFinite else { throw ChemCoreError.invalidInput("열량계 상수·ΔT") }
    return -(solutionMass * specificHeat * deltaT + calorimeterConstant * deltaT)
}

/// 몰당 엔탈피 (kJ/mol) = q(J) / n / 1000.
public func molarEnthalpy(heatJoules: Double, moles: Double) throws -> Double {
    guard heatJoules.isFinite else { throw ChemCoreError.invalidInput("열량") }
    guard moles.isFinite, moles > 0 else { throw ChemCoreError.invalidInput("몰수") }
    return heatJoules / moles / 1000
}
