import ChemCore
import Foundation

/// 모의 KHP 표준화 한 회차. 눈금 단위는 0.01 mL이고 표는 회차 간 공유합니다.
nonisolated struct TitrationRun {
    // App/Simulator/SimulationScenario.swift:18,94 — 표준화 조건과 예시 KHP 질량.
    static let massG = 0.5, waterML = 50.0, titrantM = 0.100
    // App/Bench/BenchLogic.swift:20,37–38,135 및 App/Equipment/EquipmentCabinet.swift:28 (25 mL 기구).
    static let dropCS = 5, fastCS = 50, capacityCS = 2500
    static let endpointPH = 8.2

    struct Curve {
        let pH: [Double]
        let endpointCS: Int

        init() throws {
            let table = try (0...capacityCS).map {
                try khpPH(massG: massG, titrantM: titrantM, volumeML: Double($0) / 100, waterML: waterML)
            }
            // App/Bench/BenchLogic.swift:136–152. 저장된 표에서 기준 pH 이상인 첫 눈금을 찾습니다.
            guard let last = table.last, last >= endpointPH else { throw ChemCoreError.noSolution }
            var low = 0, high = capacityCS
            while low < high {
                let mid = (low + high) / 2
                if table[mid] < endpointPH { low = mid + 1 } else { high = mid }
            }
            pH = table
            endpointCS = low
        }
    }

    static let standardCurve = Result { try Curve() }
    let curve: Curve
    private(set) var initialCS: Int?
    private(set) var readingCS = 0
    private(set) var resultM: Double?

    var volumeML: Double { Double(readingCS) / 100 }
    var pH: Double { curve.pH[readingCS] }
    var band: SampleBand { SampleBand(differenceCS: readingCS - curve.endpointCS) }
    var canRecord: Bool { initialCS != nil && readingCS > 0 && resultM == nil }

    mutating func fill() {
        guard initialCS == nil else { return }
        initialCS = readingCS
    }

    func canAdd(_ step: Int) -> Bool {
        initialCS != nil && resultM == nil && (step == Self.dropCS || step == Self.fastCS)
            && readingCS + step <= Self.capacityCS
    }

    mutating func add(_ step: Int) {
        if canAdd(step) { readingCS += step }
    }

    mutating func record() {
        guard canRecord, let initialCS else { return }
        let deliveredLiters = Double(readingCS - initialCS) / 100 / 1000
        resultM = Self.massG / khpMolarMass / deliveredLiters
    }
}

// App/Bench/BenchLogic.swift:169–198 — 종말점 기준 관찰색·한국어 이름·재질 RGBA.
nonisolated enum SampleBand {
    case colorless, fading, endpoint, over

    init(differenceCS d: Int) {
        self = d < -15 ? .colorless : d < 0 ? .fading : d < 10 ? .endpoint : .over
    }

    var label: String {
        switch self {
        case .colorless: "무색"
        case .fading: "흔들면 사라지는 분홍"
        case .endpoint: "옅은 분홍 (30초 유지)"
        case .over: "진한 자홍 (과적정)"
        }
    }

    var rgba: SIMD4<Float> {
        switch self {
        case .colorless: [230 / 255, 236 / 255, 240 / 255, 0.55]
        case .fading: [1, 190 / 255, 225 / 255, 0.55]
        case .endpoint: [1, 150 / 255, 205 / 255, 0.75]
        case .over: [214 / 255, 40 / 255, 140 / 255, 0.85]
        }
    }

    // App/Simulator/LabBench3D.swift:25,278–292 — 3D 유리와 뷰렛 용액 재질.
    static let glass: SIMD4<Float> = [0.85, 0.95, 1, 0.07]
    static let titrant: SIMD4<Float> = [0, 0.53, 0.69, 0.16]
}
