// BenchConstants.swift
// 디자인 번들 data/bench3d.json · lab-items.json · experiment-week4.json의 값을 옮긴 상수.

import SwiftUI
import simd

struct BenchItem: Identifiable {
    enum Kind: String { case equipment = "기구", reagent = "시약" }
    struct Hazard { let danger: Bool; let text: String }
    struct Place {
        let label: String
        let target: SIMD2<Float>, shelf: SIMD2<Float>
        let footprint: Float, height: Float
        let labelOffset: SIMD3<Float>
    }

    let id: String
    let name: String
    let kind: Kind
    let spec: String
    let use: String
    var facts: [(String, String)] = []
    var note: String?
    var hazard: Hazard?
    /// nil이면 이번 실험에서 쓰지 않는 항목입니다.
    var place: Place?

    static let all: [BenchItem] = [
        .init(id: "burette", name: "뷰렛", kind: .equipment, spec: "50 mL · Class A", use: "적정액 부피 측정",
              facts: [("최소 눈금", "0.1 mL"), ("판독 정밀도", "0.01 mL (눈대중 1자리)"),
                      ("한 방울", "약 0.05 mL"), ("허용 오차", "± 0.05 mL")],
              note: "눈높이를 액면에 맞추고 메니스커스 아래쪽을 읽습니다. 꼭지 아래 기포를 먼저 빼 주세요.",
              place: .init(label: "뷰렛 50 mL", target: [0, -0.12], shelf: [-0.98, -0.42],
                           footprint: 0.19, height: 1.05, labelOffset: [0.05, 1.12, 0])),
        .init(id: "flask", name: "삼각 플라스크", kind: .equipment, spec: "250 mL", use: "KHP 용해와 적정",
              note: "적정 중 계속 흔들어 섞습니다. 옅은 분홍이 30초 남으면 종말점입니다.",
              place: .init(label: "삼각 플라스크", target: [0.05, -0.12], shelf: [-0.62, 0.42],
                           footprint: 0.09, height: 0.2, labelOffset: [0.19, 0.12, 0.06])),
        .init(id: "balance", name: "분석 저울", kind: .equipment, spec: "최대 220 g", use: "KHP 질량 측정",
              facts: [("판독 정밀도", "0.0001 g")], note: "문을 닫고 값이 안정된 뒤 기록합니다.",
              place: .init(label: "분석 저울", target: [-0.74, -0.06], shelf: [0.86, 0.34],
                           footprint: 0.18, height: 0.07, labelOffset: [0, 0.15, 0])),
        .init(id: "beaker", name: "비커", kind: .equipment, spec: "100 mL", use: "헹굼 폐액 받기",
              place: .init(label: "폐액 비커", target: [0.4, 0.14], shelf: [0.38, 0.44],
                           footprint: 0.06, height: 0.1, labelOffset: [0, 0.16, 0])),
        .init(id: "wash", name: "세척병", kind: .equipment, spec: "500 mL · 증류수", use: "벽면 세척, 용해",
              place: .init(label: "세척병", target: [-0.34, 0.18], shelf: [0.58, 0.44],
                           footprint: 0.05, height: 0.2, labelOffset: [0, 0.23, 0])),
        .init(id: "pipette", name: "부피 피펫", kind: .equipment, spec: "25 mL", use: "이번 실험에서 쓰지 않음"),
        .init(id: "khp", name: "프탈산수소칼륨 (KHP)", kind: .reagent, spec: "C₈H₅KO₄ · 204.22 g/mol",
              use: "1차 표준물질", facts: [("순도", "99.95 % 이상"), ("전처리", "110 °C 2시간 건조")],
              hazard: .init(danger: false, text: "눈에 들어가면 자극합니다. 보안경을 씁니다."),
              place: .init(label: "KHP", target: [-0.46, -0.32], shelf: [-0.3, 0.44],
                           footprint: 0.055, height: 0.1, labelOffset: [0, 0.15, 0])),
        .init(id: "naoh", name: "수산화나트륨 용액", kind: .reagent, spec: "약 0.1 M", use: "적정액 (표준화 대상)",
              facts: [("표준화 이유", "공기 중 CO₂를 흡수해 농도가 변합니다")],
              hazard: .init(danger: true, text: "피부와 눈에 화학적 화상. 보안경·장갑 필수. 묻으면 15분 이상 물로 씻습니다."),
              place: .init(label: "NaOH 0.1 M", target: [0.44, -0.36], shelf: [-0.06, 0.44],
                           footprint: 0.06, height: 0.21, labelOffset: [0, 0.25, 0])),
        .init(id: "ind", name: "페놀프탈레인 지시약", kind: .reagent, spec: "0.1 % 에탄올 용액", use: "종말점 확인",
              facts: [("변색 범위", "pH 8.2–10, 무색 → 분홍")],
              hazard: .init(danger: false, text: "인화성 액체. 화기 근처에 두지 않습니다."),
              place: .init(label: "페놀프탈레인", target: [0.62, -0.12], shelf: [0.16, 0.44],
                           footprint: 0.032, height: 0.11, labelOffset: [0, 0.14, 0])),
        .init(id: "hcl", name: "염산", kind: .reagent, spec: "0.1 M", use: "이번 실험에서 쓰지 않음",
              hazard: .init(danger: true, text: "부식성. 환기된 곳에서 다룹니다.")),
    ]

