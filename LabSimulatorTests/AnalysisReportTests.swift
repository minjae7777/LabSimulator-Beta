import ChemCore
import Foundation
import SwiftData
import SwiftUI
import Testing
import XCTest
#if os(macOS)
import AppKit
#else
import UIKit
#endif
@testable import LabSimulator

enum AnalysisFixtures {
    static let bundle = Bundle(for: CatalogBundleAnchor.self)

    static func template(_ week: Int) throws -> AnalysisTemplate {
        try #require(AnalysisTemplateCatalog.load(in: bundle).templates.first { $0.week == week })
    }

    static func records(_ rows: [(String, String, [String])], for template: AnalysisTemplate) throws -> [LabSimulator.Measurement] {
        let session = MeasurementSession(week: template.week, title: "검증")
        return try rows.flatMap { group, key, values in
            let field = try #require(template.inputs.first { $0.key == key && $0.group == group })
            return try values.enumerated().map { index, raw in
                let record = try LabSimulator.Measurement.userEntered(quantityKey: key, trial: index + 1,
                    value: AnalysisTemplate.Input.number(raw) ?? 0, unit: field.unit.isEmpty ? "—" : field.unit, in: session)
                record.groupKey = group
                record.rawText = raw
                record.valueType = field.valueType.rawValue
                if field.valueType == .reference { record.referenceSource = "예시 참고 자료" }
                return record
            }
        }
    }

    static func result(_ template: AnalysisTemplate, _ records: [LabSimulator.Measurement]) throws -> AnalysisResult {
        AnalysisResult(template: template, records: records, catalog: try CatalogLoader.reagents(in: bundle))
    }

    static func week4() throws -> (AnalysisTemplate, [LabSimulator.Measurement]) {
        let template = try template(4)
        // Synthetic values for a reproducible example.
        let records = try records([
            ("main", "khpMass", ["0.5", "0.5", "0.5"]),
            ("main", "waterVolume", ["50", "50", "50"]),
            ("main", "naohVolume", ["20", "25", "30"]),
            ("prep", "naohMass", ["0.4"]),
            ("prep", "naohPrepVolume", ["100"]),
        ], for: template)
        return (template, records)
    }
}

struct AnalysisReportTests {
    @Test func templateCatalogResolvesReferencesAndFormulaInputs() throws {
        let bundle = AnalysisFixtures.bundle
        let catalog = try AnalysisTemplateCatalog.load(in: bundle)
        let reagents = try CatalogLoader.reagents(in: bundle)
        #expect(catalog.schemaVersion == 1)
        #expect(catalog.templates.map(\.week) == Array(2...13))
        for template in catalog.templates {
            let groups = Set(template.groups.map(\.key))
            let available = Set(template.inputs.map(\.id))
            let constants = Set(template.constants.map(\.key) + template.references.map(\.key))
            var preceding = available
            #expect(groups.count == template.groups.count)
            #expect(template.groups.allSatisfy { (1...8).contains($0.trials ?? template.trials) })
            #expect(template.inputs.allSatisfy { groups.contains($0.group) })
            #expect(template.references.allSatisfy { $0.resolve(in: reagents)?.value != nil })
            for rule in template.derived {
                #expect(AnalysisFormula.allCases.contains(rule.formula))
                #expect(rule.formula.inputCount == rule.inputs.count)
                #expect(groups.contains(rule.group))
                for input in rule.inputs {
                    for alternative in input.split(separator: "|").map(String.init) {
                        let key = alternative.hasPrefix("mean:") ? String(alternative.dropFirst(5)) : alternative
                        let qualified = key.contains(".") ? key : "\(rule.group).\(key)"
                        #expect(constants.contains(key) || preceding.contains(qualified), "\(template.week): \(qualified)")
                    }
                }
                #expect(preceding.insert(rule.id).inserted)
            }
            #expect(template.charts.flatMap(\.of).allSatisfy { preceding.contains($0) })
            #expect(template.statistics.allSatisfy { preceding.contains($0.id) })
        }
        let draft = try AnalysisFixtures.template(8)
        #expect(draft.status == .draft && draft.version == 2)
        #expect(draft.derived.isEmpty)
        #expect(catalog.templates.filter { $0.week >= 9 }.allSatisfy { $0.status == .draft })
    }

