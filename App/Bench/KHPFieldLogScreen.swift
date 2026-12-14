// KHPFieldLogScreen.swift
// iPhone 현장 기록: 회차 1·2·3의 KHP 질량·초기·종말 눈금을 자체 키패드로 적어 실측으로 저장합니다.

import SwiftData
import SwiftUI

@Observable @MainActor
final class KHPFieldLog {
    static let fields: [KHPBenchTrial.Field] = [.mass, .initial, .final]
    static let maxLength = 7

    private let records: KHPBenchRecords
    private var sessionID: UUID?
    private(set) var trials = (1...3).map { KHPBenchTrial(number: $0, source: .measured) }
    private(set) var trial = 1
    private(set) var field = KHPBenchTrial.Field.mass
    private(set) var draft = ""
    /// 키를 눌러 입력을 시작했는지. 시작 전의 빈 입력은 저장해도 값을 지우지 않습니다.
    private(set) var typing = false
    private(set) var error: String?
    private(set) var notice: (id: Int, text: String)?
    private(set) var savedAt: Date?

    init(container: ModelContainer) {
        records = KHPBenchRecords(container: container)
    }

    /// 저장된 세션을 다시 열고, 없거나 열 수 없으면 새 세션을 만듭니다. 실험대와 같은 세션을 씁니다.
    func start(stored: String, projectID: UUID? = nil, title: String = "KHP–NaOH 실험대 기록", remember: (String) -> Void) {
        if let id = UUID(uuidString: stored), let found = try? records.trials(in: id, source: .measured) {
            sessionID = id
            trials = found
            return
        }
        do {
            let id = if let projectID { try records.projectSession(projectID, title: title) }
            else { try records.createSession(title: title) }
            trials = try records.trials(in: id, source: .measured)
            sessionID = id
            remember(id.uuidString)
        } catch {
            self.error = "기록 저장소를 열지 못했습니다. 입력은 저장되지 않습니다"
        }
    }

    var current: KHPBenchTrial { trials[trial - 1] }
    func stored(_ field: KHPBenchTrial.Field) -> String? { current.readings[field] }

    func select(trial number: Int) {
        guard (1...3).contains(number) else { return }
        trial = number
        select(.mass)
    }

    func select(_ field: KHPBenchTrial.Field) {
        self.field = field
        draft = ""
        typing = false
        error = nil
    }

    /// 숫자와 소수점. 최대 7자, 소수점은 한 번만.
    func press(_ key: Character) {
        guard key.isASCII, key.isNumber || key == ".", draft.count < Self.maxLength,
              key != "." || !draft.contains(".") else { return }
        draft.append(key)
        typing = true
        error = nil
    }

    /// 마지막 글자를 지웁니다. 입력 전이면 저장된 값을 불러와 고칠 수 있게 합니다.
    func erase() {
        if typing {
            if !draft.isEmpty { draft.removeLast() }
        } else if let value = stored(field) {
            draft = value
            typing = true
        }
        error = nil
    }

    /// 실측으로 저장하고 다음 필드로 갑니다. 검증·저장에 실패하면 필드와 입력이 그대로 남습니다.
    @discardableResult
    func save() -> Bool {
        guard typing else {
            error = "입력한 값이 없습니다"
            return false
        }
        guard let sessionID else {
            error = "기록 저장소를 열지 못했습니다. 저장하지 않았습니다"
            return false
        }
        let before = current, field = field, text = draft
        do {
            let result = try records.save(trial, source: .measured, in: sessionID) { try $0.edit([field: text]) }
            trials[trial - 1] = result.value
            if let time = result.savedAt { savedAt = time }
            notice = ((notice?.id ?? 0) + 1,
                      field == .mass && result.value.massOutsidePlan ? "계획 범위 0.4–0.6 g 밖입니다. 값은 저장했습니다"
                      : text.isEmpty ? "\(trial)회 값을 지웠습니다" : "\(trial)회 저장됨")
            // 질량 → 초기 → 종말. 종말에서는 머뭅니다.
            let index = Self.fields.firstIndex(of: field)!
            select(Self.fields[min(index + 1, Self.fields.count - 1)])
            return true
        } catch {
            self.error = KHPBenchOutput.message(for: error, editing: field, in: before)
            return false
        }
    }

    func clearNotice(_ id: Int) {
        if notice?.id == id { notice = nil }
    }
}

