// SourceBadge.swift
// 값의 출처와 「확인 필요」를 보여 주는 태그. styles.css의 .tag-neutral / .tag-outline에 대응합니다.

import SwiftUI

extension SourceKind {
    /// 화면에 보이는 출처 이름. chemicals는 선택값으로 쓰지 않으므로 배지가 없습니다.
    var badgeTitle: String? {
        switch self {
        case .handout: "실험 안내"
        case .lecture: "참고 자료"
        case .classInstruction: "지정값"
        case .reagentLabel: "라벨"
        case .reportStated: "예시 기록"
        case .literature: "문헌"
        case .assumption: "가정"
        case .appDefault: "앱 기본값"
        case .chemicals: nil
        }
    }
}

struct SourceBadge: View {
    let source: SourceKind
    let needsConfirmation: Bool

    var body: some View {
        HStack(spacing: DS.Space.s1) {
            if let title = source.badgeTitle {
                Text(title)
                    .dsFont(DS.TypeScale.tag)
                    .foregroundStyle(DS.Palette.neutral800)
                    .modifier(TagPadding())
                    .background(DS.Palette.neutral100, in: .rect(cornerRadius: DS.Radius.md))
            }
            if needsConfirmation {
                Text("확인 필요")
                    .dsFont(DS.TypeScale.tag)
                    .foregroundStyle(DS.Palette.accent)
                    .modifier(TagPadding())
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.md).stroke(DS.Palette.accent, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TagPadding: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, DS.Space.s2)
            .padding(.vertical, DS.Space.tagY)
    }
}

/// 실험대 값의 출처: 실측은 검정 실선, 모의는 회색 점선, ƒ 계산은 옅은 회색 배경.
enum BenchValueOrigin: String {
    case measured = "실측", simulated = "모의", computed = "ƒ 계산"
}

struct BenchOriginBadge: View {
    let origin: BenchValueOrigin

    var body: some View {
        Text(origin.rawValue)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(origin == .simulated ? BenchTone.muted : BenchTone.text)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(origin == .computed ? BenchTone.app : .clear, in: .rect(cornerRadius: 3))
            .overlay {
                if origin != .computed {
                    RoundedRectangle(cornerRadius: 3).stroke(
                        origin == .measured ? BenchTone.text : BenchTone.muted,
                        style: .init(lineWidth: 1, dash: origin == .simulated ? [3, 2] : []))
                }
            }
            .accessibilityLabel("출처 \(origin.rawValue)")
    }
}
