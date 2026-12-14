import SwiftUI

struct ReagentSafetyView: View {
    let reagent: Reagent
    @AppStorage(ReagentSafetyRecord.storeKey) private var data = Data()
    @State private var editing: ReagentSafetyRecord?
    @State private var saveFailed = false

    private var records: [ReagentSafetyRecord]? {
        guard let all = try? ReagentSafetyRecord.records(from: data) else { return nil }
        return all[reagent.id] ?? []
    }

    var body: some View {
        List {
            Section {
                Text(reagent.nameKo).dsFont(DS.TypeScale.cardTitle)
                if let cas = reagent.cas {
                    Text("카탈로그 성분 CAS \(cas)").dsFont(DS.TypeScale.caption)
                }
                Text("공급자 SDS와 실제 용기를 대조해 기록합니다. 공급용 경고표지는 해당 제품의 원본 라벨을 사용하세요.")
                    .dsFont(DS.TypeScale.body)
            }
            if let records {
                Section("용기 기록") {
                    if records.isEmpty {
                        Text("등록한 용기가 없습니다.").foregroundStyle(DS.Palette.textLabel)
                    }
                    ForEach(records) { record in
                        NavigationLink {
                            ReagentSafetyLabel(reagentID: reagent.id, recordID: record.id, data: $data) {
                                editing = $0
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: DS.Space.s1) {
                                Text(record.productName).dsFont(DS.TypeScale.body)
                                if !record.containerID.isEmpty { Text(record.containerID).dsFont(DS.TypeScale.caption) }
                                Text(record.retired ? "보관 종료" : record.isPlaced ? record.location : "SDS·보관 확인 필요")
                                    .dsFont(DS.TypeScale.caption)
                                    .foregroundStyle(DS.Palette.textLabel)
                            }
                        }
                    }
                    Button("용기 추가", image: .plus) { editing = ReagentSafetyRecord() }
                        .accessibilityIdentifier("reagent-safety-add")
                }
            } else {
                Text("저장된 용기 기록을 읽을 수 없습니다.").dsFont(DS.TypeScale.body)
            }
            Section {
                NavigationLink("보관·라벨 기준") { ReagentStorageGuide() }
            }
        }
        .navigationTitle("라벨 및 보관")
        .accessibilityIdentifier("reagent-safety")
        .sheet(item: $editing) { original in
            NavigationStack {
                ReagentSafetyEditor(original: original) { record in
                    if save(record, replacing: original) {
                        editing = nil
                    } else {
                        saveFailed = true
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 520)
            #endif
            .alert("용기 기록을 저장하지 못했습니다", isPresented: $saveFailed) {
                Button("확인", role: .cancel) {}
            } message: {
                Text("다른 창에서 수정한 기록이 있는지 확인하세요.")
            }
        }
    }

    private func save(_ record: ReagentSafetyRecord, replacing original: ReagentSafetyRecord) -> Bool {
        guard let encoded = ReagentSafetyRecord.updating(data, for: reagent.id, with: record, replacing: original)
        else { return false }
        data = encoded
        return true
    }
}

private struct ReagentSafetyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ReagentSafetyRecord
    let save: (ReagentSafetyRecord) -> Void

    init(original: ReagentSafetyRecord, save: @escaping (ReagentSafetyRecord) -> Void) {
        var draft = original
        draft.reviewed = false
        _draft = State(initialValue: draft)
        self.save = save
    }

    var body: some View {
        Form {
            Section("제품 식별") {
                field("SDS 제품명 (한글 / 영문)", $draft.productName)
                field("농도·순도·용매", $draft.composition)
                field("CAS 번호 또는 구성성분", $draft.cas)
                field("내용량 및 단위", $draft.quantity)
                field("공급자 명칭", $draft.supplier)
                field("공급자 주소", $draft.supplierAddress)
                field("공급자 전화번호", $draft.supplierPhone)
            }
            Section("공급자 SDS") {
                field("문서 위치 또는 HTTPS 주소", $draft.sds)
                field("개정일 또는 버전", $draft.sdsRevision)
                Picker("SDS 2항 유해성 분류", selection: $draft.classification) {
                    ForEach(ReagentClassification.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if draft.classification == .classified {
                    Picker("신호어", selection: $draft.signalWord) {
                        ForEach(ReagentSignalWord.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("SDS상 그림문자 해당 없음", isOn: $draft.noPictograms)
                        .onChange(of: draft.noPictograms) { _, none in
                            if none { draft.pictograms.removeAll() }
                        }
                    if !draft.noPictograms {
                        DisclosureGroup("GHS 그림문자 (\(draft.pictograms.count)개)") {
                            ForEach(ReagentPictogram.allCases, id: \.self) { pictogram in
                                Toggle("\(pictogram.rawValue) · \(pictogram.title)", isOn: Binding {
                                    draft.pictograms.contains(pictogram)
                                } set: { selected in
                                    if selected { draft.pictograms.insert(pictogram) }
                                    else { draft.pictograms.remove(pictogram) }
                                })
                            }
                        }
                    }
                    field("유해·위험 문구 전체 (H 코드 포함)", $draft.hazards)
                    field("예방조치 문구 전체 (P 코드 포함)", $draft.precautions)
                }
            }
            Section("보관 및 분리") {
                field("SDS 7항 보관 조건", $draft.storage)
                field("SDS 7·10항 혼재 금지 물질", $draft.incompatibilities)
                field("담당자가 지정한 캐비닛·위치", $draft.location)
            }
            Section("소분·조제 기록") {
                field("용기 식별 번호", $draft.containerID)
                field("Lot 번호", $draft.lot)
                field("배치번호", $draft.batch)
                field("조제일", $draft.prepared)
                field("개봉일", $draft.opened)
                field("사용기한", $draft.expires)
                field("조제자·담당자", $draft.operatorName)
                field("폐기 절차 또는 지침 위치", $draft.disposal)
                Toggle("보관 종료 (폐기·반납)", isOn: $draft.retired)
            }
            Section("담당자 대조") {
                Toggle("공급자 SDS와 용기·보관 위치를 대조했습니다", isOn: $draft.reviewed)
                    .disabled(!draft.canReview)
                Text("용기 ID와 담당자, SDS 위치·개정 정보, 분류, 보관 조건·혼재 금지·보관 위치를 입력하면 대조를 기록할 수 있습니다.")
                    .dsFont(DS.TypeScale.caption)
            }
        }
        .formStyle(.grouped)
        .onChange(of: draft) { previous, current in
            var prior = previous
            prior.reviewed = current.reviewed
            if prior != current, current.reviewed { draft.reviewed = false }
        }
        .navigationTitle("용기 기록 편집")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("저장") { save(draft) }
                    .disabled(draft.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func field(_ title: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text(title).dsFont(DS.TypeScale.caption)
            TextField(title, text: value, prompt: Text("미기록"), axis: .vertical)
                .textFieldStyle(.roundedBorder)
        }
    }
}

private struct ReagentSafetyLabel: View {
    let reagentID: String
    let recordID: UUID
    @Binding var data: Data
    let edit: (ReagentSafetyRecord) -> Void

    private var record: ReagentSafetyRecord? {
        let all = try? ReagentSafetyRecord.records(from: data)
        return all?[reagentID]?.first { $0.id == recordID }
    }

    var body: some View {
        if let record {
            label(record)
                .navigationTitle(record.productName)
                .toolbar { Button("편집") { edit(record) } }
        } else {
            ContentUnavailableView("용기 기록을 읽을 수 없습니다", image: "file")
        }
    }

    private func label(_ record: ReagentSafetyRecord) -> some View {
        List {
            Section("제품 식별") {
                value("제품명", record.productName)
                value("농도·순도·용매", record.composition)
                value("CAS", record.cas)
                value("내용량", record.quantity)
                value("공급자", record.supplier)
                value("주소", record.supplierAddress)
                value("전화번호", record.supplierPhone)
            }
            Section("위험 라벨 기록") {
                if record.isReviewed {
                    Text("담당자가 공급자 SDS와 대조한 기록").dsFont(DS.TypeScale.caption)
                }
                if !record.isReviewed {
                    Text("SDS·보관 확인 필요. 편집 화면에서 기록을 대조해 주세요.")
                        .dsFont(DS.TypeScale.body)
                } else if record.classification == .classified {
                    value("신호어", record.signalWord.rawValue)
                    if record.noPictograms {
                        value("그림문자", "SDS상 해당 없음")
                    }
                    ForEach(ReagentPictogram.allCases.filter(record.pictograms.contains), id: \.self) { pictogram in
                        HStack(spacing: DS.Space.s2) {
                            AsyncImage(url: pictogram.imageURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFit()
                                        .frame(width: DS.Space.s8, height: DS.Space.s8)
                                        .accessibilityHidden(true)
                                }
                            }
                            if let url = pictogram.imageURL {
                                Link("\(pictogram.rawValue) · \(pictogram.title)", destination: url)
                                    .dsFont(DS.TypeScale.body)
                            }
                        }
                    }
                    value("유해·위험 문구", record.hazards)
                    value("예방조치 문구", record.precautions)
                } else {
                    Text("담당자 기록 · SDS상 유해성 분류 없음").dsFont(DS.TypeScale.body)
                }
                value("SDS 위치", record.sds)
                value("SDS 개정", record.sdsRevision)
                if let url = URL(string: record.sds), url.scheme == "https", url.host != nil,
                   url.user == nil, url.password == nil {
                    Link("기록한 SDS 열기", destination: url)
                }
            }
            Section("보관 및 분리") {
                if record.retired {
                    Text("보관 종료").dsFont(DS.TypeScale.body)
                } else if record.isPlaced {
                    value("조건", record.storage)
                    value("혼재 금지", record.incompatibilities)
                    value("보관 위치", record.location)
                } else {
                    Text("보관 위치 확인 전").dsFont(DS.TypeScale.body)
                }
            }
            Section("소분·조제 기록") {
                value("용기 ID", record.containerID)
                value("Lot", record.lot)
                value("배치", record.batch)
                value("조제일", record.prepared)
                value("개봉일", record.opened)
                value("사용기한", record.expires)
                value("조제자·담당자", record.operatorName)
                value("폐기 지침", record.disposal)
            }
        }
    }

    private func value(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text(title).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
            Text(value.isEmpty ? "미기록" : value).dsFont(DS.TypeScale.body)
                .textSelection(.enabled)
        }
    }
}
