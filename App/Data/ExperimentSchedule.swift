import Foundation

struct ExperimentSchedule: Identifiable {
    enum Status: String {
        case completed = "완료"
        case today = "오늘"
        case rehearsed = "리허설 완료"
        case planned = "예정"
    }

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    private static let catalogFormatter = formatter("yyyy-MM-dd")
    private static let displayFormatter = formatter("yyyy. MM. dd.(EEE)")
    private static let spokenFormatter = formatter("yyyy년 M월 d일 EEEE")
    private static let headerFormatter = formatter("M월 d일 EEEE")

    let experiment: Experiment
    let date: Date?
    let daysAway: Int?
    let status: Status
    var id: Int { experiment.week }

    init(_ experiment: Experiment, scheduledDate: Date? = nil, rehearsalCompletedAt: Date? = nil,
         useCatalogDate: Bool = true, now: Date) {
        self.experiment = experiment
        date = scheduledDate ?? (useCatalogDate ? experiment.date.flatMap(Self.catalogFormatter.date(from:)) : nil)
        let calendar = Self.calendar
        daysAway = date.flatMap {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: $0)).day
        }
        if let daysAway, daysAway < 0 {
            status = .completed
        } else if daysAway == 0 {
            status = .today
        } else {
            status = rehearsalCompletedAt == nil ? .planned : .rehearsed
        }
    }

    var dateLabel: String { date.map(Self.displayFormatter.string(from:)) ?? "실험일 미정" }

    var spokenDateLabel: String { date.map(Self.spokenFormatter.string(from:)) ?? dateLabel }

    var countdown: String? {
        guard let daysAway, daysAway >= 0 else { return nil }
        return daysAway == 0 ? "D-day" : "D-\(daysAway)"
    }

    static func next(in schedules: [Self]) -> Self? {
        schedules.filter { ($0.daysAway ?? 0) > 0 }.min {
            ($0.daysAway ?? 0, $0.id) < ($1.daysAway ?? 0, $1.id)
        } ?? schedules.filter { $0.status != .completed }.min { $0.id < $1.id }
    }

    static func headerDate(_ date: Date) -> String { headerFormatter.string(from: date) }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }
}
