import SwiftUI

enum ReagentCabinetRoom: String, CaseIterable {
    case all, acidBase, indicators, redox, general

    var title: String {
        switch self {
        case .all: "전체 시약"
        case .acidBase: "산·염기 실험"
        case .indicators: "지시약"
        case .redox: "산화·환원 실험"
        case .general: "일반 시약"
        }
    }

    var icon: String {
        switch self {
        case .all: "layout-grid"
        case .acidBase: "droplets"
        case .indicators: "palette"
        case .redox: "arrow-left-right"
        case .general: "flask-conical"
        }
    }

    func contains(_ reagent: Reagent) -> Bool {
        if self == .all { return true }
        let room: Self
        if reagent.indicator != nil {
            room = .indicators
        } else {
            room = switch reagent.id {
            case "naoh", "hcl", "sulfuric-acid", "acetic-acid", "sodium-acetate", "khp": .acidBase
            case "kmno4", "hydrogen-peroxide", "sodium-oxalate": .redox
            default: .general
            }
        }
        return self == room
    }
}

struct ReagentCabinetChooser: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let reagents: [Reagent]
    let open: (ReagentCabinetRoom) -> Void

    var body: some View {
        GeometryReader { geometry in
            #if os(iOS)
            let wideTablet = !DS.Layout.isPhone && !typeSize.isAccessibilitySize
                && geometry.size.width >= DS.Layout.analysisEditorWidth
            #else
            let wideTablet = false
            #endif
            let doorHeight = wideTablet
                ? min(DS.Layout.cabinetImage * 2, geometry.size.width / 6)
                : DS.Space.s8 * 2
            let narrowColumns = [typeSize.isAccessibilitySize ? GridItem(.flexible()) :
                GridItem(.adaptive(minimum: DS.Layout.cabinetColumn), spacing: DS.Space.s3)]
            #if os(iOS)
            let columns = wideTablet
                ? Array(repeating: GridItem(.flexible(), spacing: DS.Space.s3), count: 3)
                : narrowColumns
            #else
            let columns = narrowColumns
            #endif
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.s3) {
                    Text("어떤 시약장을 열까요?")
                        .dsFont(DS.TypeScale.h2)
                        .accessibilityAddTraits(.isHeader)
                    Text("실험에서 쓰는 역할로 찾아보세요. 실제 위치는 보관 관리에서 확인할 수 있어요.")
                        .dsFont(DS.TypeScale.body)
                        .foregroundStyle(DS.Palette.textLabel)
                    LazyVGrid(columns: columns, spacing: DS.Space.s3) {
                        ForEach(ReagentCabinetRoom.allCases, id: \.self) { room in
                            let count = reagents.count(where: room.contains)
                            if count > 0 {
                                Button { open(room) } label: {
                                    VStack(alignment: .leading, spacing: DS.Space.s1) {
                                        CabinetDoors(opening: 0)
                                            .frame(height: doorHeight)
                                            .overlay {
                                                Image(room.icon)
                                                    .font(wideTablet ? .largeTitle : .title2)
                                                    .symbolRenderingMode(.hierarchical)
                                                    .foregroundStyle(DS.Palette.text)
                                                    .padding(DS.Space.s2)
                                                    .background(DS.Palette.surface, in: Circle())
                                            }
                                            .accessibilityHidden(true)
                                        Text(room.title).dsFont(wideTablet ? DS.TypeScale.h4 : DS.TypeScale.h5)
                                        Text("\(count)종").dsFont(wideTablet ? DS.TypeScale.body : DS.TypeScale.caption)
                                            .foregroundStyle(DS.Palette.textLabel)
                                    }
                                    .padding(DS.Space.s2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(room.title), \(count)종")
                                .accessibilityIdentifier("reagent-room-\(room.rawValue)")
                            }
                        }
                    }
                }
                .padding(DS.Space.s3)
            }
        }
        .accessibilityIdentifier("reagent-cabinet-chooser")
    }
}

/// Both the sliding panels and the shelf perspective follow the same transition.
struct ReagentCabinetArrival: ViewModifier, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.88 + 0.12 * progress)
            .rotation3DEffect(.degrees(-18 * (1 - progress)), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
            .overlay {
                CabinetDoors(opening: progress)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .clipped()
    }
}

struct CabinetDoors: View {
    var opening: Double

    var body: some View {
        GeometryReader { geometry in
            let half = geometry.size.width / 2
            HStack(spacing: 0) {
                panel(handle: .trailing).offset(x: -half * opening)
                panel(handle: .leading).offset(x: half * opening)
            }
        }
        .clipped()
    }

    private func panel(handle: Alignment) -> some View {
        Rectangle()
            .fill(.linearGradient(colors: [DS.Palette.neutral400, DS.Palette.surface, DS.Palette.neutral300],
                                  startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { Rectangle().strokeBorder(DS.Palette.neutral600, lineWidth: DS.Radius.md) }
            .overlay(alignment: handle) {
                Capsule().fill(DS.Palette.neutral600)
                    .frame(width: DS.Radius.lg, height: DS.Space.s4)
                    .padding(DS.Space.s2)
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(DS.Palette.neutral600).frame(height: DS.Radius.md)
            }
    }
}