struct KHPFieldLogScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.activeExperimentProject) private var project
    @AppStorage("khpBench.sessionID") private var sessionID = ""
    @State private var log: KHPFieldLog?

    var body: some View {
        Group {
            if let log { FieldLogContent(log: log) } else { BenchTone.app }
        }
        .task {
            guard log == nil else { return }
            let created = KHPFieldLog(container: modelContext.container)
            // 메모리 전용 저장소(UI 검증)에서는 실제 활성 세션 식별자를 건드리지 않습니다.
            if let id = project?.recordID.flatMap(UUID.init(uuidString:)), let project {
                created.start(stored: "", projectID: id, title: project.title) { _ in }
            } else if modelContext.container.configurations.allSatisfy(\.isStoredInMemoryOnly) {
                created.start(stored: "") { _ in }
            } else {
                created.start(stored: sessionID) { sessionID = $0 }
            }
            log = created
        }
        .environment(\.colorScheme, .light)
        .navigationTitle(project?.title ?? "KHP–NaOH 현장 기록")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

private struct FieldLogContent: View {
    @Environment(\.activeExperimentProject) private var project
    let log: KHPFieldLog

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text(project?.title ?? "KHP–NaOH 표준화").benchFont(17, .bold)
                        BenchOriginBadge(origin: .measured)
                        Spacer(minLength: 0)
                        if let time = log.savedAt {
                            Text("저장됨 \(time.formatted(date: .omitted, time: .standard))")
                                .benchFont(12).foregroundStyle(BenchTone.muted)
                        }
                    }
                    Text("이 기기에만 저장 · 기기 간 동기화 미지원").benchFont(12).foregroundStyle(BenchTone.muted)
                    HStack(spacing: 8) {
                        ForEach(log.trials, id: \.number) { trial in chip(trial) }
                    }
                    ForEach(KHPFieldLog.fields, id: \.self) { field in row(field) }
                    if let error = log.error {
                        Text("! \(error)").benchFont(14, .medium).foregroundStyle(BenchTone.warning)
                            .accessibilityLabel("경고, \(error)")
                            .accessibilityIdentifier("field-error")
                    }
                }
                .padding(16)
            }
            if let notice = log.notice {
                Text(notice.text).benchFont(13, .medium).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(BenchTone.text, in: .capsule)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("field-notice")
                    .task(id: notice.id) {
                        AccessibilityNotification.Announcement(notice.text).post()
                        try? await Task.sleep(for: .milliseconds(2600))
                        log.clearNotice(notice.id)
                    }
            }
            keypad
        }
        .background(BenchTone.bench)
        .foregroundStyle(BenchTone.text)
        .onChange(of: log.error) {
            if let error = log.error { AccessibilityNotification.Announcement(error).post() }
        }
    }

    private func chip(_ trial: KHPBenchTrial) -> some View {
        let on = trial.number == log.trial
        let detail = trial.concentration.map { "\(KHPBenchStatistics.concentrationText($0)) M" } ?? "미완료"
        return Button { log.select(trial: trial.number) } label: {
            VStack(spacing: 2) {
                Text("\(trial.number)회").benchFont(15, .semibold)
                Text(detail).benchFont(12).foregroundStyle(on ? Color.white.opacity(0.8) : BenchTone.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(on ? .white : BenchTone.text)
            .background(on ? BenchTone.text : BenchTone.app, in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(trial.number)회차, \(trial.concentration == nil ? "미완료" : "농도 \(detail)")")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("field-trial-\(trial.number)")
    }

    private func row(_ field: KHPBenchTrial.Field) -> some View {
        let row = KHPBenchCell.Row(rawValue: field.rawValue)!
        let on = field == log.field
        let stored = log.stored(field)
        let entering = on && log.typing
        let status = entering ? "입력 중" : stored == nil ? "비어 있음" : "저장됨"
        let value = entering ? (log.draft.isEmpty ? "빈 값" : log.draft) : stored ?? "—"
        return Button { log.select(field) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title).benchFont(13).foregroundStyle(BenchTone.muted)
                    Text(status).benchFont(12, .semibold)
                        .foregroundStyle(entering ? BenchTone.accent : stored == nil ? BenchTone.muted : BenchTone.text)
                }
                Spacer(minLength: 8)
                Text(value).benchFont(28, .semibold)
                    .foregroundStyle(entering ? BenchTone.accent : stored == nil ? BenchTone.disabled : BenchTone.text)
                Text(row.unit).benchFont(14).foregroundStyle(BenchTone.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(.white, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(on ? BenchTone.accent : BenchTone.line, lineWidth: on ? 2 : 1) }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityValue("\(status), \(value)\(stored == nil && !entering ? "" : " \(row.unit)"), 실측")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("field-row-\(field.rawValue)")
    }

    private var keypad: some View {
        VStack(spacing: 6) {
            ForEach(["123", "456", "789", ".0<"], id: \.self) { line in
                HStack(spacing: 6) {
                    ForEach(Array(line), id: \.self) { key in
                        Button { key == "<" ? log.erase() : log.press(key) } label: {
                            Text(key == "<" ? "지움" : String(key)).benchFont(key == "<" ? 16 : 22, .medium)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(.white, in: .rect(cornerRadius: 8))
                                .overlay { RoundedRectangle(cornerRadius: 8).stroke(BenchTone.line) }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(key == "<" ? "지움" : key == "." ? "소수점" : String(key))
                        .accessibilityIdentifier("field-key-\(key == "<" ? "erase" : key == "." ? "dot" : String(key))")
                    }
                }
            }
            Button { log.save() } label: {
                Text("저장").benchFont(17, .semibold).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(BenchTone.accent, in: .rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("저장, \(log.trial)회차 \(KHPBenchCell.Row(rawValue: log.field.rawValue)!.title)")
            .accessibilityIdentifier("field-save")
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .background(BenchTone.app)
        .overlay(alignment: .top) { BenchTone.line.frame(height: 1) }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // 키패드는 화면 높이를 넘지 않게 상한을 둡니다
    }
}
