import Foundation
import Testing
#if os(macOS)
import AppKit
#else
import UIKit
#endif
@testable import LabSimulator

@Suite("번들 JSON 카탈로그")
struct CatalogTests {
    private let bundle = Bundle(for: CatalogBundleAnchor.self)

    private func reagents() throws -> ReagentCatalog { try CatalogLoader.reagents(in: bundle) }
    private func reagent(_ id: String) throws -> Reagent {
        try #require(try reagents().reagents.first { $0.id == id })
    }

    @Test func reagentsDecode() throws {
        let c = try reagents()
        #expect(c.schemaVersion == 1)
        #expect(c.reagents.count == 15)
        #expect(Set(c.reagents.map(\.id)).count == 15)
        #expect(c.products.count == 1)
    }

    @Test func cabinetFiltersKeepCatalogOrder() throws {
        let catalog = try reagents().reagents
        for query in ["KHP", "KHC8H4O4", "KHC₈H₄O₄"] {
            #expect(ReagentList.filtered(catalog, search: query, confirmationOnly: true).map(\.id) == ["khp"])
        }
        #expect(ReagentList.filtered(catalog, search: "", confirmationOnly: false).map(\.id) == catalog.map(\.id))
        #expect(ReagentList.filtered(catalog, search: "페놀프탈레인", confirmationOnly: true).isEmpty)
        let equipment = EquipmentCabinet.filtered(search: "25ml")
        #expect(equipment.map(\.title) == ["적정대"])
        #expect(equipment.flatMap(\.items).map(\.id) == ["Burette"])
        #expect(EquipmentCabinet.filtered(search: "zzz-no-matches").isEmpty)
    }

