// LeChatelier.swift
// 르샤틀리에 원리의 정성 규칙. 평형 상수나 양을 계산하지 않고 이동 방향만 돌려줍니다.

public enum EquilibriumStress: Equatable, Sendable {
    case addReactant, removeReactant, addProduct, removeProduct, heat, cool
}

public enum EquilibriumShift: String, Equatable, Sendable {
    case forward = "정반응", reverse = "역반응"
}

/// 자극에 대한 평형 이동 방향. 가열·냉각은 정반응의 흡열 여부(`forwardIsEndothermic`)를 알아야 하며
/// 모르면(nil) `invalidInput`을 던집니다. 농도 자극은 흡열 여부와 무관합니다.
public func equilibriumShift(_ stress: EquilibriumStress, forwardIsEndothermic: Bool? = nil) throws -> EquilibriumShift {
    switch stress {
    case .addReactant, .removeProduct: return .forward
    case .removeReactant, .addProduct: return .reverse
    case .heat, .cool:
        guard let endothermic = forwardIsEndothermic else {
            throw ChemCoreError.invalidInput("정반응의 흡열·발열 여부")
        }
        // 가열은 흡열 방향, 냉각은 발열 방향으로 이동합니다.
        return (stress == .heat) == endothermic ? .forward : .reverse
    }
}
