// Glass.swift
// Liquid Glass 사용 규칙 (작업 지시서 3장):
// 툴바, 사이드바, 플로팅 패널(오차 원인 패널, 단계 진행 바, iPhone 입력 시트)에만 씁니다.
// 데이터 표와 그래프 배경에는 쓰지 않습니다.

import SwiftUI

extension View {
    /// 크롬 영역용 유리 재질. 디자인 시스템의 거의 직각인 모서리(4 pt)를 따릅니다.
    func dsGlass(cornerRadius: CGFloat = DS.Radius.lg) -> some View {
        glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
    }
}
