// LabBenchKinetics.swift
// 9주차 반응속도론. 근거는 일반 화학 실험 원리의 4단계 방법 요약과 공식뿐이며 농도·시간 수치는 없습니다.
// 모든 조건과 모의 반응시간은 교육용 추정값입니다.

import ChemCore
import Foundation

enum KineticsModel {
    // ponytail: 수치가 정해져 있지 않아 둔 추정 파라미터(m, n, Ea, 기준 시간, 농도·온도 조건). 실제 실험 조건을 확인하면 이 상수와 run 목록만 교체.
    static let orderThiosulfate = 1.0, orderAcid = 0.0
    static let activationJoules = 50_000.0
    static let baseTime = 40.0
    static let baseCelsius = 25.0, baseThiosulfate = 0.10, baseAcid = 1.0

    struct Run { let id: String, label: String, thiosulfate: Double, acid: Double }

    static let concentrationRuns: [Run] = [
        .init(id: "c1", label: "①", thiosulfate: 0.10, acid: 1.0), .init(id: "c2", label: "②", thiosulfate: 0.20, acid: 1.0),
        .init(id: "c3", label: "③", thiosulfate: 0.05, acid: 1.0), .init(id: "c4", label: "④", thiosulfate: 0.10, acid: 0.5),
        .init(id: "c5", label: "⑤", thiosulfate: 0.10, acid: 2.0),
    ]
    static let temperatures: [Double] = [15, 25, 35, 45]

    /// 화면용 탁도(0~1). 모델이 시계에 맞춰 liveState에만 넣고 저장하지 않습니다(3주차 turbidityKey와 같은 방식).
    static let turbidityKey = "kinetics-turbidity-live"

    /// 판독 저장 키. 사용자가 초시계를 멈춘 모의 시간(s)이며 반응차수·아레니우스 계산에는 쓰지 않습니다.
    static func readingKey(_ stepID: String) -> String { "\(stepID)-reading" }

    /// 정지 판독 입력 설정. 모델 반응시간 이후에만 멈출 수 있고, 기본값은 표시가 막 사라진 뒤(0.1 s 올림)입니다.
    static func stopwatch(_ stepID: String, time: Double?) -> LabBenchStep.Control {
        let hidden = time ?? 0
        return .quantity(.init(key: readingKey(stepID), label: "정지 판독", unit: "s", range: 0...3600, step: 0.1,
                               defaultValue: (hidden * 10).rounded(.up) / 10, tidy: true, stopwatch: .init(hiddenAfter: hidden)))
    }

    /// 경과 모의 시간(s)에서의 탁도. 모델 반응시간에 닿으면 1(표시가 사라짐)입니다. 구형 갱신 단위(30단계)로 양자화합니다.
    static func turbidity(elapsed: Double, hiddenAfter: Double, stepwise: Bool = false) -> Double {
        let t = hiddenAfter > 0 ? min(max(elapsed / hiddenAfter, 0), 1) : 1
        return stepwise ? (t * 4).rounded(.down) / 4 : (t * 30).rounded() / 30
    }

    /// t = 1 / (k·[S₂O₃²⁻]^m·[H⁺]^n). k는 25 ℃·① 조건에서 t = baseTime이 되도록 정하고 온도 의존은 아레니우스식.
    static func time(thiosulfate: Double, acid: Double, celsius: Double) throws -> Double {
        let kBase = 1 / (baseTime * pow(baseThiosulfate, orderThiosulfate) * pow(baseAcid, orderAcid))
        let shift = 1 / (try celsiusToKelvin(celsius)) - 1 / (try celsiusToKelvin(baseCelsius))
        let k = kBase * exp(-activationJoules / gasConstant * shift)
        return 1 / (k * pow(thiosulfate, orderThiosulfate) * pow(acid, orderAcid))
    }

    static func time(_ run: Run) throws -> Double { try time(thiosulfate: run.thiosulfate, acid: run.acid, celsius: baseCelsius) }

    static func time(celsius: Double) throws -> Double { try time(thiosulfate: baseThiosulfate, acid: baseAcid, celsius: celsius) }

    /// 농도 실험 두 조건으로 구한 차수 (참고값).
    static func order(_ a: Run, _ b: Run, acid: Bool) throws -> Double {
        try reactionOrder(concentration1: acid ? a.acid : a.thiosulfate, time1: try time(a),
                          concentration2: acid ? b.acid : b.thiosulfate, time2: try time(b))
    }