    static let placed = all.filter { $0.place != nil }
    static func find(_ id: String?) -> BenchItem? { all.first { $0.id == id } }

    static let steps = ["뷰렛을 NaOH로 헹굼", "NaOH 채우고 기포 제거", "초기 눈금 읽기", "24 mL 근처까지 빠르게 적가",
                        "한 방울씩, 30초 색 유지 확인", "종말 눈금 읽기", "회차 기록"]
}

/// 실험대 디자인 토큰. 실험대 화면은 라이트 기준입니다.
enum BenchTone {
    static let accent = Color(red: 0, green: 117 / 255, blue: 222 / 255)
    static let accentPressed = Color(red: 0, green: 91 / 255, blue: 171 / 255)
    static let selected = Color(red: 242 / 255, green: 249 / 255, blue: 255 / 255)
    static let text = Color.black.opacity(0.95)
    static let muted = Color(red: 97 / 255, green: 93 / 255, blue: 89 / 255)
    static let disabled = Color(red: 163 / 255, green: 158 / 255, blue: 152 / 255)
    static let app = Color(red: 246 / 255, green: 245 / 255, blue: 244 / 255)
    static let bench = Color(red: 251 / 255, green: 251 / 255, blue: 250 / 255)
    static let line = Color.black.opacity(0.1)
    static let warning = Color(red: 221 / 255, green: 91 / 255, blue: 0)
    static let danger = Color(red: 214 / 255, green: 47 / 255, blue: 40 / 255)
}

extension View {
    /// 실험대 글꼴: 시스템(SF Pro · Apple SD Gothic Neo), 숫자 폭 고정. 큰 글자 설정을 따라 커집니다.
    func benchFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(BenchFont(size: size, weight: weight))
    }
}

private struct BenchFont: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: weight)).monospacedDigit()
    }
}

extension EnvironmentValues {
    /// iPad 가로처럼 손가락으로 누르는 배치. 버튼·탭의 글자와 세로 여백을 키웁니다.
    @Entry var benchTouch = false
}

#if DEBUG
/// 디자인 번들 data/scenarios.json. 격리 컨테이너에서만 씁니다.
enum BenchScenario: String, CaseIterable {
    case normal, limit, missing

    var label: String {
        switch self {
        case .normal: "정상 진행"
        case .limit: "뷰렛 한도 도달"
        case .missing: "측정값 누락"
        }
    }

    var readingCS: Int { self == .limit ? 4998 : 2500 }
    /// 시안의 종말점(25.05 − 0.20, 50.95 − 26.10)을 누적 소비 부피로 옮긴 값.
    var endpointAddedCS: Int { 2485 }
    var simulatedInitial: String { self == .limit ? "26.10" : "0.20" }

    var measured: [[KHPBenchTrial.Field: String]] {
        [[.mass: "0.5004", .initial: "0.50", .final: "25.30"],
         self == .missing ? [.initial: "0.35", .final: "25.00"] : [.mass: "0.4987", .initial: "0.35", .final: "25.00"],
         [.mass: "0.5021", .initial: self == .limit ? "26.10" : "0.20"]]
    }
}
#endif
