import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct AnalysisPNG: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

enum AnalysisTransfer {
    static func copy(_ table: AnalysisReportTable, to pasteboard: AnalysisPasteboard = .general) -> Bool {
        let html = Data(table.html.utf8)
        #if os(macOS)
        let item = NSPasteboardItem()
        guard item.setData(html, forType: .html), item.setData(table.rtf, forType: .rtf),
              item.setString(table.plainText, forType: .string) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
        #else
        pasteboard.items = [[UTType.html.identifier: html, UTType.rtf.identifier: table.rtf,
                             UTType.utf8PlainText.identifier: table.plainText]]
        return true
        #endif
    }

    static func copyText(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    static func png<V: View>(_ view: V) -> AnalysisPNG? {
        let renderer = ImageRenderer(content: view
            .frame(width: DS.Layout.analysisExportWidth)
            .fixedSize(horizontal: false, vertical: true)
            .background(.white)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large))
        renderer.scale = 2
        #if os(macOS)
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        #else
        guard let data = renderer.uiImage?.pngData() else { return nil }
        #endif
        return AnalysisPNG(data: data)
    }
}

#if os(macOS)
typealias AnalysisPasteboard = NSPasteboard
#else
typealias AnalysisPasteboard = UIPasteboard
#endif

struct AnalysisTableView: View {
    let report: AnalysisReportTable
    var export = false
    var scrollGrid = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text(report.caption).font(.headline)
            if scrollGrid {
                ScrollView(.horizontal) { grid.fixedSize(horizontal: true, vertical: false) }
            } else {
                grid
            }
            ForEach(report.notes, id: \.self) { note in Text(note).font(.caption) }
        }
        .padding(DS.Space.s3)
        .foregroundStyle(export ? .black : DS.Palette.text)
        .background(export ? .white : DS.Palette.bg)
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(report.headings.enumerated()), id: \.offset) { _, heading in
                    cell(heading, heading: true)
                }
            }
            ForEach(Array(report.rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    if row.section {
                        cell(row.cells[0], heading: true).gridCellColumns(report.headings.count)
                    } else {
                        ForEach(Array(row.cells.enumerated()), id: \.offset) { _, value in cell(value, heading: false) }
                    }
                }
            }
        }
    }

    private func cell(_ value: String, heading: Bool) -> some View {
        Text(value).font(.system(size: DS.Layout.analysisReportFont, weight: heading ? .semibold : .regular))
            .multilineTextAlignment(.center)
            .padding(DS.Space.s2)
            .frame(maxWidth: .infinity)
            .background(heading ? (export ? DS.Palette.reportHeader : DS.Palette.surface) : .clear)
            .overlay(Rectangle().strokeBorder(export ? .black : DS.Palette.divider, lineWidth: 0.5))
    }
}
