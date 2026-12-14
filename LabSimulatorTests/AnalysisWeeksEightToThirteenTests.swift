import ChemCore
import Foundation
import SwiftData
import Testing
@testable import LabSimulator

/// 8~13주차 템플릿. 아래 입력 숫자는 모두 합성 테스트 입력이며 실측이 아닙니다.
struct AnalysisWeeksEightToThirteenTests {
    /// 갱신 전(version 1) 8주차 템플릿. 이 사본으로 만든 세션이 그대로 열려야 합니다.
    private static let week8Version1 = #"""
    {"week":8,"version":1,"status":"draft","basis":"일반 화학 실험 원리에 따라 작성한 초안 형식 — 화학 평형 이동","groups":[{"key":"concentration","labelKo":"Fe³⁺ + SCN⁻ ⇌ FeSCN²⁺","trials":3},{"key":"temperature","labelKo":"코발트 착물","trials":2}],"trials":3,"inputs":[{"key":"tube","labelKo":"시험관 식별","unit":"","group":"concentration","valueType":"observation"},{"key":"addition","labelKo":"추가 물질","unit":"","group":"concentration","valueType":"observation"},{"key":"intensity","labelKo":"색 진하기","unit":"","group":"concentration","valueType":"choice","choices":["진해짐","옅어짐","변화 없음"]},{"key":"color","labelKo":"색 관찰","unit":"","group":"concentration","valueType":"observation"},{"key":"interpretation","labelKo":"평형 이동 해석","unit":"","group":"concentration","valueType":"observation"},{"key":"condition","labelKo":"온도 조작","unit":"","group":"temperature","valueType":"choice","choices":["가열","냉각"]},{"key":"color","labelKo":"색 관찰","unit":"","group":"temperature","valueType":"observation"},{"key":"interpretation","labelKo":"평형 이동 해석","unit":"","group":"temperature","valueType":"observation"}],"references":[],"constants":[],"derived":[],"statistics":[],"tables":[{"key":"observations","title":"시험관별 색 관찰","kind":"readings","keys":["tube","addition","intensity","color","condition"]},{"key":"discussion","title":"고찰용 보조표","kind":"discussion","keys":["tube","addition","condition","interpretation"]}],"charts":[]}
    """#

    private func result(_ week: Int, _ rows: [(String, String, [String])]) throws -> (AnalysisTemplate, AnalysisResult) {
        let template = try AnalysisFixtures.template(week)
        let records = try AnalysisFixtures.records(rows, for: template)
        return (template, try AnalysisFixtures.result(template, records))
    }

    private func value(_ result: AnalysisResult, _ group: String, _ key: String, trial: Int = 1) throws -> Double {
        try #require(result.calculated[.init(group: group, key: key, trial: trial)]).value
    }

    @Test func templatesLoadWithStatusAndBasis() throws {
        let catalog = try AnalysisTemplateCatalog.load(in: AnalysisFixtures.bundle)
        #expect(catalog.templates.map(\.week) == Array(2...13))
        #expect(catalog.templates.filter { $0.week <= 7 }.allSatisfy { $0.version == 1 && $0.status == .confirmed })
        let eight = try AnalysisFixtures.template(8)
        #expect(eight.version == 2 && eight.status == .draft)
        #expect(eight.basis == "일반 화학 실험 원리에 따라 작성한 초안 형식 — 화학 평형 이동")
        for week in 9...13 {
            let template = try AnalysisFixtures.template(week)
            // 9주차는 ln k–1/T 회귀 블록을 더해 version 2(F4-2). 나머지는 그대로 version 1입니다.
            #expect(template.version == (week == 9 ? 2 : 1) && template.status == .draft && template.basis.hasPrefix("일반 화학 실험 원리에 따라 작성한 초안 형식 — "))
        }
    }

    @Test func dataEntryIsAvailableForWeeksEightToThirteen() throws {
        let templates = try AnalysisTemplateCatalog.load(in: AnalysisFixtures.bundle).templates
        for week in 8...13 {
            let template = try #require(AnalysisSessions.availableTemplate(for: week, templates: templates, content: nil))
            #expect(template.week == week)
            // 이 값이 .draft이면 목록·세션 화면·편집기가 「초안 — 검토 후 확정」 배지를 표시합니다.
            #expect(template.status == .draft)
        }
        #expect(AnalysisSessions.availableTemplate(for: 8, templates: templates, content: nil)?.version == 2)
    }

    @MainActor @Test func sessionCapturedWithWeekEightVersionOneStillOpens() throws {
        let old = try JSONDecoder().decode(AnalysisTemplate.self, from: Data(Self.week8Version1.utf8))
        #expect(old.version == 1)
        let session = try MeasurementSession.capturing(title: "v1 세션", template: old, content: nil)
        let current = try AnalysisTemplateCatalog.load(in: AnalysisFixtures.bundle).templates
        let (opened, _) = try #require(session.analysisSnapshot(templates: current, reagents: try CatalogLoader.reagents(in: AnalysisFixtures.bundle)))
        #expect(opened.version == 1 && opened.inputs.contains { $0.key == "intensity" })
        let records = try AnalysisFixtures.records([("concentration", "intensity", ["진해짐"])], for: opened)
        let reopened = try AnalysisFixtures.result(opened, records)
        #expect(reopened.readings[.init(group: "concentration", key: "intensity", trial: 1)]?.raw == "진해짐")
    }

    @Test func weekEightSplitsObservationsFromJudgementsAndPrefillsNothing() throws {
        let (template, empty) = try result(8, [])
        let table2 = empty.reportTable(template.tables[0], number: 2, combinedStats: false)
        #expect(table2.headings == ["항목", "1회", "2회", "3회", "4회", "5회"])
        #expect(table2.rows.filter { !$0.section }.allSatisfy { $0.cells.dropFirst().allSatisfy { $0 == "—" } })
        let (_, filled) = try result(8, [
            ("concentration", "addition", ["KSCN"]), ("concentration", "color", ["진한 적갈색"]),
            ("concentration", "precipitate", ["없음"]), ("concentration", "shift", ["정반응"]),
            ("temperature", "condition", ["온수조", "얼음물조"]), ("temperature", "temperatureColor", ["보라색", "분홍색"]),
            ("temperature", "temperatureShift", ["정반응", "역반응"]),
        ])
        let observations = filled.reportTable(template.tables[0], number: 2, combinedStats: false)
        #expect(observations.plainText.contains("진한 적갈색") && !observations.plainText.contains("정반응"))
        let temperature = filled.reportTable(template.tables[2], number: 4, combinedStats: false)
        #expect(temperature.plainText.contains("온수조\t얼음물조") && temperature.plainText.contains("보라색\t분홍색"))
        #expect(!temperature.plainText.contains("역반응"))
        let discussion = filled.reportTable(template.tables[3], number: 5, combinedStats: false)
        #expect(discussion.plainText.contains("정반응") && discussion.plainText.contains("역반응"))
        #expect(template.derived.isEmpty)
    }

    @Test func weekNineRelativeRateIsReciprocalTime() throws {
        let (template, result) = try result(9, [
            ("concentration", "thiosulfate", ["0.10", "0.05"]), ("concentration", "time", ["20", "40"]),
            ("temperature", "temperature", ["25", "35"]), ("temperature", "time", ["50", "25"]),
        ])
        #expect(try value(result, "concentration", "rate", trial: 1) == 0.05)
        #expect(try value(result, "concentration", "rate", trial: 2) == 0.025)
        #expect(try value(result, "temperature", "rate", trial: 2) == 0.04)
        #expect(template.charts.isEmpty)
        #expect(result.problems.isEmpty)
        let zero = try AnalysisFixtures.result(template, AnalysisFixtures.records([("concentration", "time", ["0"])], for: template))
        #expect(zero.calculated[.init(group: "concentration", key: "rate", trial: 1)] == nil && zero.problems.count == 1)
    }

    @Test func weekTenCalorimeterConstantAndNeutralizationMatchChemCore() throws {
        // 합성 테스트 입력 (실측 아님).
        let (template, result) = try result(10, [
            ("calibration", "coldMass", ["50.0"]), ("calibration", "coldTemp", ["20.0"]),
            ("calibration", "hotMass", ["50.0"]), ("calibration", "hotTemp", ["60.0"]),
            ("calibration", "finalTemp", ["39.1"]),
            ("neutralization", "acidVolume", ["50.0"]), ("neutralization", "acidConc", ["1.0"]),
            ("neutralization", "baseVolume", ["50.0"]), ("neutralization", "baseConc", ["1.0"]),
            ("neutralization", "initialTemp", ["20.0"]), ("neutralization", "maxTemp", ["26.5"]),
        ])
        let constants = Dictionary(uniqueKeysWithValues: template.constants.map { ($0.key, $0.value) })
        let c = try #require(constants["specificHeat"]), density = try #require(constants["solutionDensity"])
        #expect(c == 4.18 && density == 1.0 && constants["literatureEnthalpy"] == -57.3)
        let cal = try calorimeterConstant(hotMass: 50, hotTemperature: 60, coldMass: 50, coldTemperature: 20,
                                          finalTemperature: 39.1, specificHeat: c)
        #expect(abs(try value(result, "calibration", "calorimeterConstant") - cal) < 1e-9)
        let heatReleased = try reactionHeat(solutionMass: 100 * density, specificHeat: c, calorimeterConstant: cal, deltaT: 6.5)
        let enthalpy = try molarEnthalpy(heatJoules: heatReleased, moles: 50.0 * 1.0 / 1000)
        #expect(abs(try value(result, "neutralization", "reactionHeat") - heatReleased) < 1e-9)
        #expect(abs(try value(result, "neutralization", "enthalpy") - enthalpy) < 1e-9)
        #expect(enthalpy < 0)
        #expect(abs(try value(result, "neutralization", "literatureDifference") - 100 * (-enthalpy - 57.3) / 57.3) < 1e-9)
        #expect(result.problems.isEmpty)
        let table = result.reportTable(template.tables[1], number: 2, combinedStats: false)
        #expect(table.notes.contains { $0.contains("물의 비열 (문헌, 확인 필요)") })
        #expect(result.calculationText.hasSuffix("계산은 반올림하기 전의 값으로 수행하였다."))
    }

    @Test func weekElevenRecoveryAndMeltingRange() throws {
        // 합성 테스트 입력 (실측 아님).
        let (template, result) = try result(11, [
            ("main", "crudeMass", ["2.00"]), ("main", "recrystallizedMass", ["1.70"]),
            ("main", "meltingStart", ["120.5"]), ("main", "meltingEnd", ["122.0"]), ("main", "crystal", ["흰색 바늘 모양"]),
        ])
        #expect(result.calculated[.init(group: "main", key: "recovery", trial: 1)]?.text == "85.0")
        #expect(abs(try value(result, "main", "meltingRange") - 1.5) < 1e-9)
        let table = result.reportTable(template.tables[0], number: 1, combinedStats: false)
        #expect(table.plainText.contains("흰색 바늘 모양") && table.plainText.contains("85.0"))
    }

    @Test func weekTwelveObservationTables() throws {
        let (template, result) = try result(12, [
            ("combination", "metal", ["Zn", "Cu"]), ("combination", "solution", ["CuSO₄", "ZnSO₄"]),
            ("combination", "surface", ["붉은 물질 석출", "변화 없음"]), ("combination", "reaction", ["반응함", "반응 안 함"]),
            ("combination", "interpretation", ["Zn이 Cu보다 반응성이 큼", "—"]),
        ])
        #expect(template.trials == 7 && template.derived.isEmpty)
        let results = result.reportTable(template.tables[0], number: 1, combinedStats: false)
        #expect(results.plainText.contains("Zn\tCu") && results.plainText.contains("반응함\t반응 안 함"))
        #expect(!results.plainText.contains("반응성이 큼"))
        let discussion = result.reportTable(template.tables[1], number: 2, combinedStats: false)
        #expect(discussion.plainText.contains("Zn이 Cu보다 반응성이 큼"))
    }

    @Test func weekThirteenGasLawMatchesChemCore() throws {
        // 합성 테스트 입력 (실측 아님). 수증기압은 사용자가 출처와 함께 입력하는 reference 입니다.
        let (template, result) = try result(13, [
            ("main", "mgMass", ["0.040"]), ("main", "gasVolume", ["40.9"]), ("main", "labTemp", ["22"]),
            ("main", "pressure", ["760"]), ("main", "vaporPressure", ["19.8"]),
        ])
        let magnesium = try #require(template.constants.first { $0.key == "mgMolarMass" }).value
        #expect(magnesium == 24.305)
        let theoretical = try molesFromMass(grams: 0.040, molarMass: magnesium)
        let dry = try dryGasPressure(total: 760, vapor: 19.8)
        let experimental = try idealGasMoles(pressureAtm: dry / 760, volumeL: 0.0409, kelvin: try celsiusToKelvin(22))
        let standard = try idealGasVolumeL(pressureAtm: 1, moles: experimental, kelvin: try celsiusToKelvin(0))
        #expect(abs(try value(result, "main", "mgMoles") - theoretical) < 1e-12)
        #expect(abs(try value(result, "main", "dryPressure") - dry) < 1e-9)
        #expect(abs(try value(result, "main", "h2Moles") - experimental) < 1e-12)
        #expect(abs(try value(result, "main", "molarVolume") - (try molarVolume(volumeL: standard, moles: theoretical))) < 1e-9)
        #expect(abs(try value(result, "main", "moleDifference") - 100 * (experimental - theoretical) / theoretical) < 1e-9)
        let withoutSource = try AnalysisFixtures.records([("main", "pressure", ["760"])], for: template)
        let vapor = try AnalysisFixtures.records([("main", "vaporPressure", ["19.8"])], for: template)
        vapor.forEach { $0.referenceSource = nil }
        let missing = try AnalysisFixtures.result(template, withoutSource + vapor)
        #expect(missing.calculated[.init(group: "main", key: "dryPressure", trial: 1)] == nil)
    }

    @Test func newWeeksExportTabTextAndHTML() throws {
        for week in 9...13 {
            let template = try AnalysisFixtures.template(week)
            let empty = try AnalysisFixtures.result(template, [])
            for (index, spec) in template.tables.enumerated() {
                let table = empty.reportTable(spec, number: index + 1, combinedStats: false)
                #expect(table.plainText.hasPrefix("표 \(index + 1). \(spec.title)") && table.plainText.contains("\t"))
                #expect(table.html.contains("<table") && !table.rows.isEmpty)
            }
        }
    }

    @Test func simulatedAndBenchRecordsStayOutOfAnalysis() throws {
        let container = try ModelContainer(for: MeasurementSession.self, ExperimentProgress.self, SimulationRun.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let template = try AnalysisFixtures.template(10)
        let projectID = UUID().uuidString
        let analysis = try MeasurementSession.capturing(title: "분석 세션", template: template, content: nil)
        analysis.projectID = projectID
        let bench = MeasurementSession(week: 10, title: "실험대")
        bench.projectID = projectID
        bench.templateVersion = KHPBenchRecords.sessionVersion
        let simulated = Measurement(quantityKey: "coldMass", trial: 1, value: 99, unit: "g", kind: .simulated)
        simulated.groupKey = "calibration"
        simulated.rawText = "99.9"
        simulated.session = bench
        context.insert(analysis); context.insert(bench); context.insert(simulated)
        try context.save()

        let benchVersion = KHPBenchRecords.sessionVersion, week = 10, id: String? = projectID
        let listed = try context.fetch(FetchDescriptor<MeasurementSession>(predicate: #Predicate {
            $0.week == week && $0.projectID == id && ($0.templateVersion == nil || $0.templateVersion != benchVersion)
        }))
        #expect(listed.map(\.title) == ["분석 세션"])
        let result = try AnalysisFixtures.result(template, [simulated])
        #expect(result.readings.isEmpty)
        #expect(!result.reportTable(template.tables[0], number: 1, combinedStats: false).plainText.contains("99.9"))
    }
}
