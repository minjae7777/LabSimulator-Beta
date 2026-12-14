import ChemCore
import Foundation
import Testing
@testable import LabSimulator

/// F4-2: 9주차 ln k – 1/T 선형 회귀와 활성화에너지. 입력은 아레니우스식으로 만든 합성 데이터이며 실측이 아닙니다.
struct AnalysisRegressionTests {
    private static let temperatures = [20.0, 30.0, 40.0, 50.0]

    /// k = 1/t, ln k = ln A − Ea/(R·T) 를 따르는 시간. Ea를 알고 있는 값(kJ/mol)으로 만듭니다.
    private static func times(ea kilojoules: Double) throws -> [Double] {
        try temperatures.map { celsius in
            let kelvin = try celsiusToKelvin(celsius), reference = try celsiusToKelvin(20)
            return 40 * exp(kilojoules * 1000 / gasConstant * (1 / kelvin - 1 / reference))
        }
    }

    private func result(temperatures: [Double], times: [Double]) throws -> (AnalysisTemplate, AnalysisResult) {
        let template = try AnalysisFixtures.template(9)
        let rows: [(String, String, [String])] = [
            ("temperature", "temperature", temperatures.map { String($0) }),
            ("temperature", "time", times.map { String($0) }),
        ]
        return (template, try AnalysisFixtures.result(template, AnalysisFixtures.records(rows, for: template)))
    }

    @Test func weekNineTemplateIsVersionTwoDraftWithRegression() throws {
        let template = try AnalysisFixtures.template(9)
        #expect(template.version == 2 && template.status == .draft && template.basis == "일반 화학 실험 원리에 따라 작성한 초안 형식 — 반응 속도와 활성화 에너지")
        #expect(template.regressions?.map(\.key) == ["arrhenius"])
        #expect(template.tables.contains { $0.kind == .regression })
    }

    @Test func recoversKnownActivationEnergy() throws {
        let times = try Self.times(ea: 50)
        let (_, result) = try result(temperatures: Self.temperatures, times: times)
        let output = try #require(result.regressions.first)
        #expect(output.reason == nil && output.count == 4)
        let energy = try #require(output.activationEnergy)
        #expect(abs(energy.value - 50) < 1e-6 && energy.unit == "kJ/mol")
        #expect(try #require(output.rSquared).value > 0.999999)
        // ChemCore 직접 호출과 같은 값
        let x = try Self.temperatures.map { 1 / (try celsiusToKelvin($0)) }
        let y = times.map { log(1 / $0) }
        let fit = try linearFit(x: x, y: y)
        #expect(output.slope?.value == fit.slope && output.intercept?.value == fit.intercept)
        #expect(energy.value == (try activationEnergy(slope: fit.slope)) / 1000)
    }

    @Test func fewerThanTwoPointsOrZeroVarianceIsNotCalculated() throws {
        let (_, one) = try result(temperatures: [20], times: [40])
        let first = try #require(one.regressions.first)
        #expect(first.slope == nil && first.activationEnergy == nil && first.reason?.contains("2점") == true && first.count == 1)
        let (_, none) = try result(temperatures: [], times: [])
        #expect(none.regressions.first?.reason != nil)
        let (_, same) = try result(temperatures: [25, 25, 25], times: [40, 41, 42])
        let flat = try #require(same.regressions.first)
        #expect(flat.slope == nil && flat.reason?.contains("같아") == true && flat.count == 3)
    }

    @Test func templatesWithoutBlockBehaveAsBefore() throws {
        for week in [2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13] {
            let template = try AnalysisFixtures.template(week)
            #expect(template.regressions == nil && !template.tables.contains { $0.kind == .regression })
            let result = try AnalysisFixtures.result(template, [])
            #expect(result.regressions.isEmpty)
        }
        // 9주차 version 1 사본(회귀 블록 없음)은 그대로 열리고 회귀를 계산하지 않습니다.
        let current = try AnalysisFixtures.template(9)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
        json["regressions"] = nil
        json["version"] = 1
        json["tables"] = (json["tables"] as? [[String: Any]])?.filter { $0["kind"] as? String != "regression" }
        json["derived"] = (json["derived"] as? [[String: Any]])?.filter { !["inverseT", "lnRate"].contains($0["key"] as? String ?? "") }
        let old = try JSONDecoder().decode(AnalysisTemplate.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.version == 1 && old.regressions == nil)
        let records = try AnalysisFixtures.records([("temperature", "temperature", ["20", "30"]), ("temperature", "time", ["40", "20"])], for: old)
        let reopened = try AnalysisFixtures.result(old, records)
        #expect(reopened.regressions.isEmpty && reopened.calculated[.init(group: "temperature", key: "rate", trial: 2)]?.value == 0.05)
    }

    @Test func reportTableAndCopiedTextIncludeRegression() throws {
        let (template, result) = try result(temperatures: Self.temperatures, times: try Self.times(ea: 50))
        let spec = try #require(template.tables.first { $0.kind == .regression })
        let table = result.reportTable(spec, number: 3, combinedStats: false)
        #expect(table.caption == "표 3. 선형 회귀 (ln k – 1/T)")
        #expect(table.plainText.contains("활성화에너지 Ea (kJ/mol)\t50.0") && table.plainText.contains("R²\t1.0000"))
        #expect(table.html.contains("기울기"))
        #expect(result.calculationText.contains("선형 회귀 (ln k – 1/T)") && result.calculationText.contains("Ea = "))
        // 데이터가 모자라면 이유가 표에 나옵니다.
        let (_, short) = try self.result(temperatures: [20], times: [40])
        #expect(short.reportTable(spec, number: 3, combinedStats: false).plainText.contains("계산하지 않음"))
    }
}
