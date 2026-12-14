// LabBenchBurette.swift
// 뷰렛 적가(5·7주차)의 순수 로직. 구형 BuretteFlow(꼭지 유량·한 방울·재충전)를 그대로 호출하고, 저장 상태(누적 inputs[key]와 재충전 refills[key])와
// BuretteFlow 사이를 오갑니다. 오차 원인(TitrationErrors)도 상태의 inputs에서 읽고 씁니다. UI에 의존하지 않습니다.

import ChemCore
import Foundation

struct LabBenchBurette {
    let key: String
    let capacity: Double
    let refillable: Bool

    init?(_ step: LabBenchStep, in state: LabBenchState) {
        guard case .dose(let dose) = step.control, let burette = dose.burette else { return nil }
        key = dose.key
        capacity = burette.capacity(state)
        refillable = burette.refillable
    }

    /// 시계 값이 필요 없는(유량 0) 복원에 쓰는 고정 시각.
    static let epoch = Date(timeIntervalSinceReferenceDate: 0)

    func refilled(_ state: LabBenchState) -> Bool { state.refills[key] != nil }
    func total(_ state: LabBenchState) -> Double { state.inputs[key] ?? 0 }
    /// 지금 구간의 눈금(mL). 재충전했다면 두 번째 구간의 값입니다.
    func segment(_ state: LabBenchState) -> Double { max(0, total(state) - (refilled(state) ? capacity : 0)) }
    func empty(_ state: LabBenchState) -> Bool { segment(state) >= capacity }

    /// 저장 상태에서 BuretteFlow를 복원합니다(유량 0).
    func flow(_ state: LabBenchState, at time: Date = epoch) -> BuretteFlow {
        var flow = BuretteFlow()
        if refilled(state) {
            flow.addDrop(capacity, at: time, limit: capacity)
            flow.refill(at: time, capacity: capacity)
        }
        let current = segment(state)
        if current > 0 { flow.addDrop(current, at: time, limit: capacity) }
        return flow
    }

    /// 흐름이 멈춘 시점의 누적을 상태에 적습니다(1e-6 단위 정리).
    func settled(_ flow: BuretteFlow, at time: Date, in state: LabBenchState) -> LabBenchState {
        var next = state
        let total = flow.totalVolume(at: time, capacity: capacity)
        next.inputs[key] = total > 0 ? (total * 1e6).rounded() / 1e6 : nil
        return next
    }

    func addDrop(_ amount: Double, unit: String, in state: LabBenchState) -> Result<LabBenchState, LabBenchError> {
        guard amount.isFinite, amount > 0 else { return .failure(.invalidInput) }
        guard !empty(state) else { return .failure(.overLimit(maximum: capacity, unit: unit)) }
        var restored = flow(state)
        restored.addDrop(amount, at: Self.epoch, limit: capacity)
        return .success(settled(restored, at: Self.epoch, in: state))
    }

    /// 구형 규칙: 1회, 용량에 닿은 뒤, 첫 구간 최종 눈금(0…용량)을 읽어 입력해야 합니다.
    func refill(firstReading: Double?, in state: LabBenchState) -> Result<LabBenchState, LabBenchError> {
        guard refillable else { return .failure(.refill("이 적정은 뷰렛을 다시 채우지 않습니다")) }
        guard !refilled(state) else { return .failure(.refill("뷰렛은 한 번만 다시 채울 수 있습니다")) }
        guard empty(state) else { return .failure(.refill("뷰렛이 아직 비지 않았습니다")) }
        guard let firstReading, firstReading.isFinite, (0...capacity).contains(firstReading) else {
            return .failure(.refill("채우기 전에 첫 구간의 최종 눈금(0~\(capacity.formatted()) mL)을 읽어 입력하세요"))
        }
        var next = state
        next.refills[key] = firstReading
        return .success(next)
    }
}

/// 5·7주차가 함께 쓰는 오차 원인(구형 TitrationErrorControls의 값)과 방울 부피의 상태 표현.
enum LabBenchTitrationErrors {
    static let extraKey = "err-extra", parallaxKey = "err-parallax", bubbleKey = "err-bubble", dropKey = "drop-ml", flowKey = "max-flow"

    static func errors(_ state: LabBenchState) -> TitrationErrors {
        var errors = TitrationErrors()
        errors.extraDrops = min(max(Int((state.inputs[extraKey] ?? 0).rounded()), 0), 20)
        errors.parallaxML = state.inputs[parallaxKey] ?? 0
        errors.bubbleML = max(state.inputs[bubbleKey] ?? 0, 0)
        return errors
    }

    static func setting(_ errors: TitrationErrors, in state: LabBenchState) -> LabBenchState {
        func tidy(_ value: Double) -> Double? { value == 0 ? nil : (value * 1e6).rounded() / 1e6 }
        var next = state
        next.inputs[extraKey] = errors.extraDrops > 0 ? Double(min(errors.extraDrops, 20)) : nil
        next.inputs[parallaxKey] = tidy(errors.parallaxML)
        next.inputs[bubbleKey] = tidy(errors.bubbleML)
        return next
    }

    /// 적가에 쓴 한 방울 부피(설정값을 첫 조작 때 상태에 남깁니다). 없으면 앱 기본값 0.05 mL.
    static func dropML(_ state: LabBenchState) -> Double { state.inputs[dropKey] ?? 0.05 }
}
