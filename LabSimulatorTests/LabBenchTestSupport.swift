import Foundation
@testable import LabSimulator

/// 테스트 도우미: 사용자가 「한 방울」을 눌러 기록 조건을 채우는 조작(뷰렛이 아닌 방울 적가).
extension LabBenchDefinition {
    /// 방울 적가 단계를 한 방울씩 더해 기록할 수 있는 상태로 만듭니다. 방울 적가가 아니거나 이미 조건을 채웠으면 그대로입니다.
    func fillingDrops(_ step: LabBenchStep, in state: LabBenchState) throws -> LabBenchState {
        guard case .dose(let dose) = step.control, dose.burette == nil else { return state }
        var state = state
        while (state.inputs[dose.key] ?? 0) == 0 || dose.ready?(state) != nil {
            guard case .success(let next) = addDose(step.id, in: state) else { break }
            state = next
        }
        return state
    }
}

extension LabBenchStep.Quantity {
    /// 사용자가 계기를 정확히 읽어 입력한 값(계기 표시가 있으면 그 값, 없으면 기본값).
    func testValue(in state: LabBenchState) -> Double { reading?(state) ?? defaultValue }
}

extension LabBenchModel {
    /// 화면의 「한 방울」과 같은 경로(addDose)로 기록 조건을 채웁니다.
    func fillDrops(_ step: LabBenchStep) {
        guard case .dose(let dose) = step.control, dose.burette == nil else { return }
        while (state.inputs[dose.key] ?? 0) == 0 || dose.ready?(state) != nil {
            let before = state.inputs[dose.key]
            addDose(step)
            if state.inputs[dose.key] == before { break }
        }
    }
}
