// ChemCore 진입점.
//
// 원칙 (작업 지시서 4.1):
// - UI와 완전히 분리된 순수 함수만 둡니다.
// - 내부 계산은 Double 전체 정밀도로 하고, 반올림은 표시 단계에서만 합니다.
// - 표준편차는 표본표준편차(n − 1)입니다.
// - 내부 단위: 부피 mL, 농도 mol/L, 온도 입력 ℃ (계산 시 K로 변환).
//
// Phase 1에서 통계, 단위 변환, 화학식 표기, 화학양론, 산-염기 평형 solver가 추가됩니다.

/// 패키지 메타데이터.
public enum ChemCore {
    /// 엔진 버전. 계산 모델이 바뀌면 올려서 저장된 시뮬레이션 결과와 구분합니다.
    public static let engineVersion = "0.1.0"
}

/// 계산 함수 공통 오류.
public enum ChemCoreError: Error, Equatable {
    /// 음수, NaN, inf, 0 나눗셈, 빈 배열 등 잘못된 입력.
    case invalidInput(String)
    /// 입력은 유효하나 solver 탐색 구간에서 해를 찾지 못함.
    case noSolution
}
