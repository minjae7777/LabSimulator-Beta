import Testing
@testable import ChemCore

@Suite("ChemCore 기본")
struct ChemCoreSmokeTests {
    @Test("패키지가 링크되고 버전이 노출된다")
    func engineVersionIsExposed() {
        #expect(!ChemCore.engineVersion.isEmpty)
    }
}
