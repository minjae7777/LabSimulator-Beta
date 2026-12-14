import Foundation
import Testing
@testable import LabSimulator

struct ReagentSafetyRecordTests {
    @Test func incompleteRecordsCannotBeAssigned() {
        var record = ReagentSafetyRecord()
        record.productName = "테스트 용기"
        record.reviewed = true
        #expect(!record.isReviewed)
        record.sds = "공급자 SDS 파일"
        record.sdsRevision = "개정 1"
        record.storage = "SDS에서 전사한 조건"
        record.incompatibilities = "SDS에서 전사한 금기"
        record.location = "보관장 A"
        record.containerID = "테스트-1"
        record.operatorName = "담당자"
        #expect(!record.isReviewed)
        record.classification = .classified
        record.signalWord = .warning
        record.hazards = "SDS 위험 문구"
        record.precautions = "SDS 예방 문구"
        #expect(!record.isReviewed)
        record.pictograms = [.exclamation]
        #expect(record.isReviewed)
        record.noPictograms = true
        #expect(!record.isReviewed)
        record.pictograms = []
        #expect(record.isReviewed)
        #expect(record.isPlaced)
        record.retired = true
        #expect(record.isReviewed)
        #expect(!record.isPlaced)
        record.location = " "
        #expect(!record.isReviewed)
    }

    @Test func multipleContainersRoundTrip() throws {
        let records = ["naoh": [ReagentSafetyRecord(), ReagentSafetyRecord()],
                       "hcl": [ReagentSafetyRecord()]]
        let encoded = try JSONEncoder().encode(records)
        let decoded = try ReagentSafetyRecord.records(from: encoded)
        #expect(decoded == records)
        #expect(decoded["naoh"]?[0].id != decoded["naoh"]?[1].id)
        #expect(try ReagentSafetyRecord.records(from: Data()).isEmpty)
        #expect(throws: DecodingError.self) {
            try ReagentSafetyRecord.records(from: Data("invalid".utf8))
        }
    }

    @Test func savingKeepsOtherContainersAndRejectsStaleEdits() throws {
        let first = ReagentSafetyRecord()
        let second = ReagentSafetyRecord()
        let initial = try #require(ReagentSafetyRecord.updating(Data(), for: "naoh", with: first, replacing: first))
        let both = try #require(ReagentSafetyRecord.updating(initial, for: "hcl", with: second, replacing: second))
        var changed = first
        changed.productName = "수정한 용기"
        let saved = try #require(ReagentSafetyRecord.updating(both, for: "naoh", with: changed, replacing: first))
        let records = try ReagentSafetyRecord.records(from: saved)
        #expect(records == ["naoh": [changed], "hcl": [second]])
        #expect(ReagentSafetyRecord.updating(saved, for: "naoh", with: first, replacing: first) == nil)
        #expect(ReagentSafetyRecord.updating(Data("invalid".utf8), for: "naoh", with: first, replacing: first) == nil)
    }
}
