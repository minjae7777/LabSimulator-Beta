public func celsiusToKelvin(_ celsius: Double) throws -> Double {
    guard celsius.isFinite, celsius >= -273.15 else {
        throw ChemCoreError.invalidInput("절대영도 미만이거나 비유한 온도")
    }
    return celsius + 273.15
}

/// g/cm³ = g/mL. 밀도는 호출자가 넘깁니다.
public func volumeML(massGrams: Double, densityGramsPerML: Double) throws -> Double {
    guard massGrams.isFinite, massGrams >= 0 else { throw ChemCoreError.invalidInput("질량") }
    guard densityGramsPerML.isFinite, densityGramsPerML > 0 else {
        throw ChemCoreError.invalidInput("밀도")
    }
    return massGrams / densityGramsPerML
}
