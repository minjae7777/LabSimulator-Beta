import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum CabinetViewMode: String, CaseIterable {
    case shelf = "선반"
    case list = "목록"
}

struct CabinetViewPicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var mode: CabinetViewMode

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                picker.pickerStyle(.menu)
            } else {
                picker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
            }
        }
        .accessibilityIdentifier("cabinet-view-mode")
    }

    private var picker: some View {
        Picker("보기 방식", selection: $mode) {
            ForEach(CabinetViewMode.allCases, id: \.self) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .labelsHidden()
    }
}

struct CabinetSearchField: View {
    @FocusState private var searching: Bool
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: DS.Space.s2) {
            Image("search").accessibilityHidden(true)
            TextField(prompt, text: $text)
                .focused($searching)
                .submitLabel(.search)
                .onSubmit { searching = false }
                .accessibilityIdentifier("cabinet-search-field")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image("circle-x")
                        .frame(minWidth: DS.Layout.minimumTarget, minHeight: DS.Layout.minimumTarget)
                }
                .accessibilityLabel("검색어 지우기")
            }
        }
        .padding(.horizontal, DS.Space.s2)
        .frame(minHeight: DS.Layout.minimumTarget)
        .background(DS.Palette.surface, in: .rect(cornerRadius: DS.Radius.md))
    }
}

#if os(iOS)
struct CabinetBrowseLayout<Item: Identifiable, Browser: View, Detail: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var selected: Item?
    @ViewBuilder let browser: (Bool) -> Browser
    @ViewBuilder let detail: (Item) -> Detail

    var body: some View {
        GeometryReader { geometry in
            let wide = !DS.Layout.isPhone && !typeSize.isAccessibilitySize
                && geometry.size.width >= DS.Layout.analysisEditorWidth + DS.Layout.sidebar
            HStack(spacing: 0) {
                browser(wide)
                    .frame(width: wide && selected != nil ? max(DS.Layout.sidebar, geometry.size.width / 3) : nil)
                    .frame(maxWidth: wide && selected != nil ? nil : .infinity)
                if wide, let selected {
                    Divider()
                    VStack(spacing: 0) {
                        HStack {
                            Spacer()
                            Button {
                                self.selected = nil
                            } label: {
                                Label("상세 닫기", systemImage: "xmark")
                                    .frame(minHeight: DS.Layout.minimumTarget)
                            }
                            .accessibilityIdentifier("cabinet-close-detail")
                        }
                        .padding(.horizontal, DS.Space.s3)
                        NavigationStack {
                            detail(selected)
                        }
                        .id(selected.id)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DS.Palette.bg)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("cabinet-side-detail")
                }
            }
        }
    }
}
#endif

private struct CabinetImageHeightKey: EnvironmentKey {
    static let defaultValue = DS.Layout.cabinetImage + DS.Space.s3
}

private extension EnvironmentValues {
    var cabinetImageHeight: CGFloat {
        get { self[CabinetImageHeightKey.self] }
        set { self[CabinetImageHeightKey.self] = newValue }
    }
}

struct CabinetSection<Item> {
    var title: String?
    let items: [Item]
}

