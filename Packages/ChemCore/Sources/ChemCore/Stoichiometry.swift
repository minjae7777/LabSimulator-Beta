// 몰질량은 호출자가 넘깁니다 (원자량 표 없음).

public func molesFromMass(grams: Double, molarMass: Double) throws -> Double {
    guard grams.isFinite, grams >= 0 else { throw ChemCoreError.invalidInput("질량") }
    guard molarMass.isFinite, molarMass > 0 else { throw ChemCoreError.invalidInput("몰질량") }
    return grams / molarMass
}

/// min(moles / coefficient).
public func limitingExtent(_ reactants: [(moles: Double, coefficient: Double)]) throws -> Double {
    guard !reactants.isEmpty else { throw ChemCoreError.invalidInput("반응물 없음") }
    var extent = Double.infinity
    for r in reactants {
        guard r.moles.isFinite, r.moles >= 0 else { throw ChemCoreError.invalidInput("몰수") }
        guard r.coefficient.isFinite, r.coefficient > 0 else { throw ChemCoreError.invalidInput("계수") }
        extent = min(extent, r.moles / r.coefficient)
    }
    return extent
}

public func theoreticalYieldGrams(limitingMoles: Double, productMolarMass: Double) throws -> Double {
    guard limitingMoles.isFinite, limitingMoles >= 0 else { throw ChemCoreError.invalidInput("몰수") }
    guard productMolarMass.isFinite, productMolarMass > 0 else {
        throw ChemCoreError.invalidInput("몰질량")
    }
    return limitingMoles * productMolarMass
}

/// 100 · actual / theoretical.
public func percentYield(actualGrams: Double, theoreticalGrams: Double) throws -> Double {
    guard actualGrams.isFinite, actualGrams >= 0 else { throw ChemCoreError.invalidInput("실측 질량") }
    guard theoreticalGrams.isFinite, theoreticalGrams > 0 else {
        throw ChemCoreError.invalidInput("이론 질량")
    }
    return 100 * actualGrams / theoreticalGrams
}
