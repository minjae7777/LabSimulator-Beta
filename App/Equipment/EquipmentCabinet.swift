import RealityKit
import SwiftUI

struct EquipmentItem: Hashable, Identifiable {
    let id: String
    let name: String
    let glassParts: [String]

    init(id: String, name: String, glassParts: [String] = []) {
        self.id = id
        self.name = name
        self.glassParts = glassParts
    }

    var cabinetFootprint: CGFloat {
        switch id {
        case "Burette", "VolumetricPipette10mL", "Pipette", "Dropper", "Funnel", "Thermometer", "TestTube":
            DS.Space.s2
        case "VolumetricFlask50mL", "VolumetricFlask100mL":
            DS.Space.s4
        default:
            DS.Space.s8
        }
    }

    static let catalog: [(title: String, icon: String, items: [EquipmentItem])] = [
        ("적정대", "flask-conical", [
            .init(id: "Burette", name: "뷰렛 25 mL", glassParts: ["GlassTube", "ValveHousing", "Nozzle"]),
            .init(id: "BuretteStand", name: "뷰렛 스탠드"),
            .init(id: "Erlenmeyer250mL", name: "삼각플라스크 250 mL", glassParts: ["GlassBody"])
        ]),
        ("부피 측정·이송", "droplet", [
            .init(id: "VolumetricPipette10mL", name: "부피피펫 10 mL", glassParts: ["GlassBody"]),
            .init(id: "Pipette", name: "피펫", glassParts: ["GraduatedGlass"]),
            .init(id: "VolumetricFlask50mL", name: "부피플라스크 50 mL", glassParts: ["GlassBody"]),
            .init(id: "VolumetricFlask100mL", name: "부피플라스크 100 mL", glassParts: ["GlassBody"]),
            .init(id: "GraduatedCylinder", name: "메스실린더", glassParts: ["GlassBody", "HexFoot"]),
            .init(id: "Dropper", name: "스포이드", glassParts: ["GlassTube"]),
            .init(id: "Beaker", name: "비커", glassParts: ["GlassBody"]),
            .init(id: "WashBottle", name: "세척병")
        ]),
        ("계량·여과·건조", "scale", [
            .init(id: "WeighingDish", name: "웨잉디쉬"),
            .init(id: "ElectronicBalance", name: "전자저울"),
            .init(id: "AnalyticalBalance", name: "정밀저울(분석저울)"),
            .init(id: "FilterPaper", name: "여과지"),
            .init(id: "Funnel", name: "깔때기", glassParts: ["FunnelGlass"]),
            .init(id: "VacuumFlask", name: "감압여과 장치(흡인병)",
                  glassParts: ["HeavyWallGlass", "Sidearm", "HoseBarb0", "HoseBarb1", "HoseBarb2"]),
            .init(id: "RubberTubing", name: "고무관"),
            .init(id: "Stopper", name: "마개"),
            .init(id: "DryingOven", name: "건조오븐")
        ]),
        ("가열·냉각·열량 측정", "thermometer-line", [
            .init(id: "Thermometer", name: "온도계", glassParts: ["GlassStem"]),
            .init(id: "HotplateStirrer", name: "가열교반기(핫플레이트 스터러)"),
            .init(id: "MagneticStirBar", name: "마그네틱 바"),
            .init(id: "Calorimeter", name: "간이 열량계"),
            .init(id: "IceBath", name: "얼음중탕"),
            .init(id: "OilBath", name: "오일중탕"),
            .init(id: "WaterBath", name: "수조")
        ]),
        ("소도구·보호구", "glasses", [
            .init(id: "TestTube", name: "시험관", glassParts: ["GlassBody"]),
            .init(id: "TestTubeRack", name: "시험관대"),
            .init(id: "LabSpatula", name: "약수저"),
            .init(id: "MortarAndPestle", name: "막자사발"),
            .init(id: "SafetyGoggles", name: "보안경"),
            .init(id: "HeatResistantGloves", name: "내열장갑")
        ])
    ]
}

struct EquipmentCabinet: View {
    @State private var selected: EquipmentItem?
    @State private var search = ""
    @State private var mode = DS.Layout.isPhone ? CabinetViewMode.list : .shelf

