// DesignTokens.swift
// 디자인 토큰의 유일한 출처입니다. 화면 코드에는 hex 값이나 임의의 수치를 쓰지 않고 여기의 이름만 씁니다.
//
// 출처: Design/project/_ds/broadsheet-…/styles.css (`:root` 변수)
//       Design/project/실험 시뮬레이터.dc.html (다크 모드 재정의 DARK 맵)
// CSS의 `color-mix(in srgb, X p%, transparent)`는 X 색의 불투명도 p로 옮겼습니다.

import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum DS {}

// MARK: - 색

extension DS {
    /// 색 역할. UI 강조색은 `accent` 하나뿐입니다.
    /// 분홍·마젠타 계열은 지시약(용액) 색 전용이므로 여기에 두지 않습니다 (ChemCore의 지시약 데이터에서 옵니다).
    enum Palette {
        // 바탕과 글자
        static let reportHeader = Color.fixed(0xD9E2F3)
        static let bg = Color.dynamic(light: 0xF3F2F2, dark: 0x1B1A19)
        static let surface = Color.dynamic(light: 0xEAE9E9, dark: 0x272524)
        static let text = Color.dynamic(light: 0x201E1D, dark: 0xECEAE9)
        /// `.text-muted` — 글자색 55 %.
        static let textMuted = Color.dynamic(light: 0x201E1D, dark: 0xECEAE9, opacity: 0.55)
        /// `.field > label` — 글자색 70 %.
        static let textLabel = Color.dynamic(light: 0x201E1D, dark: 0xECEAE9, opacity: 0.70)
        /// `--color-divider` — 글자색 16 %.
        static let divider = Color.dynamic(light: 0x201E1D, dark: 0xECEAE9, opacity: 0.16)
        /// 표 행 구분선 — 글자색 8 %.
        static let rowRule = Color.dynamic(light: 0x201E1D, dark: 0xECEAE9, opacity: 0.08)

        // 프로젝트 시작 화면의 패널과 행.
        static let workspace = Color.dynamic(light: 0xF4F6F8, dark: 0x1C1F24)
        static let workspacePanel = Color.dynamic(light: 0xFFFFFF, dark: 0x23272E)
        static let workspaceHeader = Color.dynamic(light: 0xEDF0F3, dark: 0x2C3139)
        static let workspaceStripe = Color.dynamic(light: 0xF8F9FA, dark: 0x272C33)

        // 강조색 (시안)
        static let accent = Color.dynamic(light: 0x0088B0, dark: 0x38A6CF)
        static let accent100 = Color.dynamic(light: 0xE9F8FF, dark: 0x0A303E)
        static let accent200 = Color.fixed(0xCBEEFF)
        static let accent300 = Color.fixed(0x99E0FF)
        static let accent400 = Color.fixed(0x62C5EE)
        static let accent500 = Color.fixed(0x38A6CF)
        static let accent600 = Color.fixed(0x1186AC)
        static let accent700 = Color.dynamic(light: 0x006786, dark: 0x99E0FF)
        static let accent800 = Color.dynamic(light: 0x004961, dark: 0xCBEEFF)
        static let accent900 = Color.fixed(0x0A303E)

        // 중성 회색 램프
        static let neutral100 = Color.dynamic(light: 0xF8F4F4, dark: 0x2D2B2B)
        static let neutral200 = Color.fixed(0xEAE7E7)
        static let neutral300 = Color.dynamic(light: 0xD7D3D3, dark: 0x444141)
        static let neutral400 = Color.dynamic(light: 0xBAB6B6, dark: 0x605D5D)
        static let neutral500 = Color.fixed(0x9B9797)
        static let neutral600 = Color.fixed(0x7D7979)
        static let neutral700 = Color.dynamic(light: 0x605D5D, dark: 0xBAB6B6)
        static let neutral800 = Color.dynamic(light: 0x444141, dark: 0xD7D3D3)
        static let neutral900 = Color.fixed(0x2D2B2B)

        // 상태 틴트 (CSS color-mix 값을 이름으로 고정)
        /// 선택된 사이드바 행, 현재 단계 배경 — 강조색 14 %.
        static let accentTint = Color.dynamic(light: 0x0088B0, dark: 0x38A6CF, opacity: 0.14)
        /// 뷰렛 속 NaOH 용액 — 강조색 16 %.
        static let accentFill = Color.dynamic(light: 0x0088B0, dark: 0x38A6CF, opacity: 0.16)
        /// 보조 버튼 hover — 글자색 7 %.
        static let hover = Color.dynamic(light: 0x201E1D, dark: 0xECEAE9, opacity: 0.07)
        /// 보조 버튼 pressed, 키패드 기능 키 — 글자색 12~14 %.
        static let pressed = Color.dynamic(light: 0x201E1D, dark: 0xECEAE9, opacity: 0.13)
    }
}

