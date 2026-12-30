import Foundation
import PDFKit
import Registry

/// Reorders, turns, deletes and extracts, which are all the same thing: a new list of pages.
struct OrganizePDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let pages = try work.edits().pages, part = work.settings["part"]?.flag ?? false
        guard !pages.isEmpty else { throw Problem("Keep at least one page.") }
        return try await work.each { input, progress in
            let document = try PDFs.open(input, name: input.lastPathComponent), result = PDFDocument(), out = work.scratch("pdf")
            guard pages != (0..<document.pageCount).map({ Edits.Page($0) }) else { throw Problem("Nothing has changed yet.") }
            for (n, wanted) in pages.enumerated() {
                try Task.checkCancellation()
                guard let page = document.page(at: wanted.source)?.copy() as? PDFPage else { throw Problem("Page \(wanted.source + 1) can't be read.") }
                page.rotation = (((page.rotation + wanted.turns * 90) % 360) + 360) % 360
                // A link to a page that was taken out would quietly carry that page along.
                for note in page.annotations where note.action is PDFActionGoTo || note.destination != nil { page.removeAnnotation(note) }
                result.insert(page, at: result.pageCount)
                progress(Double(n + 1) / Double(pages.count))
            }
            try PDFs.save(result, to: out)
            return out
        }.map { $0.named(part ? "pages" : "organized") }
    }
}

/// One thing to fill in on a PDF form.
public struct FormField: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case text(lines: Bool), tick, radio(group: String), choice([String]) }
    /// Page and position, because forms often reuse or leave out names.
    public let id: String, name: String, page: Int, kind: Kind, place: CGRect
    public var value: String

    public static func all(in file: URL) throws -> [FormField] {
        let document = try PDFs.open(file, name: file.lastPathComponent)
        return (0..<document.pageCount).flatMap { p -> [FormField] in
            guard let page = document.page(at: p) else { return [] }
            return page.annotations.enumerated().compactMap { i, note in
                guard note.type == "Widget", !note.isReadOnly else { return nil }
                let kind: Kind, value: String
                switch note.widgetFieldType {
                case .text: kind = .text(lines: note.isMultiline); value = note.widgetStringValue ?? ""
                case .button where note.widgetControlType == .checkBoxControl: kind = .tick; value = note.buttonWidgetState == .onState ? "on" : ""
                case .button where note.widgetControlType == .radioButtonControl: kind = .radio(group: note.fieldName ?? "\(p)"); value = note.buttonWidgetState == .onState ? "on" : ""
                case .choice: kind = .choice(note.choices ?? []); value = note.widgetStringValue ?? ""
                default: return nil
                }
                return FormField(id: "\(p).\(i)", name: note.fieldName ?? "", page: p, kind: kind, place: PDFs.shown(note.bounds, on: page), value: value)
            }
        }
    }
}

/// Puts in form answers, words, ticks and a signature, then makes them part of the page so nobody can change them.
struct FillPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let edits = try work.edits(), flatten = work.settings["flatten"]?.flag ?? true
        return try await work.each { input, progress in
            let document = try PDFs.open(input, name: input.lastPathComponent), out = work.scratch("pdf")
            guard !edits.fields.isEmpty || !edits.marks.isEmpty || flatten else { throw Problem("Fill something in first.") }
            var ticks: [Mark] = []
            for field in edits.fields {
                let spot = field.id.split(separator: ".").compactMap { Int($0) }
                guard spot.count == 2, let page = document.page(at: spot[0]), page.annotations.indices.contains(spot[1]) else { throw Problem("The form has changed since it was opened. Open it again.") }
                let note = page.annotations[spot[1]]
                if note.widgetFieldType == .button {
                    note.buttonWidgetState = field.value == "on" ? .onState : .offState
                    guard field.value == "on", flatten else { continue }
                    let place = PDFs.shown(note.bounds, on: page)
                    // Some forms leave out how a ticked box looks. macOS then only turns it grey, which nobody would read as a tick.
                    if Self.isBlank(place, page) {
                        var tick = Mark(.tick, [.init(place.minX + place.width * 0.2, place.minY + place.height * 0.22), .init(place.maxX - place.width * 0.2, place.maxY - place.height * 0.22)], page: spot[0])
                        tick.color = 0x111111; ticks.append(tick)
                    }
                } else { note.widgetStringValue = field.value }
            }
            let result = PDFDocument()
            for i in 0..<document.pageCount {
                try Task.checkCancellation()
                guard let page = document.page(at: i) else { throw Problem("Page \(i + 1) can't be read.") }
                let marks = (ticks + edits.marks).filter { $0.page == i }
                try autoreleasepool {
                    if flatten || !marks.isEmpty { try result.insert(PDFs.redrawn(page, adding: marks), at: i) }
                    else if let copy = page.copy() as? PDFPage { result.insert(copy, at: i) }
                }
                progress(Double(i + 1) / Double(document.pageCount))
            }
            try PDFs.save(result, to: out)
            return out
        }.map { $0.named(edits.marks.contains { $0.kind == .signature } ? "signed" : "filled in") }
    }

    /// Whether the middle of a box is one flat, light colour on the page as it will be saved.
    private static func isBlank(_ box: CGRect, _ page: PDFPage) -> Bool {
        // A page can only be drawn while it belongs to a document.
        let holder = PDFDocument()
        guard let saved = try? PDFs.redrawn(page) else { return false }
        holder.insert(saved, at: 0)
        guard let sheet = holder.page(at: 0), let image = try? PDFs.picture(of: sheet, dpi: 100) else { return false }
        let place = box.insetBy(dx: box.width * 0.2, dy: box.height * 0.2)
        let part = image.cropping(to: CGRect(x: place.minX * Double(image.width), y: place.minY * Double(image.height), width: place.width * Double(image.width), height: place.height * Double(image.height)).integral)
        guard let part, let c = CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        c.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let shades = UnsafeBufferPointer(start: data, count: part.width * part.height)
        return (shades.min() ?? 0) > 110 && (shades.max() ?? 0) - (shades.min() ?? 0) < 24
    }
}