    static func filtered(search: String) -> [(title: String, icon: String, items: [EquipmentItem])] {
        let query = search.filter { !$0.isWhitespace }
        guard !query.isEmpty else { return EquipmentItem.catalog }
        return EquipmentItem.catalog.compactMap { section in
            let items = section.items.filter {
                $0.name.filter { !$0.isWhitespace }.localizedCaseInsensitiveContains(query)
                    || $0.id.localizedCaseInsensitiveContains(query)
            }
            return items.isEmpty ? nil : (section.title, section.icon, items)
        }
    }

    var body: some View {
        #if os(iOS)
        CabinetBrowseLayout(selected: $selected, browser: cabinet) { item in
            EquipmentDetail(item: item, inline: true)
        }
        #else
        cabinet(inline: false).searchable(text: $search, prompt: "기구 이름 또는 용량")
        #endif
    }

    private func cabinet(inline: Bool) -> some View {
        let sections = Self.filtered(search: search)
        return VStack(spacing: 0) {
            #if os(iOS)
            CabinetSearchField(prompt: "기구 이름 또는 용량", text: $search)
                .padding(.horizontal, DS.Space.s3)
                .padding(.top, DS.Space.s2)
            #endif
            CabinetViewPicker(mode: $mode)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DS.Space.s3)
            Divider()

            if sections.isEmpty {
                if DS.Layout.isPhone {
                    ContentUnavailableView {
                        Label("표시할 기구가 없습니다", image: "search")
                    } actions: {
                        Button("검색어 지우기") { search = "" }
                    }
                    .accessibilityIdentifier("cabinet-empty")
                } else {
                    ContentUnavailableView.search(text: search)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("cabinet-empty")
                }
            } else if mode == .shelf {
                let icons = Dictionary(uniqueKeysWithValues: sections.flatMap { section in
                    section.items.map { ($0.id, section.icon) }
                })
                CabinetShelf(sections: sections.map { CabinetSection(title: $0.title, items: $0.items) }) { item in
                    let tile = CabinetTile(name: item.name, imageName: item.id, fallbackIcon: icons[item.id] ?? "box",
                                           footprint: item.cabinetFootprint)
                    equipmentLink(item, inline: inline) { tile }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tile.spokenLabel)
                }
                .accessibilityIdentifier("cabinet-shelf")
            } else {
                List {
                    ForEach(sections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.items) { item in
                                equipmentLink(item, inline: inline) {
                                    Label(item.name, image: section.icon)
                                        .dsFont(DS.TypeScale.body)
                                        .symbolRenderingMode(.hierarchical)
                                        .frame(minHeight: DS.Layout.isPhone ? DS.Layout.minimumTarget : nil)
                                }
                            }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .accessibilityIdentifier("cabinet-list")
            }
        }
        .background(DS.Palette.bg)
        .accessibilityElement(children: .contain)
        .navigationTitle("기구장")
        #if os(iOS)
        .navigationBarTitleDisplayMode(DS.Layout.isPhone ? .inline : .automatic)
        #endif
        .accessibilityIdentifier("destination-equipment")
    }

    @ViewBuilder private func equipmentLink<Label: View>(
        _ item: EquipmentItem, inline: Bool, @ViewBuilder label: () -> Label
    ) -> some View {
        if inline {
            Button { selected = item } label: {
                label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .background(selected?.id == item.id ? DS.Palette.accentTint : .clear)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected?.id == item.id ? .isSelected : [])
            .accessibilityIdentifier("equipment-\(item.id)")
        } else {
            NavigationLink(value: RootView.Route.equipment(item), label: label)
                .accessibilityIdentifier("equipment-\(item.id)")
        }
    }
}

struct EquipmentDetail: View {
    @Environment(FlaskReleaseCache.self) private var releaseCache
    let item: EquipmentItem
    var inline = false
    @State private var loaded: Bool?
    @State private var showsModel = false
    @State private var angle = 0

    private var remoteURL: URL? {
        item.id == FlaskReleaseCache.modelID ? releaseCache.modelURL : nil
    }

