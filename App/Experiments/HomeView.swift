import SwiftUI

struct HomeView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var filter = Filter.all
    let schedules: [ExperimentSchedule]
    let now: Date
    let editDate: (ExperimentSchedule) -> Void
    let open: (Int) -> Void
    let rehearse: (Int) -> Void

    private enum Filter: String, CaseIterable {
        case all = "전체", completed = "완료", upcoming = "예정"
    }

    private var filtered: [ExperimentSchedule] {
        switch filter {
        case .all: schedules
        case .completed: schedules.filter { $0.status == .completed }
        case .upcoming: schedules.filter { $0.status != .completed }
        }
    }

    var body: some View {
        let next = ExperimentSchedule.next(in: schedules)
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.s6) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        heading
                        Spacer(minLength: DS.Space.s3)
                        todayLabel
                    }
                    VStack(alignment: .leading, spacing: DS.Space.s1) {
                        heading
                        todayLabel
                    }
                }
                if let next { featured(next) }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        gridTitle
                        Spacer(minLength: DS.Space.s3)
                        filters
                    }
                    VStack(alignment: .leading, spacing: DS.Space.s2) {
                        gridTitle
                        filters
                    }
                }
                if filtered.isEmpty {
                    ContentUnavailableView("표시할 실험이 없습니다", image: "calendar")
                } else {
                    LazyVGrid(columns: [GridItem(typeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: DS.Layout.experimentCard),
                                                 spacing: DS.Space.s3, alignment: .top)],
                              spacing: DS.Space.s3) {
                        ForEach(filtered) { schedule in
                            Button { open(schedule.id) } label: { card(schedule, isNext: schedule.id == next?.id) }
                                .buttonStyle(.plain)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(schedule.experiment.title), \(schedule.spokenDateLabel), \(schedule.status.rawValue)")
                                .accessibilityIdentifier("experiment-card-\(schedule.id)")
                        }
                    }
                }
            }
            .padding(typeSize.isAccessibilitySize ? DS.Space.s3 : DS.Space.s6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.Palette.bg)
        .foregroundStyle(DS.Palette.text)
    }

    private var heading: some View {
        Text("홈").dsFont(DS.TypeScale.h1).accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("destination-home")
    }

    private var todayLabel: some View {
        Text(ExperimentSchedule.headerDate(now)).dsFont(DS.TypeScale.body)
            .foregroundStyle(DS.Palette.textLabel)
    }

    private var gridTitle: some View {
        VStack(alignment: .leading, spacing: DS.Space.s1) {
            Text("실험 목록").dsFont(DS.TypeScale.h3).accessibilityAddTraits(.isHeader)
            Text("\(schedules.filter { $0.status == .completed }.count) / \(schedules.count) 완료")
                .dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
        }
    }

    @ViewBuilder private var filters: some View {
        if typeSize.isAccessibilitySize { filterPicker.pickerStyle(.menu) }
        else { filterPicker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false) }
    }

    private var filterPicker: some View {
        Picker("실험 상태", selection: $filter) {
            ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
    }

    private func featured(_ schedule: ExperimentSchedule) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s3) {
            Text("다음 실험").dsFont(DS.TypeScale.button).foregroundStyle(DS.Palette.accent700)
            let layout = DS.Layout.isPhone || typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s2))
                : AnyLayout(HStackLayout(alignment: .center, spacing: DS.Space.s3))
            layout {
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    Text("\(schedule.experiment.title)")
                        .dsFont(DS.TypeScale.h2).accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(schedule.dateLabel, image: "calendar")
                        .dsFont(DS.TypeScale.body).foregroundStyle(DS.Palette.textLabel)
                    if DS.Layout.isPhone { ExperimentStatusBadge(status: schedule.status) }
                    if let subtitle = schedule.experiment.subtitle {
                        Text(subtitle).dsFont(DS.TypeScale.body).foregroundStyle(DS.Palette.textLabel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let countdown = schedule.countdown {
                    Text(countdown).dsFont(DS.TypeScale.countdown).foregroundStyle(DS.Palette.accent700)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if DS.Layout.isPhone {
                VStack(alignment: .leading, spacing: DS.Space.s2) { featuredActions(schedule) }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DS.Space.s2) { featuredActions(schedule) }.fixedSize()
                    VStack(alignment: .leading, spacing: DS.Space.s2) { featuredActions(schedule) }
                }
            }
        }
        .symbolRenderingMode(.hierarchical)
        .padding(DS.Space.s4)
        .background(DS.Palette.surface, in: .rect(cornerRadius: DS.Radius.lg))
        .dsShadow(DS.Shadow.sm)
    }

    @ViewBuilder
    private func featuredActions(_ schedule: ExperimentSchedule) -> some View {
        if DS.Layout.isPhone {
            Button { open(schedule.id) } label: {
                Label("실험 상세", image: "arrow-right")
                    .frame(maxWidth: .infinity, minHeight: DS.Layout.minimumTarget)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("home-next-experiment")
        }
        if schedule.date == nil {
            let date = Button { editDate(schedule) } label: {
                Label("실험일 지정", image: "calendar-plus")
                    .frame(minHeight: DS.Layout.isPhone ? DS.Layout.minimumTarget : nil)
            }
            .accessibilityIdentifier("home-schedule-date")
            if DS.Layout.isPhone {
                date.buttonStyle(.bordered)
            } else {
                date.foregroundStyle(DS.Palette.bg).buttonStyle(.borderedProminent)
            }
        }
        RehearsalButton(experiment: schedule.experiment) { rehearse(schedule.id) }
    }

    private func card(_ schedule: ExperimentSchedule, isNext: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            ExperimentStatusBadge(status: schedule.status)
            Text(schedule.experiment.title).dsFont(DS.TypeScale.cardTitle)
            if let subtitle = schedule.experiment.subtitle {
                Text(subtitle).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
            }
            Spacer(minLength: 0)
            Label(schedule.dateLabel, image: "calendar")
                .dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
        }
        .symbolRenderingMode(.hierarchical)
        .fixedSize(horizontal: false, vertical: true)
        .padding(DS.Space.s3)
        .frame(maxWidth: .infinity, minHeight: DS.Layout.experimentCardHeight, alignment: .topLeading)
        .background(DS.Palette.surface, in: .rect(cornerRadius: DS.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.lg)
            .strokeBorder(isNext ? DS.Palette.accent : DS.Palette.divider))
        .contentShape(Rectangle())
    }

}
