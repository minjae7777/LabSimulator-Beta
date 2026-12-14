import SwiftData
import SwiftUI

extension EnvironmentValues {
    @Entry var legacyRecordContext: ModelContext? = nil
}

struct RecordSyncScope: View {
    @Environment(\.modelContext) private var legacy
    @Environment(\.scenePhase) private var scenePhase
    let account: RecordSyncAccount

    var body: some View {
        Group {
            if let store = account.store {
                RootView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { RecordSyncConflictNotice() }
                    .modelContainer(store.container)
            } else {
                RootView()
            }
        }
        .id(account.owner)
        .environment(account)
        .environment(account.content)
        .environment(\.legacyRecordContext, legacy)
        .task(id: scenePhase) {
            guard account.enabled, scenePhase == .active else { return }
            account.monitorConnection()
            await account.synchronize(force: true)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                await account.synchronize()
            }
        }
        .task(id: account.owner) {
            guard scenePhase == .active else { return }
            await account.synchronize(force: true)
        }
    }
}


private struct RecordSyncConflictNotice: View {
    @Query private var journals: [SyncJournal]
    @State private var showing = false

    var body: some View {
        let count = journals.first.flatMap { try? JSONDecoder().decode(SyncJournalState.self, from: $0.data) }?.conflicts.count ?? 0
        if count > 0 {
            Button("기록 충돌 \(count)건 보기", image: .triangleAlert) {
                showing = true
            }
            .padding(.vertical, DS.Space.s2)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial)
            .sheet(isPresented: $showing) {
                NavigationStack {
                    RecordSyncSettings()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("닫기") { showing = false } }
                        }
                }
                #if os(macOS)
                .frame(minWidth: 540, minHeight: 430)
                #endif
            }
        }
    }
}

struct RecordSyncSettings: View {
    @Environment(RecordSyncAccount.self) private var account
    @State private var email = ""
    @State private var password = ""
    @State private var message: String?

