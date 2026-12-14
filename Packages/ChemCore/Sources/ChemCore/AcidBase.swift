import Foundation

// ponytail: Kw 25 ℃ 고정, 온도 보정은 요구 시 추가
private let kw = 1e-14

/// 단일 일양성자 약산 + 순 강전해질 계의 pH.
/// totalWeakAcid: [HA] + [A⁻] 총농도 (mol/L); netStrongCation: [Na⁺]+[K⁺]… − [Cl⁻]… (mol/L)
/// 전하 균형식 [H⁺] + S = [OH⁻] + C·Ka/(Ka + [H⁺]).
// ponytail: 일양성자산만 지원, 다양성자 필요 시 α분율로 확장
// ponytail: 활동도 계수 무시 (이상 용액 가정); 탐색 구간 pH [−2, 16] 밖은 noSolution
public func solvePH(totalWeakAcid: Double, pKa: Double, netStrongCation: Double = 0) throws -> Double {
    guard totalWeakAcid.isFinite, totalWeakAcid >= 0 else { throw ChemCoreError.invalidInput("총농도") }
    guard netStrongCation.isFinite else { throw ChemCoreError.invalidInput("순 강전해질") }
    guard pKa.isFinite else { throw ChemCoreError.invalidInput("pKa") }
    let ka = pow(10, -pKa)
    // h에 대해 단조 증가 → pH에 대해 단조 감소, 유일근.
    func g(_ pH: Double) -> Double {
        let h = pow(10, -pH)
        return h + netStrongCation - kw / h - totalWeakAcid * ka / (ka + h)
    }
    var lo = -2.0, hi = 16.0  // g(lo) > 0 > g(hi) 이어야 함
    guard g(lo) > 0, g(hi) < 0 else { throw ChemCoreError.noSolution }
    for _ in 0..<200 {
        let mid = (lo + hi) / 2
        guard mid > lo, mid < hi else { break }
        if g(mid) > 0 { lo = mid } else { hi = mid }
    }
    return (lo + hi) / 2
}

/// 비교 표시 전용. solver에서 호출하지 않습니다.
public func hendersonHasselbalchPH(pKa: Double, acid: Double, base: Double) throws -> Double {
    guard pKa.isFinite else { throw ChemCoreError.invalidInput("pKa") }
    guard acid.isFinite, acid > 0, base.isFinite, base > 0 else {
        throw ChemCoreError.invalidInput("농도")
    }
    return pKa + log10(base / acid)
}
