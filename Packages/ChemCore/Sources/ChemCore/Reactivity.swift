// Reactivity.swift
// 금속 치환 반응의 자발성. 전위는 호출자가 넘깁니다.

/// 금속의 표준환원전위가 이온 쪽보다 낮으면 금속이 이온을 환원(치환)합니다.
/// 자발 조건 ΔE° = E°cathode(이온) − E°anode(금속) > 0.
public func displaces(metalPotential: Double, ionPotential: Double) throws -> Bool {
    guard metalPotential.isFinite, ionPotential.isFinite else { throw ChemCoreError.invalidInput("전위") }
    return ionPotential - metalPotential > 0
}
