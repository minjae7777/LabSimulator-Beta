import Foundation

/// KHP(프탈산수소칼륨) 몰질량 (g/mol).
public let khpMolarMass = 204.22

/// KHP 시료를 NaOH로 적정할 때 가한 부피에서의 pH (모의 곡선용).
/// 전하 균형 [Na⁺] + [K⁺] + [H⁺] = [OH⁻] + [HP⁻] + 2[P²⁻], 프탈산 Ka1 1.12e-3 · Ka2 3.91e-6.
// ponytail: 이양성자 KHP 전용, 25 ℃ Kw·활동도 무시. 다른 다양성자산이 필요하면 α분율 일반식으로 확장
public func khpPH(massG: Double, titrantM: Double, volumeML: Double, waterML: Double = 50) throws -> Double {
    guard massG.isFinite, massG > 0 else { throw ChemCoreError.invalidInput("KHP 질량") }
    guard titrantM.isFinite, titrantM > 0 else { throw ChemCoreError.invalidInput("NaOH 농도") }
    guard volumeML.isFinite, volumeML >= 0 else { throw ChemCoreError.invalidInput("가한 부피") }
    guard waterML.isFinite, waterML > 0 else { throw ChemCoreError.invalidInput("용매 부피") }
    let ka1 = 1.12e-3, ka2 = 3.91e-6, kw = 1e-14
    let liters = (waterML + volumeML) / 1000
    let total = massG / khpMolarMass / liters
    let sodium = titrantM * volumeML / 1000 / liters
    // pH에 대해 단조 감소: 낮은 pH에서 양수.
    func balance(_ pH: Double) -> Double {
        let h = pow(10, -pH)
        let d = h * h + ka1 * h + ka1 * ka2
        return sodium + total + h - kw / h - total * (ka1 * h + 2 * ka1 * ka2) / d
    }
    var lo = 0.0, hi = 14.0
    guard balance(lo) > 0, balance(hi) < 0 else { throw ChemCoreError.noSolution }
    for _ in 0..<60 {
        let mid = (lo + hi) / 2
        if balance(mid) > 0 { lo = mid } else { hi = mid }
    }
    return (lo + hi) / 2
}

/// KHP와 NaOH가 1:1로 반응하는 이론 당량점 부피 (mL).
public func khpEquivalenceML(massG: Double, titrantM: Double) throws -> Double {
    guard massG.isFinite, massG > 0 else { throw ChemCoreError.invalidInput("KHP 질량") }
    guard titrantM.isFinite, titrantM > 0 else { throw ChemCoreError.invalidInput("NaOH 농도") }
    return massG / khpMolarMass / titrantM * 1000
}