    struct Arrhenius {
        let rows: [(celsius: Double, kelvin: Double, time: Double, k: Double, lnK: Double, inverseT: Double)]
        let fit: LinearFit
        let activationKJ: Double
    }

    static func arrhenius() throws -> Arrhenius {
        let rows = try temperatures.map { celsius -> (Double, Double, Double, Double, Double, Double) in
            let kelvin = try celsiusToKelvin(celsius), t = try time(celsius: celsius)
            return (celsius, kelvin, t, 1 / t, log(1 / t), 1 / kelvin)
        }
        let fit = try linearFit(x: rows.map(\.5), y: rows.map(\.4))
        return .init(rows: rows.map { (celsius: $0.0, kelvin: $0.1, time: $0.2, k: $0.3, lnK: $0.4, inverseT: $0.5) },
                     fit: fit, activationKJ: try activationEnergy(slope: fit.slope) / 1000)
    }
}

extension LabBenchDefinition {
    private static func order(_ a: Int, _ b: Int, acid: Bool) -> String? {
        let runs = KineticsModel.concentrationRuns
        return (try? KineticsModel.order(runs[a], runs[b], acid: acid)).map { String(Int($0.rounded())) }
    }

    /// 모델의 반응시간 옆에 사용자가 멈춘 판독값을 나란히 보여 줍니다(둘 다 모의·추정, 계산에는 모델 시간만 씁니다).
    private static func readingText(_ id: String, _ state: LabBenchState) -> String {
        state.inputs[KineticsModel.readingKey(id)].map { " (모델·모의·추정)\n내가 멈춘 판독 \(fixed($0, 1)) s (모의 시간 기준·추정)" } ?? ""
    }

    private static func measure(_ run: KineticsModel.Run) -> LabBenchStep {
        .init(id: run.id, title: "실험 \(run.label) · Na₂S₂O₃ \(fixed(run.thiosulfate, 2)) M + HCl \(fixed(run.acid, 1)) M(추정), 25 ℃(추정)",
              detail: "「혼합 시작」으로 초시계를 켜고, 용액이 탁해져 표시(×)가 사라지는 순간 「표시가 사라짐 · 정지」를 누릅니다. 농도는 교육용 추정값입니다.",
              needs: ["na2s2o3", "hcl", "water", "flask", "cylinder", "stopwatch", "mark"], target: "flask",
              control: KineticsModel.stopwatch(run.id, time: try? KineticsModel.time(run)))
    }

    private static func measure(celsius: Double) -> LabBenchStep {
        .init(id: "t\(Int(celsius))", title: "온도 실험 · \(Int(celsius)) ℃(추정)에서 반응시간 측정",
              detail: "Na₂S₂O₃ 0.10 M + HCl 1.0 M(추정)을 같은 농도로 두고 물중탕으로 온도를 맞춘 뒤, 「혼합 시작」과 「표시가 사라짐 · 정지」로 시간을 직접 잽니다.",
              needs: ["na2s2o3", "hcl", "water", "flask", "cylinder", "stopwatch", "mark", "thermometer", "waterbath"],
              target: "waterbath", control: KineticsModel.stopwatch("t\(Int(celsius))", time: try? KineticsModel.time(celsius: celsius)))
    }