    @Test func week2ReportMatchesMassAndEquipmentStatistics() throws {
        let template = try AnalysisFixtures.template(2)
        let records = try AnalysisFixtures.records([
            ("setup", "temperature", ["25.0"]), ("setup", "density", ["0.99705"]),
            ("pipette", "mass", ["9.8", "9.9", "10.0", "10.1", "10.2"]),
            ("burette", "mass", ["9.9", "9.9", "10.0", "10.1", "10.1"]),
            ("flask", "mass", ["49.7", "49.9", "50.1"])
        ], for: template)
        let result = try AnalysisFixtures.result(template, records)
        let mass = result.reportTable(template.tables[0], number: 1, combinedStats: false)
        #expect(mass.rows.filter { !$0.section }.map { Array($0.cells.suffix(5)) } == [
            ["9.8", "9.9", "10.0", "10.1", "10.2"],
            ["9.9", "9.9", "10.0", "10.1", "10.1"],
            ["49.7", "49.9", "50.1", "—", "—"],
        ])
        let stats = result.reportTable(template.tables[2], number: 2, combinedStats: false)
        #expect(stats.rows.map { Array($0.cells.suffix(3)) } == [
            ["10.03", "0.16", "1.58"], ["10.03", "0.10", "1.00"], ["50.05", "0.20", "0.40"]
        ])
        #expect(stats.notes.contains { $0.contains("A급 공차 판정 · 초과") })
        #expect(result.charts.first?.categories.count == 3)
    }

    @Test func week3YieldUsesUnroundedMoles() throws {
        let template = try AnalysisFixtures.template(3)
        let records = try AnalysisFixtures.records([
            ("main", "calciumMass", ["22.0"]), ("main", "calciumPrepVolume", ["200"]),
            ("main", "carbonateMass", ["22.0"]), ("main", "carbonatePrepVolume", ["200"]),
            ("main", "calciumUsed", ["20"]), ("main", "carbonateUsed", ["40"]),
            ("main", "tare", ["0.900"]), ("main", "gross", ["2.100"]),
        ], for: template)
        let result = try AnalysisFixtures.result(template, records)
        let report = result.reportTable(template.tables[1], number: 2, combinedStats: false)
        #expect(report.rows.contains { $0.cells == ["이론적 수득량 (g)", "1.98"] })
        #expect(report.rows.contains { $0.cells == ["수득률 (%)", "60.5"] })
        #expect(report.rows.contains { $0.cells == ["한계반응물", "CaCl₂"] })
    }

    @Test func week4ExactTablesAndCalculationSteps() throws {
        let (template, records) = try AnalysisFixtures.week4()
        let result = try AnalysisFixtures.result(template, records)
        let trials = result.reportTable(template.tables[0], number: 1, combinedStats: false)
        #expect(trials.headings == ["항목", "1회", "2회", "3회"])
        #expect(trials.rows.map(\.cells) == [
            ["실험 측정값 (직접 기록)"], ["KHP 질량 (g)", "0.5", "0.5", "0.5"],
            ["KHP를 녹인 증류수 (mL)", "50", "50", "50"], ["NaOH 소비 부피 (mL)", "20", "25", "30"],
            ["계산값"], ["NaOH 농도 (M)", "0.122", "0.0979", "0.0816"]
        ])
        let stats = result.reportTable(template.tables[1], number: 2, combinedStats: false)
        #expect(stats.headings == ["평균 농도 (M)", "표준편차 (M)", "RSD (%)"])
        #expect(stats.rows.first?.cells == ["0.101", "0.021", "20.4"])
        #expect(stats.notes.contains { $0.contains("제조 농도 대비 차이 · 0.7 %") })
        let expected = """
        1) KHP의 몰수
        n(KHP) = 0.5 g ÷ 204.22 g/mol = 2.448 × 10⁻³ mol
        2) 회차별 NaOH 농도
        1회: 2.448 × 10⁻³ mol ÷ (20 mL × 10⁻³ L/mL) = 0.122 M
        2회: 2.448 × 10⁻³ mol ÷ (25 mL × 10⁻³ L/mL) = 0.0979 M
        3회: 2.448 × 10⁻³ mol ÷ (30 mL × 10⁻³ L/mL) = 0.0816 M
        3) 평균·표준편차·RSD
        평균: x̄ = (0.122 + 0.0979 + 0.0816) ÷ 3 = 0.101 M
        표준편차: s = 0.021 M
        RSD = (0.021 / 0.101) × 100 = 20.4 %
        """
        #expect(result.calculationText.hasPrefix(expected))
        #expect(result.calculationText.contains("= 0.7 % 높음"))
        #expect(result.calculationText.hasSuffix("계산은 반올림하기 전의 값으로 수행하였다."))
    }

    @Test func week6TheoreticalPHAndEstimateTags() throws {
        let template = try AnalysisFixtures.template(6)
        var rows: [(String, String, [String])] = []
        for (group, acid) in [("equal", "1"), ("acidic", "4")] {
            rows += [(group, "acidRatio", [acid]), (group, "baseRatio", ["1"]),
                     (group, "acidStock", ["0.5"]), (group, "baseStock", ["0.5"])]
        }
        rows.append(("water", "prePH", ["6.5"]))
        let result = try AnalysisFixtures.result(template, AnalysisFixtures.records(rows, for: template))
        let report = result.reportTable(template.tables[0], number: 2, combinedStats: false)
        #expect(report.rows.contains { $0.cells == ["1 : 1", "첨가 전 이론 pH", "4.76"] })
        #expect(report.rows.contains { $0.cells == ["4 : 1", "첨가 전 이론 pH", "4.16"] })
        #expect(report.rows.contains { $0.section && $0.cells == ["추정치"] })
    }

    @Test func week7StandardizationAndExcludedSample() throws {
        let template = try AnalysisFixtures.template(7)
        let records = try AnalysisFixtures.records([
            ("standard", "oxalateMass", ["0.17", "0.17", "0.17"]),
            ("standard", "cylinder", ["20.0", "20.0", "20.0"]),
            ("standard", "dropper", ["5.6", "5.9", "5.7"]),
            ("sample", "dilution", ["100", "100", "100"]),
            ("sample", "sampleVolume", ["10.00", "10.00", "10.00"]),
            ("sample", "cylinder", ["15.0", "15.0", "15.0"]),
            ("sample", "dropper", ["1.2", "0.8", "1.6"]),
            ("sample", "include", ["포함", "제외", "포함"]),
        ], for: template)
        let result = try AnalysisFixtures.result(template, records)
        let report = result.reportTable(template.tables[1], number: 5, combinedStats: true)
        #expect(report.rows.first?.cells.suffix(2) == ["0.01972 ± 0.00012 M", "0.59"])
        #expect(report.notes.contains { $0.contains("라벨값 대비 차이 · −1.4 %") })
        #expect(result.calculationText.contains("= 1.4 % 낮음"))
        #expect(result.points(of: "verdict", group: "standard").map(\.number.text) == ["초과", "초과", "이내"])
        #expect(result.points(of: "peroxideConc", group: "sample").map(\.excluded) == [false, true, false])
        #expect(result.statistic(.mean, of: "peroxideConc", group: "sample")?.text == "8.09")
        #expect(result.statistic(.mean, of: "peroxidePercent", group: "sample")?.text == "27.5")
        #expect(!result.confirmationNotes.isEmpty)
        #expect(report.html.contains("확인 필요"))
    }

    @Test func changesRecomputeAndRawTextRemains() throws {
        let (template, records) = try AnalysisFixtures.week4()
        let record = try #require(records.first { $0.quantityKey == "naohVolume" && $0.trial == 1 })
        record.rawText = "21.00"
        let simulated = LabSimulator.Measurement(quantityKey: "khpMass", trial: 1, value: 9, unit: "g", kind: .simulated)
        simulated.groupKey = "main"
        simulated.rawText = "9.99999"
        let original = try AnalysisFixtures.result(template, records + [simulated])
        let table = original.reportTable(template.tables[0], number: 1, combinedStats: false)
        #expect(table.html.contains(">21.00<"))
        #expect(table.plainText.contains("21.00\t25\t30"))
        #expect(!table.html.contains("9.99999"))
        #expect(AnalysisTemplate.Input.number("2e1") == nil)
        #expect(template.inputs.first { $0.key == "khpMass" }?.matchesPrecision("0.50") == false)
        record.rawText = "20"
        let edited = try AnalysisFixtures.result(template, records)
        #expect(edited.statistic(.mean, of: "naohConc", group: "main")?.text != original.statistic(.mean, of: "naohConc", group: "main")?.text)
        #expect(edited.reportTable(template.tables[0], number: 1, combinedStats: false).plainText.contains("20\t25\t30"))
    }

    @Test func clipboardReceivesThreeFormats() throws {
        let (template, records) = try AnalysisFixtures.week4()
        let result = try AnalysisFixtures.result(template, records)
        let table = result.reportTable(template.tables[0], number: 1, combinedStats: false)
        #if os(macOS)
        let pasteboard = NSPasteboard.withUniqueName()
        #expect(AnalysisTransfer.copy(table, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == table.plainText)
        #expect(pasteboard.data(forType: .html) == Data(table.html.utf8))
        let rtf = try #require(pasteboard.data(forType: .rtf))
        let decoded = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                             documentAttributes: nil)
        #expect(decoded.string.contains("KHP 질량 (g)"))
        #else
        let name = UIPasteboard.Name(rawValue: "com.example.labsim.analysis-test")
        let pasteboard = try #require(UIPasteboard(name: name, create: true))
        defer { UIPasteboard.remove(withName: name) }
        #expect(AnalysisTransfer.copy(table, to: pasteboard))
        #expect(pasteboard.data(forPasteboardType: "public.html") == Data(table.html.utf8))
        #expect(pasteboard.data(forPasteboardType: "public.rtf") == table.rtf)
        #expect(pasteboard.value(forPasteboardType: "public.utf8-plain-text") as? String == table.plainText)
        #endif
    }
}