    @Test func cabinetRoomsCoverEveryReagentExactlyOnce() throws {
        let catalog = try reagents().reagents
        let rooms = ReagentCabinetRoom.allCases.filter { $0 != .all }
        #expect(catalog.allSatisfy { reagent in rooms.count { $0.contains(reagent) } == 1 })
        #expect(catalog.filter(ReagentCabinetRoom.all.contains).map(\.id) == catalog.map(\.id))
        #expect(catalog.filter(ReagentCabinetRoom.redox.contains).map(\.id) ==
                ["kmno4", "sodium-oxalate", "hydrogen-peroxide"])
    }

    @Test func cabinetImagesCoverBothCatalogs() throws {
        let reagents = try reagents().reagents
        let equipment = EquipmentItem.catalog.flatMap(\.items).map(\.id)
        #expect(equipment.count == 33)
        #expect(Set(equipment).count == equipment.count)

        let bottles = Dictionary(grouping: reagents, by: ReagentList.bottleImageName(for:))
        #expect(bottles.mapValues { Set($0.map(\.id)) } == [
            "CabinetBottlePeroxide": ["hydrogen-peroxide"],
            "CabinetBottleAmber": ["kmno4"],
            "CabinetBottleOxalate": ["sodium-oxalate"],
            "CabinetBottleMethylOrange": ["methyl-orange"],
            "CabinetBottleAceticAcid": ["acetic-acid"],
            "CabinetBottleSodiumHydroxide": ["naoh"],
            "CabinetBottleSodiumAcetate": ["sodium-acetate"],
            "CabinetBottlePhenolphthalein": ["phenolphthalein"],
            "CabinetBottleGeneral": ["water", "calcium-chloride", "sodium-carbonate", "khp",
                                    "hcl", "universal-indicator", "sulfuric-acid"],
        ])

        for name in Set(equipment).union(bottles.keys) {
            #if os(macOS)
            #expect(bundle.image(forResource: name) != nil, "\(name)")
            #else
            #expect(UIImage(named: name, in: bundle, compatibleWith: nil) != nil, "\(name)")
            #endif
        }
    }

    @Test func experimentsDecode() throws {
        let e = try CatalogLoader.experiments(in: bundle).experiments
        #expect(e.map(\.week) == Array(2...13))
        #expect(e.allSatisfy { $0.date == nil })
        #expect(e.filter { $0.week >= 8 }.allSatisfy { $0.reagentIds.isEmpty })
    }

    @Test func nilValueRequiresConfirmation() throws {
        let c = try reagents()
        var all: [SourcedValue] = c.products.map(\.molarMass)
        for r in c.reagents {
            all += [r.molarMass, r.purity, r.pKa].compactMap { $0 }
            all += Array(r.properties.values)
        }
        #expect(!all.isEmpty)
        #expect(all.allSatisfy { $0.value != nil || $0.needsConfirmation })
        #expect(all.allSatisfy { !$0.sourceDetail.isEmpty && $0.source != .chemicals })
    }

    @Test func reagentIdsResolve() throws {
        let ids = Set(try reagents().reagents.map(\.id))
        for e in try CatalogLoader.experiments(in: bundle).experiments {
            #expect(e.reagentIds.allSatisfy(ids.contains), "\(e.week)주차")
        }
    }

    @Test func aceticAcidPKa() throws {
        let p = try #require(try reagent("acetic-acid").pKa)
        #expect(p.value == 4.76)
        #expect(p.source == .literature)
        #expect(!p.needsConfirmation)
    }

    @Test func methylOrangeIndicator() throws {
        let i = try #require(try reagent("methyl-orange").indicator)
        #expect(i.rangeLow == 3.1 && i.rangeHigh == 4.4)
        #expect(i.source == .literature)
        #expect(i.colorSource == .literature)
        #expect(i.colorSourceDetail?.contains("적색") == true)
        #expect(!i.needsConfirmation)
    }

    @Test func methylOrangeMolarMassUsesSodiumSalt() throws {
        let reagent = try reagent("methyl-orange")
        let mass = try #require(reagent.molarMass)
        #expect(reagent.cas == "547-58-0")
        #expect(mass.value == 327.33)
        #expect(mass.alternatives.contains { $0.source == .chemicals && abs($0.value - 327.33) < 0.05 })
        #expect(!mass.needsConfirmation)
    }

    @Test func bottleSpecificValuesAreAppDefaults() throws {
        for id in ["calcium-chloride", "sodium-carbonate", "khp"] {
            let purity = try #require(try reagent(id).purity)
            #expect(purity.source == .appDefault)
            #expect(!purity.needsConfirmation)
        }
        for id in ["phenolphthalein", "methyl-orange"] {
            let concentration = try #require(try reagent(id).properties["solutionPercent"])
            #expect(concentration.source == .appDefault)
            #expect(!concentration.needsConfirmation)
        }
        #expect(try #require(try reagent("acetic-acid").purity).needsConfirmation)
        #expect(try #require(try reagent("hydrogen-peroxide").properties["concentration"]).needsConfirmation)
    }

    @Test func weekSevenValuesUseGeneralSources() throws {
        let literature = [
            try #require(try reagent("sodium-oxalate").molarMass),
            try #require(try reagent("hydrogen-peroxide").molarMass),
            try #require(try reagent("kmno4").properties["permanganateToReductantRatio"]),
        ]
        let appDefault = try #require(try reagent("sulfuric-acid").properties["concentration"])
        #expect(literature.compactMap(\.value) == [134.00, 34.01, 0.4])
        #expect(literature.allSatisfy { $0.source == .literature && !$0.needsConfirmation })
        #expect(appDefault.value == 3 && appDefault.source == .appDefault && !appDefault.needsConfirmation)
        #expect(appDefault.sourceDetail.contains("시약 라벨을 확인하세요"))
    }

    @Test func catalogTextHasNoClassMaterialReferences() throws {
        let markers = ["보고서", "유인물", "시약표", "추출본", "교수", "칠판", "사진 0", "실험실 비치", "주차", "강의", "수업", "Week", "경인과학"]
        var texts: [String] = []
        func collect(_ v: SourcedValue?) { if let v { texts.append(v.sourceDetail) } }
        for r in try reagents().reagents {
            texts.append(r.notes)
            texts += r.usages.map(\.description)
            collect(r.molarMass); collect(r.purity); collect(r.pKa)
            r.properties.values.forEach { collect($0) }
            if let c = r.indicator?.colorSourceDetail { texts.append(c) }
        }
        for p in try reagents().products { collect(p.molarMass) }
        for e in try CatalogLoader.experiments(in: bundle).experiments { texts += [e.title, e.subtitle ?? "", e.lectureTitle] }
        for text in texts { #expect(!markers.contains { text.contains($0) }, "\(text)") }
        for t in try AnalysisTemplateCatalog.load(in: AnalysisFixtures.bundle).templates {
            for text in [t.basis] + t.constants.map(\.basis) { #expect(!markers.contains { text.contains($0) }, "\(text)") }
        }
    }
}
