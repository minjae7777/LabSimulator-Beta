// IdealGas.swift
// 이상기체와 건조 기체 압력 보정. 압력은 atm, 부피는 L, 온도는 K입니다.

import Foundation

/// 기체 상수 L·atm/(mol·K), `gasConstant`(J/(mol·K))에서 1 atm = 101.325 kPa로 유도합니다.
public let gasConstantLAtm = gasConstant / 101.325

/// n = PV / RT.
public func idealGasMoles(pressureAtm: Double, volumeL: Double, kelvin: Double) throws -> Double {
    guard pressureAtm.isFinite, pressureAtm >= 0 else { throw ChemCoreError.invalidInput("압력") }
    guard volumeL.isFinite, volumeL >= 0 else { throw ChemCoreError.invalidInput("부피") }
    guard kelvin.isFinite, kelvin > 0 else { throw ChemCoreError.invalidInput("온도") }
    return pressureAtm * volumeL / (gasConstantLAtm * kelvin)
}

/// V = nRT / P (L).
public func idealGasVolumeL(pressureAtm: Double, moles: Double, kelvin: Double) throws -> Double {
    guard pressureAtm.isFinite, pressureAtm > 0 else { throw ChemCoreError.invalidInput("압력") }
    guard moles.isFinite, moles >= 0 else { throw ChemCoreError.invalidInput("몰수") }
    guard kelvin.isFinite, kelvin > 0 else { throw ChemCoreError.invalidInput("온도") }
    return moles * gasConstantLAtm * kelvin / pressureAtm
}

/// P_기체 = P_전체 − P_수증기. 같은 단위로 넘기고, 결과가 음수면 오류.
public func dryGasPressure(total: Double, vapor: Double) throws -> Double {
    guard total.isFinite, total >= 0, vapor.isFinite, vapor >= 0 else { throw ChemCoreError.invalidInput("압력") }
    guard total >= vapor else { throw ChemCoreError.invalidInput("수증기압이 전체 압력보다 큼") }
    return total - vapor
}

/// 몰부피 (L/mol) = V / n.
public func molarVolume(volumeL: Double, moles: Double) throws -> Double {
    guard volumeL.isFinite, volumeL >= 0 else { throw ChemCoreError.invalidInput("부피") }
    guard moles.isFinite, moles > 0 else { throw ChemCoreError.invalidInput("몰수") }
    return volumeL / moles
}
