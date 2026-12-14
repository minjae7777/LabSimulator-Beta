// ponytail: 문법 = 원소[개수]… [부호 | ^숫자부호]. 전하는 끝에서만. 괄호·수화물(·)·계수·공백은 throw, 필요 시 파서 확장
private let subscripts: [Character] = ["₀", "₁", "₂", "₃", "₄", "₅", "₆", "₇", "₈", "₉"]
private let superscripts: [Character] = ["⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹"]

private func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
private func isUpper(_ c: Character) -> Bool { c.isASCII && c.isUppercase }
private func isLower(_ c: Character) -> Bool { c.isASCII && c.isLowercase }

/// 입력 문법: 원소(`[A-Z][a-z]?`) + 선택적 개수(아래첨자), 끝에 선택적 전하.
/// 전하는 문자열 끝의 부호(`+`/`-`)이며 `^` 없이는 1가입니다 (`MnO4-` → MnO₄⁻, `NH4+` → NH₄⁺).
/// 2가 이상은 `^숫자부호` (`SO4^2-` → SO₄²⁻). `^1+`는 ⁺로 표시. `^`는 한 번, 숫자는 0으로 시작 불가.
public func formatChemicalFormula(_ input: String) throws -> String {
    var chars = Array(input)
    var charge = ""
    if let caret = chars.firstIndex(of: "^") {
        let tail = chars[(caret + 1)...]
        guard let sign = tail.last, sign == "+" || sign == "-" else {
            throw ChemCoreError.invalidInput("^ 뒤에 부호 없음")
        }
        let digits = tail.dropLast()
        guard !digits.isEmpty, digits.allSatisfy(isDigit), digits.first != "0" else {
            throw ChemCoreError.invalidInput("전하 숫자")
        }
        let mag = digits.count == 1 && digits.first == "1" ? "" : String(digits.map { superscripts[Int(String($0))!] })
        charge = mag + (sign == "+" ? "⁺" : "⁻")
        chars = Array(chars[..<caret])
    } else if let sign = chars.last, sign == "+" || sign == "-" {
        chars.removeLast()
        charge = sign == "+" ? "⁺" : "⁻"
    }
    guard !chars.isEmpty else { throw ChemCoreError.invalidInput("원소 없음") }
    var out = ""
    var i = 0
    while i < chars.count {
        guard isUpper(chars[i]) else { throw ChemCoreError.invalidInput("허용되지 않는 문자") }
        out.append(chars[i]); i += 1
        if i < chars.count, isLower(chars[i]) { out.append(chars[i]); i += 1 }
        while i < chars.count, isDigit(chars[i]) {
            out.append(subscripts[Int(String(chars[i]))!]); i += 1
        }
    }
    return out + charge
}
