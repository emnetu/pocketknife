import AppKit
import Core
import ImageIO
import QuickLookThumbnailing
import Registry
import SwiftUI

/// What each file would become with the settings as they are now, worked out for real in the background.
@MainActor final class Rehearsals: ObservableObject {
    /// Films and recordings are only planned, so those have a size and no file.
    struct Outcome: Equatable { let file: URL?, size: Int64, note: String? }
    /// `least` is the size that would work, in megabytes, when the one asked for can't.
    struct Entry { var outcome: Outcome? = nil, fresh = false, problem: String? = nil, least: Double? = nil }
    @Published private(set) var entries: [URL: Entry] = [:]
    /// The same file in every format the tool offers, so the choice can be made by looking.
    @Published private(set) var formats: [String: Int64] = [:]
    /// Formats still being tried, which show a quiet placeholder.
    @Published private(set) var trying: Set<String> = []

    private struct Key: Hashable { let file: URL, settings: SettingValues }
    private var known: [Key: Outcome] = [:]
    private var task: Task<Void, Never>?
    private let space = FileManager.default.temporaryDirectory.appendingPathComponent("rehearsal-\(UUID().uuidString)", isDirectory: true)
    deinit { task?.cancel(); try? FileManager.default.removeItem(at: space) }

    /// Pictures and short documents are quick enough to try. Films, sound and anything huge are not.
    static func suits(_ tool: Tool, _ files: [URL]) -> Bool {
        if plans(tool) { return !files.isEmpty }
        guard tool.engine == .apple, !tool.joins, !tool.needsWords, !tool.settings.contains(where: \.isSecret), !["searchable-pdf", "burn-subtitles", "pdf-to-images", "split-pdf", "unzip", "zip"].contains(tool.id) else { return false }
        return !files.isEmpty && files.allSatisfy { [.image, .pdf, .document].contains(FileKind(url: $0)) && $0.bytes < 60_000_000 }
    }
    /// The size is known from the length of the film or recording, without making it.
    static func plans(_ tool: Tool) -> Bool { tool.sizeSetting != nil && tool.engine == .ffmpeg }
    /// Enough of a big batch to be useful without keeping the fans on.
    static let limit = 24
    /// How many files it's quick enough to try in every format.
    static let few = 8

    func update(_ tool: Tool, _ files: [URL], _ settings: SettingValues) {
        task?.cancel()
        guard Self.suits(tool, files) else { entries = [:]; return }
        let files = Array(files.prefix(Self.limit))
        entries = entries.filter { files.contains($0.key) }
        var left: [URL] = []
        for file in files {
            if let done = known[Key(file: file, settings: settings)] { entries[file] = Entry(outcome: done, fresh: true) }
            else { entries[file, default: Entry()].fresh = false; entries[file]?.problem = nil; entries[file]?.least = nil; left.append(file) }
        }
        let options: [Setting.Option] = if files.count <= Self.few, case .choice(let all)? = tool.settings.first(where: { $0.id == "format" })?.control { all } else { [] }
        if options.isEmpty || formatsFor != files { formats = [:]; formatsFor = files }
        trying = Set(options.map(\.id)).subtracting(formats.keys)
        task = Task { [weak self] in
            // A moving slider asks many times a second, and so does typing a size. Only where it rests is worth the work.
            try? await Task.sleep(for: .milliseconds(tool.sizeSetting == nil ? 90 : 350))
            if Task.isCancelled { return }
            await withTaskGroup(of: Void.self) { group in
                for (i, file) in left.enumerated() {
                    if i >= 3 { await group.next() }
                    if Task.isCancelled { return }
                    group.addTask { await self?.make(tool, file, settings) }
                }
            }
            for option in options {
                if Task.isCancelled { return }
                var other = settings; other["format"] = .text(option.id)
                let settings = other
                // The same files the button would work on: in a batch, one already in this format stays as it is.
                let these = files.count > 1 && tool.id.hasPrefix("convert-") ? files.filter { Format(rawValue: option.id)?.matches($0.pathExtension) != true } : files
                let sizes = await withTaskGroup(of: Int64?.self) { group in
                    for file in these { group.addTask { await self?.size(tool, file, settings) } }
                    var all: [Int64?] = []; for await one in group { all.append(one) }; return all
                }
                if Task.isCancelled { return }
                withAnimation(.easeOut(duration: 0.2)) { if !sizes.isEmpty, !sizes.contains(nil) { self?.formats[option.id] = sizes.reduce(0) { $0 + ($1 ?? 0) } }; self?.trying.remove(option.id) }
            }
        }
    }
    private var formatsFor: [URL] = []

