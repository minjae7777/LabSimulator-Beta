// LabBenchBuilders.swift
// 9~13주차 정의가 함께 쓰는 작성 도우미. 8주차 정의(LabBenchEquilibrium)의 private 도우미와 같은 모양입니다.

import ChemCore
import Foundation

struct LabBenchRows {
    private(set) var rows: [LabBenchObservation] = []

    /// 9~13주차의 관찰은 모두 교육용 추정 모델의 표시입니다. 문헌값만으로 정해지는 표는 estimated: false로 둡니다.
    mutating func add(_ id: String, _ title: String, _ text: String, computed: Bool = false, estimated: Bool = true) {
        rows.append(.init(id: id, title: title, text: text, estimated: estimated, computed: computed))
    }
}

extension LabBenchDefinition {
    static func benchItem(_ id: String, _ name: String, _ kind: BenchItem.Kind, _ thumbnail: LabBenchItem.Thumbnail,
                          _ source: SourceKind, detail: String? = nil) -> LabBenchItem {
        .init(id: id, name: name, kind: kind, thumbnail: thumbnail, source: source, detail: detail)
    }

    static func benchJudge(_ id: String, _ title: String, options: [String], reference: String? = nil) -> LabBenchStep {
        .init(id: id, title: title, detail: "관찰한 결과를 바탕으로 직접 판정합니다. 참고값이 있으면 기록 창에 나란히 표시됩니다.",
              control: .choice(.init(key: id, label: "판정", options: options)), reference: reference)
    }

    static func benchQuantity(_ key: String, _ label: String, _ unit: String, _ range: ClosedRange<Double>,
                              step: Double, _ value: Double, coarse: Double? = nil,
                              previews: Bool = false) -> LabBenchStep.Control {
        .quantity(.init(key: key, label: label, unit: unit, range: range, step: step, defaultValue: value,
                        coarseStep: coarse, previews: previews))
    }

    /// 계기 표시를 읽어 기록하는 단계(10·13주차). 기본값은 표시값과 다르게 두어 읽지 않고 누르면 거부됩니다.
    static func benchReading(_ key: String, _ label: String, _ unit: String, _ range: ClosedRange<Double>, step: Double = 0.1, start: Double,
                             coarse: Double = 1, resolution: Double = 0.1, shown: @escaping (LabBenchState) -> Double?) -> LabBenchStep.Control {
        .quantity(.init(key: key, label: label, unit: unit, range: range, step: step, defaultValue: start, coarseStep: coarse, tidy: true,
                        reading: shown, resolution: resolution))
    }

    /// 2·3·5·6·7주차가 읽는 시약 카탈로그(reagents.json). 앱 번들과 테스트 번들 모두 같은 번들에서 읽습니다.
    static let reagentCatalog = try? CatalogLoader.reagents(in: Bundle(for: CatalogBundleAnchor.self))

    static func catalogReagent(_ id: String) -> Reagent? { reagentCatalog?.reagents.first { $0.id == id } }

    /// 표시용 지시약 색(IndicatorColor, 불투명도 포함)을 용기 색으로 바꿉니다. 투명하면 거의 무색인 물 색에 가깝습니다.
    static func vesselColor(_ color: IndicatorColor) -> LabBenchColor {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return LabBenchColor(236, 240, 240).mixed(with: .init(byte(color.red), byte(color.green), byte(color.blue)), color.opacity)
    }

    /// 무색에 가까운 용액도 3D 용기 안에서 알아볼 수 있도록 옅은 청색(구형 실험대의 무색 용액 색) 위에 겹쳐 그립니다.
    /// 불투명한 색은 그대로이고, 색 이름은 글자("무색")로 따로 전합니다.
    static func visibleLiquid(_ color: IndicatorColor, base: IndicatorColor = BenchLook.colorless) -> IndicatorColor {
        let alpha = color.opacity + base.opacity * (1 - color.opacity)
        guard alpha > 0 else { return base }
        func mix(_ a: Double, _ b: Double) -> Double { (a * color.opacity + b * base.opacity * (1 - color.opacity)) / alpha }
        return IndicatorColor(red: mix(color.red, base.red), green: mix(color.green, base.green), blue: mix(color.blue, base.blue), opacity: max(alpha, 0.3))
    }

    /// 표시 단계의 고정 소수 자릿수 문자열(음수는 U+2212). 내부 계산은 반올림하지 않습니다.
    static func fixed(_ value: Double, _ decimals: Int) -> String { (try? formatFixed(value, decimals: decimals)) ?? "—" }

    /// 계측기 분해능(예: 0.1)으로 판독값을 만듭니다.
    static func reading(_ value: Double, resolution: Double) -> Double { (value / resolution).rounded() * resolution }
}
