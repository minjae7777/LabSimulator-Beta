// PackageDigest.swift
// .labproj 컨테이너·형식 공통 기반: 오류, SHA-256, 결정적 JSON. Tools/P04/Project.swift의 ProjectIssue/digest/json에서 옮김.

import CryptoKit
import Foundation

nonisolated enum PackageIssue: LocalizedError, Equatable {
    case invalidJSON(String)
    case unsupportedVersion(Int)
    case invalidDocumentID
    case invalidMemberSet
    case hashMismatch(String)
    case invalidMember(String)
    case tooLarge(String)
    case conflict
    case alreadyExists
    case invalidLock
    case invalidContent(String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let name): "JSON을 읽을 수 없습니다: \(name)"
        case .unsupportedVersion(let version): "지원하지 않는 형식 버전입니다: \(version)"
        case .invalidDocumentID: "문서 ID가 올바르지 않습니다."
        case .invalidMemberSet: "프로젝트 파일의 구성 항목이 올바르지 않습니다."
        case .hashMismatch(let name): "파일 내용이 변경되었거나 손상되었습니다: \(name)"
        case .invalidMember(let name): "올바르지 않은 파일 항목입니다: \(name)"
        case .tooLarge(let name): "파일이 허용 크기를 초과했습니다: \(name)"
        case .conflict: "저장 충돌: 파일이 다른 곳에서 변경되었습니다."
        case .alreadyExists: "같은 이름의 파일이 이미 있습니다."
        case .invalidLock: "잠금 파일이 올바르지 않습니다."
        case .invalidContent(let reason): "내용이 올바르지 않습니다: \(reason)"
        }
    }
}

nonisolated enum PackageCoding {
    /// SHA-256 소문자 hex.
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 결정적 출력: 키 정렬, 날짜 전략 없음(날짜는 Double로 직접 둔다).
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data, name: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw PackageIssue.invalidJSON(name) }
    }
}
