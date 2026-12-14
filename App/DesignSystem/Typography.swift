// Typography.swift
// 글꼴 토큰. 디자인은 모든 UI를 세리프로 씁니다 (Source Serif 4 + 한글 Noto Serif KR).
//
// - 라틴 글자는 Source Serif 4, 한글은 Core Text cascade list로 Noto Serif KR에서 가져옵니다.
//   (SwiftUI의 Font.custom만으로는 한글 대체 글꼴을 지정할 수 없어 CTFont를 직접 만듭니다.)
// - 번들 Noto Serif KR은 KS X 1001 한글 2,350자로 줄인 서브셋입니다. ⁺⁻는 3순위 Palatino, 그 밖의 글자는 시스템 글꼴로 자동 대체됩니다.
// - 이탤릭(계산값 표기)은 Source Serif 4의 진짜 이탤릭을 씁니다. 한글은 이탤릭이 없어 정자로 표시됩니다.
// - 숫자는 항상 고정폭(monospacedDigit)입니다.
// - Dynamic Type: 환경의 dynamicTypeSize에 따라 크기를 비례 조정합니다. 기기 화면 크기에 고정된
//   레이아웃(예: 시뮬레이터 실험대 라벨)은 `scales: false`로 끕니다.

import SwiftUI
import CoreText

extension DS {
    enum FontWeight: Hashable {
        case regular
        case semibold
    }

    /// 글꼴 명세. 크기는 디자인 px 값 그대로입니다 (Dynamic Type 기본 크기 기준).
    struct FontSpec: Hashable {
        var size: CGFloat
        var weight: FontWeight = .regular
        var italic: Bool = false
        /// 제목류 자간 −0.015em.
        var tightTracking: Bool = false

        func weight(_ w: FontWeight) -> FontSpec { var c = self; c.weight = w; return c }
        func italic(_ on: Bool = true) -> FontSpec { var c = self; c.italic = on; return c }
        func size(_ s: CGFloat) -> FontSpec { var c = self; c.size = s; return c }
    }

    /// styles.css의 글자 크기 단계.
    enum TypeScale {
        static let countdown = FontSpec(size: 58, weight: .semibold, tightTracking: true)
        static let h1 = FontSpec(size: 42, weight: .semibold, tightTracking: true)
        static let h2 = FontSpec(size: 32, weight: .semibold, tightTracking: true)
        static let h3 = FontSpec(size: 25, weight: .semibold, tightTracking: true)
        static let h4 = FontSpec(size: 20, weight: .semibold, tightTracking: true)
        static let h5 = FontSpec(size: 16, weight: .semibold, tightTracking: true)
        static let body = FontSpec(size: 15)
        static let cardTitle = FontSpec(size: 17, weight: .semibold)
        static let button = FontSpec(size: 14, weight: .semibold)
        static let input = FontSpec(size: 14)
        static let segment = FontSpec(size: 13)
        static let fieldLabel = FontSpec(size: 12)
        static let caption = FontSpec(size: 13)
        static let small = FontSpec(size: 12)
        static let tag = FontSpec(size: 11)
        /// 측정값 셀의 큰 숫자.
        static let readout = FontSpec(size: 27, weight: .semibold)
    }
}

// MARK: - 글꼴 등록과 생성

enum FontRegistry {
    private static var registered = false
    private static var cache: [CacheKey: CTFont] = [:]

    private struct CacheKey: Hashable {
        let spec: DS.FontSpec
        let size: CGFloat
    }

    /// 앱 번들의 .ttf를 프로세스 범위로 등록합니다. 앱 시작 시 한 번 호출합니다.
    static func registerBundledFonts() {
        guard !registered else { return }
        registered = true
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        guard !urls.isEmpty else { return }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    static func ctFont(_ spec: DS.FontSpec, size: CGFloat) -> CTFont {
        let key = CacheKey(spec: spec, size: size)
        if let hit = cache[key] { return hit }

        let latin: String = switch (spec.weight, spec.italic) {
        case (.regular, false): "SourceSerif4-Regular"
        case (.regular, true): "SourceSerif4-Italic"
        case (.semibold, false): "SourceSerif4-SemiBold"
        case (.semibold, true): "SourceSerif4-SemiBoldItalic"
        }
        let korean = spec.weight == .semibold ? "NotoSerifKR-SemiBold" : "NotoSerifKR-Regular"
        // 3순위: ⁺⁻(U+207A/207B)는 두 번들 폰트에 없어 시스템 기본 Palatino에서 가져옵니다 (iOS·macOS 기본 탑재).
        let symbols: String = switch (spec.weight, spec.italic) {
        case (.regular, false): "Palatino-Roman"
        case (.regular, true): "Palatino-Italic"
        case (.semibold, false): "Palatino-Bold"
        case (.semibold, true): "Palatino-BoldItalic"
        }

        let attributes: [CFString: Any] = [
            kCTFontNameAttribute: latin,
            kCTFontSizeAttribute: size,
            kCTFontCascadeListAttribute: [korean, symbols].map {
                CTFontDescriptorCreateWithNameAndSize($0 as CFString, size)
            },
        ]
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        cache[key] = font
        return font
    }
}

// MARK: - Dynamic Type

extension DynamicTypeSize {
    /// 본문(17 pt) 기준 시스템 Dynamic Type 비율.
    var dsScale: CGFloat {
        switch self {
        case .xSmall: 14.0 / 17
        case .small: 15.0 / 17
        case .medium: 16.0 / 17
        case .large: 1
        case .xLarge: 19.0 / 17
        case .xxLarge: 21.0 / 17
        case .xxxLarge: 23.0 / 17
        case .accessibility1: 28.0 / 17
        case .accessibility2: 33.0 / 17
        case .accessibility3: 40.0 / 17
        case .accessibility4: 47.0 / 17
        case .accessibility5: 53.0 / 17
        @unknown default: 1
        }
    }
}

private struct DSFontModifier: ViewModifier {
    let spec: DS.FontSpec
    let scales: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let size = (spec.size * (scales ? dynamicTypeSize.dsScale : 1)).rounded()
        content
            .font(Font(FontRegistry.ctFont(spec, size: size)).monospacedDigit())
            .tracking(spec.tightTracking ? size * -0.015 : 0)
    }
}

extension View {
    /// 디자인 시스템 글꼴을 적용합니다. 숫자는 항상 고정폭입니다.
    func dsFont(_ spec: DS.FontSpec, scales: Bool = true) -> some View {
        modifier(DSFontModifier(spec: spec, scales: scales))
    }
}
