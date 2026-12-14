import Foundation

private let minus = "\u{2212}"

/// 사사오입(0에서 먼 쪽) 후 소수 `decimals`자리로 패딩 (음수면 10의 거듭제곱 자리까지 반올림). 음수는 U+2212.
private func render(_ value: Double, decimals: Int) throws -> String {
    // Swift description은 최단 왕복 표현 (60.85 → "60.85").
    guard var d = Decimal(string: "\(value)") else {
        throw ChemCoreError.invalidInput("숫자 변환 실패")
    }
    var r = Decimal()
    NSDecimalRound(&r, &d, decimals, .plain)
    let negative = r < 0
    var parts = "\(negative ? -r : r)".split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    if parts.count == 1 { parts.append("") }
    let frac = decimals > 0 ? parts[1].padding(toLength: decimals, withPad: "0", startingAt: 0) : ""
    let body = decimals > 0 ? "\(parts[0]).\(frac)" : parts[0]
    return (negative ? minus : "") + body
}

/// 소수 n자리.
public func formatFixed(_ value: Double, decimals: Int) throws -> String {
    guard value.isFinite else { throw ChemCoreError.invalidInput("비유한 값") }
    guard decimals >= 0 else { throw ChemCoreError.invalidInput("자릿수") }
    return try render(value, decimals: decimals)
}

/// 유효숫자 n자리. 0은 "0.00…"로 n자리.
public func formatSignificant(_ value: Double, digits: Int) throws -> String {
    guard value.isFinite else { throw ChemCoreError.invalidInput("비유한 값") }
    guard digits > 0 else { throw ChemCoreError.invalidInput("자릿수") }
    if value == 0 { return try render(0, decimals: digits - 1) }
    func exponent(_ v: Double) -> Int { Int(floor(log10(abs(v)))) }
    let first = try render(value, decimals: digits - 1 - exponent(value))
    // 반올림으로 자릿수가 올라간 경우(9.995 → 10.0) 새 지수로 다시 맞춤.
    guard let rounded = Double(first.replacingOccurrences(of: minus, with: "-")) else { return first }
    let e2 = exponent(rounded)
    if e2 != exponent(value) { return try render(rounded, decimals: digits - 1 - e2) }
    return first
}