    private func make(_ tool: Tool, _ file: URL, _ settings: SettingValues) async {
        do {
            let outcome = try await attempt(tool, file, settings)
            guard !Task.isCancelled else { return }
            withAnimation(Theme.quick) { entries[file] = Entry(outcome: outcome, fresh: true) }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            entries[file] = Entry(outcome: nil, fresh: true, problem: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription, least: (error as? CantReach)?.least)
        }
    }
    private func size(_ tool: Tool, _ file: URL, _ settings: SettingValues) async -> Int64? { try? await attempt(tool, file, settings).size }

    private func attempt(_ tool: Tool, _ file: URL, _ settings: SettingValues) async throws -> Outcome {
        let key = Key(file: file, settings: settings)
        if let done = known[key] { return done }
        if Self.plans(tool) {
            guard let plan = try await Rehearsal.forecast(tool, file, settings) else { throw Problem("There’s nothing to do.") }
            let outcome = Outcome(file: nil, size: plan.size, note: plan.note); known[key] = outcome
            return outcome
        }
        let place = space.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let work = Task.detached(priority: .userInitiated) { try await Rehearsal.results(tool, [file], settings, in: place) }
        let made = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        guard let first = made.first else { throw Problem("Nothing came out.") }
        // Finding the right size takes several tries, and only the last is worth keeping.
        let kept = Set(made.map(\.file.lastPathComponent))
        for other in (try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? [] where !kept.contains(other.lastPathComponent) { try? FileManager.default.removeItem(at: other) }
        let outcome = Outcome(file: first.file, size: made.reduce(0) { $0 + $1.file.bytes }, note: first.note)
        known[key] = outcome
        return outcome
    }
}

extension URL { var bytes: Int64 { Int64((try? resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) } }

/// A decoded picture of a file, with its true size in pixels.
struct Picture: Equatable {
    let image: CGImage, pixels: CGSize, isReal: Bool

    /// Big enough to look at closely, small enough to hold.
    static func load(_ url: URL, side: Double = 2400) async -> Picture? {
        if FileKind(url: url) == .image, let found = await Task.detached(priority: .userInitiated, operation: { decode(url, side) }).value { return found }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: .init(width: 700, height: 700), scale: 2, representationTypes: .thumbnail)
        var image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        if image == nil, FileKind(url: url) == .video { image = try? await Peek.frame(url) }
        guard let image else { return nil }
        return Picture(image: image, pixels: .init(width: image.width, height: image.height), isReal: false)
    }
    private static func decode(_ url: URL, _ side: Double) -> Picture? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], var w = info[kCGImagePropertyPixelWidth] as? Double, var h = info[kCGImagePropertyPixelHeight] as? Double,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(side, max(w, h))] as CFDictionary) else { return nil }
        if (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 { swap(&w, &h) }
        return Picture(image: image, pixels: .init(width: w, height: h), isReal: true)
    }
    var isClear: Bool { ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) }
    static func == (a: Picture, b: Picture) -> Bool { a.image === b.image }

    /// The colour the picture is mostly made of, for the light it throws on the page. Nil when that would be grey, or a yellow or olive that makes a page look dirty.
    var glow: Color? {
        let side = 12; var bytes = [UInt8](repeating: 0, count: side * side * 4)
        guard let c = CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.setFillColor(.white); c.fill(.init(x: 0, y: 0, width: side, height: side)); c.draw(image, in: .init(x: 0, y: 0, width: side, height: side))
        var bins = [Double](repeating: 0, count: 24)
        for i in 0..<(side * side) {
            let c = NSColor(srgbRed: Double(bytes[i * 4]) / 255, green: Double(bytes[i * 4 + 1]) / 255, blue: Double(bytes[i * 4 + 2]) / 255, alpha: 1)
            bins[min(23, Int(c.hueComponent * 24))] += c.saturationComponent * c.brightnessComponent
        }
        // Yellows and olives don't count towards the choice.
        for i in 3...6 { bins[i] = 0 }
        guard let top = bins.indices.max(by: { bins[$0] < bins[$1] }), bins[top] / Double(side * side) > 0.045 else { return nil }
        return Color(hue: (Double(top) + 0.5) / 24, saturation: 0.6, brightness: 0.85)
    }
}