    static let kinetics = LabBenchDefinition(
        week: 9, title: "반응속도론", scenarioRaw: "kinetics-thiosulfate",
        basis: .lecture, basisDetail: "일반 화학 실험 원리에 따른 예시 구성", estimated: true,
        items: [
            benchItem("na2s2o3", "Na₂S₂O₃ 용액", .reagent, .symbol("droplet"), .lecture),
            benchItem("hcl", "HCl 용액", .reagent, .symbol("droplet"), .lecture),
            benchItem("water", "증류수", .reagent, .symbol("droplet"), .appDefault),
            benchItem("flask", "삼각플라스크 또는 비커", .equipment, .asset("Erlenmeyer250mL"), .appDefault),
            benchItem("cylinder", "눈금실린더", .equipment, .asset("GraduatedCylinder"), .appDefault),
            benchItem("stopwatch", "초시계", .equipment, .symbol("timer"), .appDefault),
            benchItem("thermometer", "온도계", .equipment, .asset("Thermometer"), .appDefault),
            benchItem("waterbath", "물중탕", .equipment, .asset("WaterBath"), .appDefault),
            benchItem("mark", "표시(×) 종이", .equipment, .symbol("square-x"), .appDefault),
        ],
        steps: KineticsModel.concentrationRuns.map { measure($0) } + [
            benchJudge("judge-s2o3", "Na₂S₂O₃에 대한 반응차수 판정", options: ["0", "1", "2"], reference: order(0, 1, acid: false)),
            benchJudge("judge-hcl", "HCl에 대한 반응차수 판정", options: ["0", "1", "2"], reference: order(0, 4, acid: true)),
        ] + KineticsModel.temperatures.map { measure(celsius: $0) } + [
            .init(id: "k-fit", title: "온도별 k, ln k, 1/T 정리와 ln k vs 1/T 회귀",
                  detail: "rate ∝ 1/time 이므로 k(상대값) = 1/t 로 둡니다. 기울기 = −Ea/R 에서 Ea 를 계산합니다(ƒ 계산, 모의 시간 기반)."),
            benchJudge("judge-temp", "온도가 오르면 반응시간은", options: ["짧아진다", "길어진다", "변화 없다"],
                       reference: {
                           guard let low = try? KineticsModel.time(celsius: 15), let high = try? KineticsModel.time(celsius: 45)
                           else { return nil }
                           return high < low ? "짧아진다" : high > low ? "길어진다" : "변화 없다"
                       }()),
        ],
        observe: { state in
            let has = { (id: String) in state.done.contains(id) }
            var out = LabBenchRows()
            for run in KineticsModel.concentrationRuns where has(run.id) {
                guard let t = try? KineticsModel.time(run) else { continue }
                out.add(run.id, "\(run.label) Na₂S₂O₃ \(fixed(run.thiosulfate, 2)) M + HCl \(fixed(run.acid, 1)) M · 25 ℃",
                        "반응시간 \(fixed(t, 1)) s" + readingText(run.id, state))
            }
            for celsius in KineticsModel.temperatures where has("t\(Int(celsius))") {
                guard let t = try? KineticsModel.time(celsius: celsius) else { continue }
                out.add("t\(Int(celsius))", "온도 실험 · \(Int(celsius)) ℃", "반응시간 \(fixed(t, 1)) s" + readingText("t\(Int(celsius))", state))
            }
            if has("k-fit"), let result = try? KineticsModel.arrhenius() {
                out.add("k-table", "온도별 k(상대값, 1/t) · ln k · 1/T",
                        result.rows.map {
                            "\(Int($0.celsius)) ℃ (\(fixed($0.kelvin, 2)) K) · t \(fixed($0.time, 1)) s · k \(fixed($0.k, 4)) s⁻¹ · ln k \(fixed($0.lnK, 4)) · 1/T \(fixed($0.inverseT * 1000, 4))×10⁻³ K⁻¹"
                        }.joined(separator: "\n"), computed: true)
                out.add("k-fit", "ln k vs 1/T 회귀",
                        "기울기 \(fixed(result.fit.slope, 1)) K · R² \(fixed(result.fit.rSquared, 4)) · Ea = \(fixed(result.activationKJ, 1)) kJ/mol",
                        computed: true)
            }
            return out.rows
        },
        vessels: { state in
            // 혼합을 시작해 초시계가 도는 동안에는 탁도가 올라가며 표시(×)를 가립니다(모의 추정).
            if let turbidity = state.inputs[KineticsModel.turbidityKey] {
                // 맑을 때는 무색 용액 색, 탁해질수록 우윳빛으로 바뀌고 용기 밑의 표시(×)가 가려집니다.
                let clear = vesselColor(BenchLook.colorless), milky = LabBenchColor(246, 245, 240)
                return [.init(id: "mix", label: "반응 혼합물 (추정) · 혼합 중", shape: .beaker, color: clear.mixed(with: milky, turbidity),
                              colorName: turbidity >= 1 ? "우윳빛 · 표시(×)가 사라짐" : "투명에서 탁해지는 중 · 표시(×)가 보임",
                              estimated: true, itemID: "flask", turbidity: turbidity, mark: 1 - turbidity)]
            }
            // 표시가 사라진 뒤의 혼합물은 뿌옇게 흐려집니다(모의 추정).
            let measured = KineticsModel.concentrationRuns.map(\.id) + KineticsModel.temperatures.map { "t\(Int($0))" }
            guard measured.contains(where: { state.done.contains($0) }) else { return [] }
            return [.init(id: "mix", label: "반응 혼합물 (추정)", shape: .beaker, color: LabBenchColor(246, 245, 240),
                          colorName: "우윳빛 흰색", cloudy: true, estimated: true, itemID: "flask")]
        })
}
