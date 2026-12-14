import SwiftUI
#if DEBUG
import os
#endif

struct TitrationPanel: View {
    @Binding var run: TitrationRun
    let exit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("KHP 표준화 적정 · 모의").font(.headline)
            Text("KHP 0.5 g · 증류수 50 mL · 페놀프탈레인")
            value("뷰렛 눈금", text: run.initialCS == nil ? "채우기 전" : String(format: "%.2f mL", run.volumeML), id: "reading")
            value("현재 pH", text: String(format: "pH %.2f", run.pH), id: "ph")
            value("관찰색", text: run.band.label, id: "color")
            if run.readingCS == TitrationRun.capacityCS {
                Text("뷰렛 용량 끝, 다시 하기")
            }
            if let result = run.resultM {
                value("결과", text: String(format: "NaOH %.4f M (모의)", result), id: "result")
            }
            Button("뷰렛 채우기") { run.fill() }
                .disabled(run.initialCS != nil)
                .accessibilityIdentifier("lab-titration-fill")
            HStack {
                Button("한 방울 (0.05 mL)") { run.add(TitrationRun.dropCS) }
                    .disabled(!run.canAdd(TitrationRun.dropCS))
                    .accessibilityIdentifier("lab-titration-drop")
                Button("빠르게 (0.50 mL)") { run.add(TitrationRun.fastCS) }
                    .disabled(!run.canAdd(TitrationRun.fastCS))
                    .accessibilityIdentifier("lab-titration-fast")
            }
            Button("종말 눈금 기록") { run.record() }
                .disabled(!run.canRecord)
                .accessibilityIdentifier("lab-titration-record")
            HStack {
                Button("다시 하기") { run = TitrationRun(curve: run.curve) }
                    .accessibilityIdentifier("lab-titration-reset")
                Button("적정 종료", action: exit)
                    .accessibilityIdentifier("lab-titration-exit")
            }
        }
        .buttonStyle(.bordered)
        .padding(12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab-titration-panel")
        #if DEBUG
        .task {
            guard Self.traceRequested else { return }
            try? await traceTitration()
        }
        #endif
    }

    #if DEBUG
    static var traceRequested: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["LAB_SPACE_TRACE_TITRATION"] == "1"
            && environment["LAB_SPACE_SELECT"] == TitrationScene.benchID
    }

    @MainActor
    private func traceTitration() async throws {
        let signposter = OSSignposter(subsystem: "LabSpace.Titration", category: .pointsOfInterest)
        var cycle = 1
        func mark(_ name: StaticString) {
            signposter.emitEvent(name, "cycle=\(cycle) mL=\(run.volumeML, format: .fixed(precision: 2))")
        }

        try await Task.sleep(for: .seconds(2))
        while !Task.isCancelled {
            run.fill()
            mark("fill")
            try await Task.sleep(for: .seconds(1))
            for _ in 0..<48 {
                run.add(TitrationRun.fastCS)
                mark("fast")
                try await Task.sleep(for: .milliseconds(350))
            }
            for _ in 0..<20 {
                if run.band == .endpoint { break }
                run.add(TitrationRun.dropCS)
                mark("drop")
                try await Task.sleep(for: .milliseconds(600))
            }
            guard run.band == .endpoint else {
                mark("endpoint-missed")
                return
            }
            run.record()
            let result = run.resultM.map { String(format: "NaOH %.4f M (모의)", $0) } ?? ""
            signposter.emitEvent("record", "cycle=\(cycle) mL=\(run.volumeML, format: .fixed(precision: 2)) color=\(run.band.label, privacy: .public) result=\(result, privacy: .public)")
            guard run.resultM != nil else { return }
            try await Task.sleep(for: .seconds(2))
            run = TitrationRun(curve: run.curve)
            mark("reset")
            try await Task.sleep(for: .seconds(1))
            cycle += 1
        }
    }
    #endif

    private func value(_ label: String, text: String, id: String) -> some View {
        Text("\(label)  \(text)")
            .monospacedDigit()
            .accessibilityLabel(label)
            .accessibilityValue(text)
            .accessibilityIdentifier("lab-titration-" + id)
    }
}
