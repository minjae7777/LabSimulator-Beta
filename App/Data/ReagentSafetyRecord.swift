import Foundation

nonisolated enum ReagentClassification: String, CaseIterable, Codable {
    case pending = "SDS 확인 전"
    case classified = "유해성 분류 있음"
    case notClassified = "SDS상 분류 없음"
}

nonisolated enum ReagentSignalWord: String, CaseIterable, Codable {
    case pending = "미확인"
    case danger = "위험 · Danger"
    case warning = "경고 · Warning"
    case none = "SDS상 해당 없음"
}

nonisolated enum ReagentPictogram: String, CaseIterable, Codable {
    case explodingBomb = "GHS01"
    case flame = "GHS02"
    case oxidizer = "GHS03"
    case gas = "GHS04"
    case corrosion = "GHS05"
    case skull = "GHS06"
    case exclamation = "GHS07"
    case health = "GHS08"
    case environment = "GHS09"

    var title: String {
        switch self {
        case .explodingBomb: "폭발"
        case .flame: "화염"
        case .oxidizer: "원 위의 화염"
        case .gas: "가스 용기"
        case .corrosion: "부식"
        case .skull: "해골과 교차뼈"
        case .exclamation: "느낌표"
        case .health: "건강 유해성"
        case .environment: "환경 유해성"
        }
    }

    var imageURL: URL? {
        let file = switch self {
        case .oxidizer: 1
        case .flame: 2
        case .explodingBomb: 3
        case .skull: 4
        case .corrosion: 5
        case .gas: 6
        case .health: 7
        case .environment: 8
        case .exclamation: 9
        }
        return URL(string: "https://www.osha.gov/sites/default/files/inline-images/image\(file).png")
    }
}

nonisolated struct ReagentSafetyRecord: Identifiable, Codable, Equatable {
    static let storeKey = "lab.reagent-safety.v1"

    static func records(from data: Data) throws -> [String: [ReagentSafetyRecord]] {
        if data.isEmpty { return [:] }
        return try JSONDecoder().decode([String: [ReagentSafetyRecord]].self, from: data)
    }

    static func updating(_ data: Data, for reagentID: String, with record: Self, replacing original: Self) -> Data? {
        guard record.id == original.id, var all = try? records(from: data) else { return nil }
        var entries = all[reagentID] ?? []
        if let index = entries.firstIndex(where: { $0.id == record.id }) {
            guard entries[index] == original else { return nil }
            entries[index] = record
        } else {
            entries.append(record)
        }
        all[reagentID] = entries
        return try? JSONEncoder().encode(all)
    }

    var id = UUID()
    var productName = ""
    var composition = ""
    var cas = ""
    var supplier = ""
    var supplierAddress = ""
    var supplierPhone = ""
    var quantity = ""
    var sds = ""
    var sdsRevision = ""
    var classification = ReagentClassification.pending
    var signalWord = ReagentSignalWord.pending
    var pictograms: Set<ReagentPictogram> = []
    var noPictograms = false
    var hazards = ""
    var precautions = ""
    var storage = ""
    var incompatibilities = ""
    var location = ""
    var containerID = ""
    var lot = ""
    var batch = ""
    var prepared = ""
    var opened = ""
    var expires = ""
    var operatorName = ""
    var disposal = ""
    var retired = false
    var reviewed = false

    var canReview: Bool {
        let required = [productName, sds, sdsRevision, storage, incompatibilities, location, containerID, operatorName]
        guard required.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return false }

        switch classification {
        case .pending:
            return false
        case .notClassified:
            return true
        case .classified:
            return signalWord != .pending && (pictograms.isEmpty == noPictograms)
                && !hazards.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !precautions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var isReviewed: Bool { reviewed && canReview }
    var isPlaced: Bool { isReviewed && !retired }
}
