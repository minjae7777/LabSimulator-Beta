// Kinetics.swift
// 선형 회귀, 반응차수(초기속도법), 아레니우스 활성화에너지. 순수 함수이며 중간 반올림을 하지 않습니다.

import Foundation

public struct LinearFit: Equatable, Sendable {
    public let slope: Double, intercept: Double, rSquared: Double
}

/// 최소제곱 직선 y = slope·x + intercept. 점 2개 이상, x의 분산이 0이면 오류.
/// y가 모두 같으면 잔차가 0이므로 R²는 1입니다.
public func linearFit(x: [Double], y: [Double]) throws -> LinearFit {
    guard x.count == y.count else { throw ChemCoreError.invalidInput("x·y 길이 불일치") }
    guard x.count >= 2 else { throw ChemCoreError.invalidInput("점이 2개 미만") }
    guard x.allSatisfy(\.isFinite), y.allSatisfy(\.isFinite) else { throw ChemCoreError.invalidInput("비유한 값") }
    let n = Double(x.count)
    let meanX = x.reduce(0, +) / n, meanY = y.reduce(0, +) / n
    let sxx = x.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
    guard sxx > 0 else { throw ChemCoreError.invalidInput("x의 분산이 0") }
    let sxy = zip(x, y).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
    let slope = sxy / sxx, intercept = meanY - slope * meanX
    let ssTotal = y.reduce(0) { $0 + ($1 - meanY) * ($1 - meanY) }
    let ssResidual = zip(x, y).reduce(0) { $0 + ($1.1 - (slope * $1.0 + intercept)) * ($1.1 - (slope * $1.0 + intercept)) }
    return LinearFit(slope: slope, intercept: intercept, rSquared: ssTotal > 0 ? 1 - ssResidual / ssTotal : 1)
}

/// 초기속도법(rate ∝ 1/time): 차수 = ln(t1/t2) / ln(c2/c1). 두 농도가 같으면 오류.
public func reactionOrder(concentration1: Double, time1: Double, concentration2: Double, time2: Double) throws -> Double {
    let values = [concentration1, time1, concentration2, time2]
    guard values.allSatisfy({ $0.isFinite && $0 > 0 }) else { throw ChemCoreError.invalidInput("농도·시간") }
    guard concentration1 != concentration2 else { throw ChemCoreError.invalidInput("두 농도가 같음") }
    return log(time1 / time2) / log(concentration2 / concentration1)
}

/// 기체 상수 J/(mol·K). SI 정의에 따른 CODATA 2018 정확값.
public let gasConstant = 8.314462618

/// ln k vs 1/T 기울기(K)에서 Ea (J/mol) = −기울기 × R.
public func activationEnergy(slope: Double) throws -> Double {
    guard slope.isFinite else { throw ChemCoreError.invalidInput("기울기") }
    return -slope * gasConstant
}