    var body: some View {
        Form {
            if let store = account.store {
                SignedInRecordSettings(store: store)
            }
            if account.store == nil || account.status == .signInRequired {
                Section(account.store == nil ? "개발용 계정" : "다시 로그인") {
                    TextField("이메일", text: $email)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("비밀번호", text: $password).textContentType(.password)
                    Button("로그인") {
                        let user = email
                        let secret = password
                        password = ""
                        Task {
                            do {
                                try await account.signIn(email: user, password: secret)
                                await account.synchronize(force: true)
                            } catch RecordSyncClient.Failure.authentication {
                                message = "이메일과 비밀번호를 확인해 주세요."
                            } catch {
                                message = "로컬 계정에 연결하거나 인증 정보를 저장하지 못했습니다."
                            }
                        }
                    }
                    .disabled(email.isEmpty || password.isEmpty || account.signingIn)
                    if account.status == .storageError {
                        Text("저장된 인증 정보를 열 수 없습니다. 개발 계정으로 다시 로그인해 주세요.")
                    }
                }
            }
        }
        .navigationTitle("개인 기록 동기화")
        .alert("동기화 계정", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("확인", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }
}

private struct SignedInRecordSettings: View {
    @Environment(RecordSyncAccount.self) private var account
    @Environment(\.legacyRecordContext) private var legacy
    @Query private var journals: [SyncJournal]
    @Query private var sessions: [MeasurementSession]
    @State private var reviewingImport = false
    @State private var confirmingSignOut = false
    @State private var error: String?
    let store: RecordSyncStore

    private var state: SyncJournalState? {
        journals.first.flatMap { try? JSONDecoder().decode(SyncJournalState.self, from: $0.data) }
    }

    private var status: String {
        switch account.status {
        case .idle: "대기 중"
        case .working: "동기화 중"
        case .synced: "서버 확인 완료"
        case .retrying: "연결 대기 중 · 이 기기에 보관"
        case .signInRequired: "로그인 만료 · 전송 일시 중지"
        case .storageError: "저장소 확인 필요"
        }
    }

    var body: some View {
        Section("계정") {
            Text(account.email ?? "로컬 계정")
            Text(status)
            if let state {
                Text("전송 대기 \(state.operations.count)건 · 충돌 \(state.conflicts.count)건")
            }
            Button("지금 동기화", image: .refreshCw) {
                Task { await account.synchronize(force: true) }
            }
            .disabled(account.status == .working || account.status == .signInRequired)
            Button("로그아웃") { confirmingSignOut = true }
                .disabled(account.signingIn)
                .confirmationDialog("이 계정에서 로그아웃할까요?", isPresented: $confirmingSignOut) {
                    Button("로그아웃", role: .destructive) {
                        do { try account.signOut() } catch { self.error = "인증 정보를 지우지 못했습니다." }
                    }
                }
        }
        if state?.importedLegacy != true, let legacy {
            Section("기존 기기 기록") {
                Button("계정으로 복사할 기록 확인") { reviewingImport = true }
                    .sheet(isPresented: $reviewingImport) {
                        LegacyRecordReview(legacy: legacy, accountSessions: sessions) { excluded in
                            try store.importLegacy(from: legacy, excluding: excluded)
                            Task { await account.synchronize(force: true) }
                        }
                    }
            }
        }
        if let state, !state.conflicts.isEmpty {
            Section("기록 충돌") {
                ForEach(state.conflicts) { conflict in
                    DisclosureGroup(conflictTitle(conflict)) {
                        Text("서버 값").font(.headline)
                        Text(describe(conflict.server, missing: "서버에 이 기록이 없습니다.")).textSelection(.enabled)
                        Text("이 기기의 수정안").font(.headline)
                        Text(describe(conflict.local, missing: "삭제 요청")).textSelection(.enabled)
                        if conflict.reason == "record_validation" || conflict.reason == "operation_id_reused" {
                            Text("서버에서 변경 내용을 받아들이지 않았습니다.").foregroundStyle(.secondary)
                        }
                        Button("서버 값 사용") { resolve(conflict, keepingLocal: false) }
                        if conflict.canRetry {
                            Button("이 기기의 수정안 다시 전송") { resolve(conflict, keepingLocal: true) }
                        }
                    }
                }
            }
        }
        if let error { Text(error).foregroundStyle(.red) }
    }

    private func resolve(_ conflict: SyncConflict, keepingLocal: Bool) {
        do {
            try store.resolve(conflict.id, keepingLocal: keepingLocal)
            Task { await account.synchronize(force: true) }
        } catch SyncRecordError.missingSession {
            self.error = "상위 세션의 충돌을 먼저 해결해 주세요."
        } catch {
            self.error = "충돌 해결을 저장하지 못했습니다."
        }
    }

    private func conflictTitle(_ conflict: SyncConflict) -> String {
        let name: String
        switch conflict.id.entity {
        case .session: name = "측정 세션"
        case .measurement: name = "측정값"
        case .progress: name = "실험 일정·메모"
        case .run: name = "리허설 결과"
        }
        let data = conflict.local ?? conflict.server
        let record = data.flatMap { try? SyncRecord.object($0) }
        let detail = (record?["title"] as? String) ?? (record?["quantity_key"] as? String)
        return detail.map { "\(name) · \($0)" } ?? name
    }

    private func describe(_ data: Data?, missing: String) -> String {
        guard let data, let record = try? SyncRecord.object(data) else { return missing }
        if record["deleted_at"] is String { return "삭제된 기록" }
        if let raw = record["raw_text"] as? String {
            let value = raw.isEmpty ? (record["value"] as? NSNumber)?.stringValue ?? "" : raw
            let trial = record["trial"] as? Int ?? 1
            let measurement = "\(trial)회 · \(value) \(record["unit"] as? String ?? "")"
            let source = record["reference_source"] as? String
            let note = record["note"] as? String
            return ([measurement] + [source, note].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: "\n")
        }
        if let memo = record["memo"] as? String {
            let date = record["scheduled_date"] as? String ?? "미정"
            let rehearsal = record["rehearsal_completed_at"] is String ? "완료" : "미완료"
            return "실험일 \(date) · 리허설 \(rehearsal)\n\(memo.isEmpty ? "메모 없음" : memo)"
        }
        return (record["title"] as? String) ?? (record["scenario_id"] as? String) ?? "기록"
    }
}

private struct LegacyRecordReview: View {
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    @State private var excluded: Set<PersistentIdentifier> = []
    let legacy: ModelContext
    let accountSessions: [MeasurementSession]
    let copy: (Set<PersistentIdentifier>) throws -> Void

    var body: some View {
        NavigationStack {
            if let sessions = try? legacy.fetch(RecordSyncStore.importableSessions),
               let runs = try? legacy.fetchCount(RecordSyncStore.importableRuns),
               let progress = try? legacy.fetchCount(FetchDescriptor<ExperimentProgress>()) {
                List {
                    Section {
                        Text("세션 \(sessions.count)개 · 측정값 \(sessions.reduce(0) { $0 + ($1.measurements?.count ?? 0) })개")
                        Text("일정·메모 \(progress)개 · 리허설 \(runs)개")
                        Text("복사한 뒤에도 로그인 전 기록은 이 기기에 보관됩니다. 제목이 같아도 ID가 다르면 별도 세션으로 복사됩니다.")
                            .foregroundStyle(.secondary)
                    }
                    Section("복사할 세션") {
                        ForEach(sessions) { session in
                            let id = session.persistentModelID
                            Toggle(isOn: Binding(get: { !excluded.contains(id) }, set: {
                                if $0 { excluded.remove(id) } else { excluded.insert(id) }
                            })) {
                                VStack(alignment: .leading) {
                                    Text(session.title)
                                    Text(session.createdAt, format: .dateTime.year().month().day())
                                        .foregroundStyle(.secondary)
                                    ForEach(accountSessions.filter { $0.week == session.week && $0.title == session.title }) { match in
                                        Text("계정의 같은 제목 · \(match.createdAt.formatted(date: .abbreviated, time: .omitted))")
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("기존 기록 복사")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("계정으로 복사") {
                            do { try copy(excluded); dismiss() } catch { failed = true }
                        }
                        .disabled(sessions.count == excluded.count && runs == 0 && progress == 0)
                    }
                }
            } else {
                ContentUnavailableView("기존 기록을 읽을 수 없습니다", image: "triangle-alert")
                    .toolbar { Button("닫기") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 400)
        #endif
        .alert("기존 기록을 복사하지 못했습니다", isPresented: $failed) {
            Button("확인", role: .cancel) {}
        }
    }
}