// MARK: - 간격 · 모서리 · 그림자

extension DS {
    /// `--space-*` (밀도 1.25× 반영값).
    enum Space {
        static let s1: CGFloat = 5
        static let s2: CGFloat = 10
        static let s3: CGFloat = 15
        static let s4: CGFloat = 20
        static let s6: CGFloat = 30
        static let s8: CGFloat = 40
        /// styles.css `.tag`의 세로 패딩.
        static let tagY: CGFloat = 3
    }

    enum Layout {
        @MainActor static var isPhone: Bool {
            #if os(iOS)
            UIDevice.current.userInterfaceIdiom == .phone
            #else
            false
            #endif
        }

        static let analysisEditorWidth: CGFloat = 660
        static let analysisInputWidth: CGFloat = 420
        static let analysisFieldLabelWidth: CGFloat = 142
        static let analysisTrialWidth: CGFloat = 96
        static let analysisResultWidth: CGFloat = 220
        static let analysisChartHeight: CGFloat = 240
        static let analysisExportWidth: CGFloat = 820
        static let analysisReportFont: CGFloat = 12
        static let simBenchHeight: CGFloat = 375
        static let simChartHeight: CGFloat = 170
        static let simTwoColumnWidth: CGFloat = 750
        static let sidebar: CGFloat = 245
        static let experimentCard: CGFloat = 210
        static let experimentCardHeight: CGFloat = 135
        static let cabinetColumn: CGFloat = 140
        static let cabinetImage: CGFloat = 120
        static let cabinetImageBottom: CGFloat = cabinetImage * 0.05
        static let minimumTarget: CGFloat = 44
    }

    /// `--radius-*`. 디자인 시스템이 거의 직각 모서리를 씁니다.
    enum Radius {
        static let sm: CGFloat = 1
        static let md: CGFloat = 2
        static let lg: CGFloat = 4
    }

    struct ShadowToken {
        let color: Color
        let radius: CGFloat
        let y: CGFloat
    }

    /// `--shadow-*`. CSS blur 값의 절반을 SwiftUI radius로 씁니다.
    enum Shadow {
        static let sm = ShadowToken(color: Color.fixed(0x2D2B2B, opacity: 0.14), radius: 1, y: 1)
        static let md = ShadowToken(color: Color.fixed(0x2D2B2B, opacity: 0.16), radius: 5, y: 3)
        static let lg = ShadowToken(color: Color.fixed(0x2D2B2B, opacity: 0.22), radius: 16, y: 12)
    }
}

extension View {
    /// 디자인 토큰 그림자를 적용합니다.
    func dsShadow(_ token: DS.ShadowToken) -> some View {
        shadow(color: token.color, radius: token.radius, x: 0, y: token.y)
    }
}

// MARK: - 색 생성 (이 파일 안에서만 hex를 다룹니다)

private extension Color {
    static func fixed(_ hex: UInt32, opacity: Double = 1) -> Color {
        Color(.sRGB,
              red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255,
              opacity: opacity)
    }

    nonisolated static func dynamic(light: UInt32, dark: UInt32, opacity: Double = 1) -> Color {
        #if canImport(UIKit)
        let l = UIColor.fromHex(light, alpha: opacity)
        let d = UIColor.fromHex(dark, alpha: opacity)
        return Color(uiColor: UIColor { @Sendable traits in
            traits.userInterfaceStyle == .dark ? d : l
        })
        #elseif canImport(AppKit)
        let l = NSColor.fromHex(light, alpha: opacity)
        let d = NSColor.fromHex(dark, alpha: opacity)
        return Color(nsColor: NSColor(name: nil) { @Sendable appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l
        })
        #endif
    }
}

#if canImport(UIKit)
private extension UIColor {
    nonisolated static func fromHex(_ hex: UInt32, alpha: Double) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }
}
#elseif canImport(AppKit)
private extension NSColor {
    nonisolated static func fromHex(_ hex: UInt32, alpha: Double) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }
}
#endif