    var body: some View {
        Group {
            if DS.Layout.isPhone {
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.s3) {
                        Text(item.name).dsFont(DS.TypeScale.h3).accessibilityAddTraits(.isHeader)
                        Image(item.id)
                            .resizable().scaledToFit()
                            .frame(height: DS.Layout.cabinetImage)
                            .accessibilityHidden(true)
                        Button(showsModel ? "3D 모델 닫기" : "3D 모델 열기", image: .box) {
                            showsModel.toggle()
                        }
                        .frame(minHeight: DS.Layout.minimumTarget)
                        .accessibilityIdentifier("equipment-show-model")
                        if showsModel { model.frame(minHeight: DS.Layout.cabinetImage * 3) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Space.s4)
                }
            } else {
                model.padding(DS.Space.s4)
            }
        }
        .navigationTitle(item.name)
    }

    private var model: some View {
        let url = remoteURL
        return VStack(spacing: DS.Space.s3) {
            if inline {
                Text(item.name).dsFont(DS.TypeScale.h4).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            RealityView { content in
                loaded = nil
                content.camera = .virtual
                let model = await LabBenchScene.load(item.id, glassParts: item.glassParts, remoteURL: url)
                guard !Task.isCancelled else { return }
                guard let model else {
                    loaded = false
                    return
                }
                let bounds = model.visualBounds(relativeTo: nil)
                let longest = max(bounds.extents.x, bounds.extents.y, bounds.extents.z)
                guard longest.isFinite, longest > 0 else {
                    loaded = false
                    return
                }
                let centered = Entity()
                centered.name = "EquipmentPreview"
                centered.addChild(model)
                model.position -= bounds.center
                let scale = 1.5 / longest
                centered.scale = [scale, scale, scale]
                centered.orientation = previewOrientation
                content.add(centered)
                content.cameraTarget = centered

                let light = DirectionalLight()
                light.light.intensity = 1200
                light.look(at: .zero, from: [0.6, 1.2, 0.9], relativeTo: nil)
                content.add(light)
                loaded = true
            } update: { content in
                content.entities.first { $0.name == "EquipmentPreview" }?.orientation = previewOrientation
            }
            .id(url)
            .realityViewCameraControls(.orbit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RadialGradient(colors: [DS.Palette.neutral300, DS.Palette.surface],
                               center: .center, startRadius: 0, endRadius: 520)
            }
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg))
            .overlay {
                if loaded == false {
                    ContentUnavailableView("3D 모델을 불러오지 못했습니다", image: "box")
                } else if loaded == nil {
                    ProgressView("3D 모델 불러오는 중")
                }
            }
            .accessibilityLabel(loaded == true ? "기구 3D 모델" : loaded == false
                                ? "3D 모델을 불러오지 못했습니다" : "3D 모델 불러오는 중")

            if loaded == true {
                if inline {
                    HStack(spacing: DS.Space.s2) {
                        rotationButton("왼쪽으로 회전", icon: "rotate-ccw-square", delta: -45)
                        rotationButton("오른쪽으로 회전", icon: "rotate-cw-square", delta: 45)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("기구 회전")
                    .accessibilityValue("\(angle)도")
                    .accessibilityIdentifier("equipment-rotation")
                }
                Text("드래그해서 기구를 여러 방향에서 살펴보세요.")
                    .dsFont(DS.TypeScale.caption)
                    .foregroundStyle(DS.Palette.textMuted)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("equipment-preview-ready")
            }
        }
    }

    private var previewOrientation: simd_quatf {
        simd_quatf(angle: Float(angle) * .pi / 180, axis: [0, 1, 0])
            * simd_quatf(angle: 0.45, axis: [1, 0, 0])
    }

    private func rotationButton(_ title: String, icon: String, delta: Int) -> some View {
        Button { angle = (angle + delta + 360) % 360 } label: {
            Label(title, image: icon).labelStyle(.iconOnly)
                .frame(minWidth: DS.Layout.minimumTarget, minHeight: DS.Layout.minimumTarget)
        }
        .accessibilityLabel(title)
    }
}