struct CabinetShelf<Item: Identifiable, Tile: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let sections: [CabinetSection<Item>]
    var scaleArtwork = false
    @ViewBuilder let tile: (Item) -> Tile

    static func columns(for width: CGFloat, typeSize: DynamicTypeSize) -> Int {
        if typeSize.isAccessibilitySize { return 1 }
        return min(6, max(2, Int(width / DS.Layout.cabinetColumn)))
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                shelves(for: geometry.size.width, typeSize: typeSize)
            }
        }
        .background(DS.Palette.bg)
        .accessibilityElement(children: .contain)
    }

    func shelves(for viewportWidth: CGFloat, typeSize: DynamicTypeSize) -> some View {
        let width = max(0, viewportWidth - 2 * (DS.Space.s3 + DS.Space.s1))
        let columns = Self.columns(for: width, typeSize: typeSize)
        return LazyVStack(spacing: DS.Space.s3) {
            ForEach(sections.indices, id: \.self) { index in
                let section = sections[index]
                let shelfColumns = scaleArtwork ? min(columns, max(1, section.items.count)) : columns
                let cellWidth = width / CGFloat(shelfColumns)
                let artwork = scaleArtwork && !typeSize.isAccessibilitySize
                    ? min(DS.Layout.cabinetImage * 2, max(DS.Layout.cabinetImage, cellWidth * 0.7))
                    : DS.Layout.cabinetImage
                cabinet(section, columns: shelfColumns, cellWidth: cellWidth, imageHeight: artwork + DS.Space.s3)
            }
        }
        .padding(DS.Space.s3)
    }

    private func cabinet(_ section: CabinetSection<Item>, columns: Int, cellWidth: CGFloat, imageHeight: CGFloat) -> some View {
        let items = section.items
        let width = CGFloat(columns) * cellWidth
        return LazyVStack(spacing: 0) {
            if let title = section.title {
                Text(title)
                    .dsFont(DS.TypeScale.h5)
                    .foregroundStyle(DS.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(DS.Space.s2)
                    .frame(maxWidth: .infinity)
                    .background(DS.Palette.neutral300)
            }
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(items[start..<min(start + columns, items.count)]) { item in
                        tile(item).frame(width: cellWidth)
                            .environment(\.cabinetImageHeight, imageHeight)
                    }
                }
                .frame(width: width, alignment: .leading)
                .background(alignment: .top) {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [DS.Palette.neutral400, DS.Palette.surface],
                                       startPoint: .top, endPoint: .bottom)
                            .overlay {
                                LinearGradient(colors: [DS.Palette.divider, .clear, .clear, DS.Palette.divider],
                                               startPoint: .leading, endPoint: .trailing)
                            }
                            .frame(height: imageHeight)
                        LinearGradient(colors: [DS.Palette.neutral400, DS.Palette.neutral600],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: DS.Space.s1)
                    }
                    .accessibilityHidden(true)
                }
                .background(DS.Palette.neutral100)
                DS.Palette.neutral600.frame(height: DS.Space.s1)
                    .accessibilityHidden(true)
            }
        }
        .padding(DS.Space.s1)
        .background(DS.Palette.neutral600, in: RoundedRectangle(cornerRadius: DS.Radius.lg))
        .dsShadow(DS.Shadow.md)
    }
}

struct CabinetTile: View {
    @Environment(\.cabinetImageHeight) private var imageHeight
    let name: String
    var subtitle: String? = nil
    var needsConfirmation = false
    let imageName: String
    let fallbackIcon: String
    var footprint: CGFloat = DS.Space.s8
    var showsBottleLabel = false

    var spokenLabel: String {
        [name, subtitle, needsConfirmation ? "확인 필요" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let size = min(geometry.size.width, imageHeight - DS.Space.s3)
                ZStack(alignment: .bottom) {
                    Ellipse().fill(DS.Shadow.lg.color)
                        .frame(width: min(footprint, size), height: DS.Space.s1)
                        .blur(radius: DS.Shadow.sm.radius)
                        .offset(y: -DS.Radius.sm)
                    if let thumbnail {
                        thumbnail.resizable().scaledToFit()
                            .frame(width: size, height: size)
                            .overlay {
                                if showsBottleLabel, let subtitle {
                                    Text(subtitle)
                                        .dsFont(DS.TypeScale.tag.size(size * 0.075).weight(.semibold), scales: false)
                                        .foregroundStyle(DS.Palette.neutral900)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.6)
                                        .frame(width: size * 0.34)
                                        // Align with the unprinted face at y=168 in the 256-point bottle artwork.
                                        .offset(y: size * (40.0 / 256))
                                }
                            }
                            .offset(y: size * DS.Layout.cabinetImageBottom / DS.Layout.cabinetImage)
                    } else {
                        Image(fallbackIcon)
                            .symbolRenderingMode(.hierarchical)
                            .resizable().scaledToFit()
                            .foregroundStyle(DS.Palette.textLabel)
                            .frame(width: DS.Space.s8, height: DS.Space.s8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .frame(height: imageHeight)
            .accessibilityHidden(true)

            VStack(spacing: DS.Space.s1) {
                Text(name).dsFont(DS.TypeScale.h5)
                if let subtitle {
                    Text(subtitle).dsFont(DS.TypeScale.caption).foregroundStyle(DS.Palette.textLabel)
                }
                if needsConfirmation {
                    Text("확인 필요")
                        .dsFont(DS.TypeScale.tag)
                        .foregroundStyle(DS.Palette.accent800)
                        .padding(.horizontal, DS.Space.s1)
                        .padding(.vertical, DS.Space.tagY)
                        .background(DS.Palette.accent100, in: RoundedRectangle(cornerRadius: DS.Radius.md))
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DS.Space.s1)
            .padding(.vertical, DS.Space.s2)
            .padding(.top, DS.Space.s1)
            .frame(maxWidth: .infinity, minHeight: DS.Layout.minimumTarget, alignment: .top)
        }
        .foregroundStyle(DS.Palette.text)
        .contentShape(Rectangle())
    }

    private var thumbnail: Image? {
        #if os(macOS)
        NSImage(named: imageName).map(Image.init(nsImage:))
        #else
        UIImage(named: imageName).map(Image.init(uiImage:))
        #endif
    }
}