nonisolated final class AnalysisExportArtifactTests: XCTestCase {
    @MainActor
    func testReportPNGAndHTML() throws {
        let (template, records) = try AnalysisFixtures.week4()
        let result = try AnalysisFixtures.result(template, records)
        let table = result.reportTable(template.tables[0], number: 1, combinedStats: false)
        let chart = try XCTUnwrap(result.charts.first { $0.id == "main.naohConc" })
        let tableImage = try XCTUnwrap(AnalysisTransfer.png(AnalysisTableView(report: table, export: true)))
        let chartImage = try XCTUnwrap(AnalysisTransfer.png(AnalysisChartView(model: chart, caption: 1, showBaseline: true)))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (filename, data) in [("표 1.png", tableImage.data), ("그림 1.png", chartImage.data)] {
            let path = directory.appending(path: filename)
            try data.write(to: path, options: .atomic)
            let reopened = try Data(contentsOf: path)
            XCTAssertEqual(data, reopened)
            #if os(macOS)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: reopened))
            XCTAssertEqual(bitmap.pixelsWide, Int(DS.Layout.analysisExportWidth) * 2)
            XCTAssertGreaterThan(bitmap.pixelsHigh, 0)
            #else
            let image = try XCTUnwrap(UIImage(data: reopened)?.cgImage)
            XCTAssertEqual(image.width, Int(DS.Layout.analysisExportWidth) * 2)
            XCTAssertGreaterThan(image.height, 0)
            #endif
        }
        attach(Data(table.html.utf8), name: "word-paste-sample", type: "public.html")
        attach(tableImage.data, name: "export-table", type: "public.png")
        attach(chartImage.data, name: "export-chart", type: "public.png")
    }

    @MainActor private func attach(_ data: Data, name: String, type: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: type)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
