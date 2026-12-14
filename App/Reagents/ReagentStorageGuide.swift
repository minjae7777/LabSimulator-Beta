import SwiftUI

struct ReagentStorageGuide: View {
    var reagents: [Reagent] = []
    @AppStorage(ReagentSafetyRecord.storeKey) private var data = Data()

    var body: some View {
        List {
            if !reagents.isEmpty {
                inventory
            }
            Section("보관 전 확인") {
                guidance("SDS와 실물 대조",
                         "공급자·품번·농도·용매가 같은 SDS를 확인합니다. 7항의 보관 조건과 10항의 반응성·혼재 금지 물질을 함께 확인하고 담당자가 위치를 지정합니다.")
                guidance("수량과 누출 관리",
                         "계획된 작업에 필요한 양만 확보합니다. 열원·직사광선·통행로를 피하고, 적합한 용기와 필요 시 서로 분리된 이차 받침을 사용합니다.")
            }
            Section("호환성별 분리") {
                guidance("인화성 액체",
                         "승인된 인화성 액체 캐비닛을 사용하고 점화원과 산화제로부터 분리합니다. 캐비닛 환기는 설비 인증, 제조사 지침, 현장 소방·안전 기준에 따라 결정합니다.")
                guidance("부식성 산·염기",
                         "산과 염기를 분리하고 누출 시 서로 섞이지 않게 합니다. 산화성 산 등 특수 시약은 일반 산과의 호환성을 별도로 확인합니다.")
                guidance("산화제",
                         "가연성 물질·유기물·환원제와 분리합니다. 산화성·부식성 등 여러 위험이 있는 제품은 SDS와 현장 안전 절차로 위치를 정합니다.")
                guidance("고위험·휘발성 물질",
                         "SDS에 맞는 지정 구역과 접근 통제·환기 설비를 적용합니다. 작업용 흄후드는 일상 보관 장소로 사용하지 않습니다.")
                guidance("저온 보관",
                         "온도는 해당 제품 SDS와 공급자 지침을 따릅니다. 냉각이 필요한 인화성 액체는 그 용도로 적합한 화학물질 전용 설비에 보관합니다.")
            }
            Section("라벨과 기록") {
                guidance("원래 용기와 공급용 경고표지",
                         "원본 공급자 라벨을 보존합니다. 제품 식별자, 해당 그림문자·신호어, 위험·예방 문구 및 공급자 정보는 제품 SDS와 적용 관할의 표시 규정을 확인합니다.")
                guidance("내용량과 표시 언어",
                         "EU CLP의 명목량 요건은 일반 소비자용 포장에 적용되며 포장 다른 곳에 이미 표시된 경우를 제외합니다. 국내 경고표지의 표시 언어와 작성 방식은 고용노동부 기준을 확인합니다.")
                guidance("소분·조제 용기",
                         "내용물과 실제 조성을 식별할 수 있게 표시하고, 현장 규정에 맞춰 위험정보와 SDS 위치를 연결합니다. 용기별로 조제·개봉·사용기한, 담당자, Lot·배치를 기록합니다.")
                guidance("정기 점검과 폐기",
                         "재고와 위치, 라벨, 누출·부식, 기한, 필요한 냉장·환기 설비를 점검합니다. 변질·오염·미확인 시약은 기관 폐기 절차에 따라 처리합니다.")
            }
            Section("공식 기준") {
                source("한국 고용노동부 경고표지·SDS 기준", "https://www.law.go.kr/admRulInfoP.do?admRulSeq=2100000278320")
                source("UNECE GHS 제11개정판", "https://unece.org/transport/documents/2025/09/standards/globally-harmonized-system-classification-and-labelling")
                source("EU CLP 표시·포장 (ECHA)", "https://echa.europa.eu/web/guest/regulations/clp/labelling")
                source("미국 OSHA Hazard Communication", "https://www.osha.gov/laws-regs/regulations/standardnumber/1910/1910.1200")
                source("미국 OSHA 실험실 화학물질 보관 지침", "https://www.osha.gov/laws-regs/regulations/standardnumber/1910/1910.1450AppA")
                source("OSHA 그림문자 원본", "https://www.osha.gov/hazcom/pictograms")
            }
        }
        .navigationTitle("보관 및 라벨 기준")
        .accessibilityIdentifier("reagent-storage")
    }

    @ViewBuilder
    private var inventory: some View {
        if let all = try? ReagentSafetyRecord.records(from: data) {
            let entries = reagents.flatMap { reagent in
                (all[reagent.id] ?? []).map { (reagent: reagent, record: $0) }
            }
            let placed = Dictionary(grouping: entries.filter { $0.record.isPlaced }) {
                $0.record.location.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            Section("보관 위치별 용기") {
                if placed.isEmpty {
                    Text("SDS와 위치 대조를 마친 용기가 없습니다.").dsFont(DS.TypeScale.body)
                }
                ForEach(placed.keys.sorted(), id: \.self) { location in
                    DisclosureGroup(location) {
                        ForEach(placed[location] ?? [], id: \.record.id) { entry in
                            container(entry.reagent, entry.record)
                        }
                    }
                }
            }
            let pending = entries.filter { !$0.record.retired && !$0.record.isPlaced }
            if !pending.isEmpty {
                Section("SDS·위치 확인 필요") {
                    ForEach(pending, id: \.record.id) { entry in
                        container(entry.reagent, entry.record)
                    }
                }
            }
        } else {
            Section("용기 기록") {
                Text("저장된 용기 기록을 읽을 수 없습니다.").dsFont(DS.TypeScale.body)
            }
        }
    }

    private func container(_ reagent: Reagent, _ record: ReagentSafetyRecord) -> some View {
        NavigationLink {
            ReagentSafetyView(reagent: reagent)
        } label: {
            VStack(alignment: .leading, spacing: DS.Space.s1) {
                Text(record.productName).dsFont(DS.TypeScale.body)
                if !record.containerID.isEmpty {
                    Text(record.containerID).dsFont(DS.TypeScale.caption)
                }
            }
        }
    }

    private func guidance(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text(title).dsFont(DS.TypeScale.h5)
            Text(text).dsFont(DS.TypeScale.body)
        }
    }

    private func source(_ title: String, _ address: String) -> some View {
        Group {
            if let url = URL(string: address) { Link(title, destination: url) }
        }
    }
}
