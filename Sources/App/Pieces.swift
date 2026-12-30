import AppKit
import Core
import QuickLookThumbnailing
import Registry
import SwiftUI

/// Offers a provider's help before one is connected. Nothing that stays on this Mac carries it. See `ProviderMark`.
struct Spark: View {
    var size = 12.0
    var body: some View { Image(systemName: "sparkles").font(.system(size: size, weight: .semibold)).symbolRenderingMode(.monochrome).foregroundStyle(Theme.pair(0x7048DA, 0xB59CFF)).accessibilityHidden(true) }
}
import UniformTypeIdentifiers

struct FileIcon: View {
    let url: URL
    var size = 30.0
    @State private var image: NSImage?
    var body: some View {
        Image(nsImage: image ?? url.icon)
            .resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: 4))
            .accessibilityHidden(true)
            .task(id: url) {
                // A page of plain text this small is a white square, so it keeps its icon.
                if UTType(filenameExtension: url.pathExtension)?.conforms(to: .plainText) == true { image = nil; return }
                let request = QLThumbnailGenerator.Request(fileAt: url, size: .init(width: size, height: size), scale: 2, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            }
    }
}

/// A picture of a file as large as asked, or its icon until there is one.
struct Thumbnail: View {
    let url: URL
    var size = 120.0
    @State private var image: NSImage?
    @State private var real = false
    var body: some View {
        Image(nsImage: image ?? url.icon).resizable().aspectRatio(contentMode: .fit)
            .clipShape(.rect(cornerRadius: real ? min(8, size / 18) : 0, style: .continuous)).shadow(color: .black.opacity(real ? 0.18 : 0), radius: size / 40, y: size / 90)
            .frame(maxWidth: size, maxHeight: real ? size : min(size, 128)).accessibilityHidden(true)
            .task(id: url) {
                let request = QLThumbnailGenerator.Request(fileAt: url, size: .init(width: size, height: size), scale: 2, representationTypes: .thumbnail)
                if let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage { image = made; real = true }
            }
    }
}

extension URL {
    /// The Finder's icon, or the icon for its kind once the file has gone.
    var icon: NSImage {
        if !FileManager.default.fileExists(atPath: path), let type = UTType(filenameExtension: pathExtension) { return NSWorkspace.shared.icon(for: type) }
        return NSWorkspace.shared.icon(forFile: path)
    }
}

extension String {
    /// "Find Files" as a button says it: "Find Files".
    var titled: String { split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
}

enum FileFacts {
    /// "PNG image, 2.4 MB", from the file itself.
    static func line(_ url: URL) -> String {
        let v = try? url.resourceValues(forKeys: [.fileSizeKey, .localizedTypeDescriptionKey])
        let kind = [.image, .video, .audio, .pdf].contains(FileKind(url: url)) ? format(url) : v?.localizedTypeDescription
        return [kind, v?.fileSize.map { Int64($0).bytes }].compactMap { $0 }.joined(separator: ", ")
    }
    /// One name for each format, however the file spells it: JPEG for jpg, HEIC for heif.
    static func format(_ url: URL) -> String { Format.allCases.first { $0.matches(url.pathExtension) }?.title ?? url.pathExtension.uppercased() }
}

struct JobRow: View {
    @ObservedObject var job: Job
    /// On a page of its own a row shows what was made, not only what kind of file it is.
    var roomy = false
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 11) {
            if job.canUndo, let url = job.outputs.first?.url { if roomy { Thumbnail(url: url, size: 50).frame(width: 62, height: 50) } else { FileIcon(url: url, size: 30) } } else { ToolIcon(job.tool, size: roomy ? 36 : 28).frame(width: roomy ? 62 : 30) }
            VStack(alignment: .leading, spacing: 2) {
                Text(job.canUndo && job.outputs.count == 1 ? job.outputs[0].url.lastPathComponent : job.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if job.state == .running { ProgressView(value: job.progress).controlSize(.small) }
                else { Text(line).font(.system(size: 11.5)).foregroundStyle(failed ? AnyShapeStyle(Theme.alert) : AnyShapeStyle(.secondary)).lineLimit(failed ? 3 : 1).truncationMode(.middle) }
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                if job.isActive { button("Cancel", "xmark.circle.fill") { model.queue.cancel(job) } }
                if job.canUndo {
                    if job.tool.id == "extract-text", let file = job.outputs.first?.url {
                        button("Copy the text", "doc.on.doc") {
                            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
                            Board.current.clearContents(); Board.current.setString(text, forType: .string)
                            model.notice = "The text is on the clipboard."
                        }
                    }
                    button("Undo. Moves the new file to the Trash", "arrow.uturn.backward") { do { try model.queue.undo(job) } catch { model.notice = error.localizedDescription } }
                    button("Show in Finder", "folder") { NSWorkspace.shared.activateFileViewerSelecting(job.outputs.map(\.url)) }
                }
            }
        }
        .contentShape(.rect)
        .onDrag { job.outputs.first.flatMap { NSItemProvider(contentsOf: $0.url) } ?? NSItemProvider() }
        .accessibilityElement(children: .contain)
    }

    private var line: String {
        guard job.canUndo else { return job.detail }
        let before = job.inputs.reduce(Int64(0)) { $0 + Self.size($1) }, after = job.outputs.reduce(Int64(0)) { $0 + Self.size($1.url) }
        let sizes = after < before && before > 0 ? "\(before.bytes) to \(after.bytes)" : after.bytes
        return "\(job.tool.name), \(job.outputs.count > 1 ? "\(job.outputs.count) files, " : "")\(sizes)"
    }
    private static func size(_ url: URL) -> Int64 { Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    private var failed: Bool { if case .failed = job.state { true } else { false } }
    private func button(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 24).contentShape(.rect) }.buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }
}

struct Bar: ProgressViewStyle {
    let color: Color
    var height = 6.0
    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { space in
            Capsule().fill(.quaternary)
            Capsule().fill(color.gradient).frame(width: max(5, space.size.width * (configuration.fractionCompleted ?? 0)))
        }.frame(height: height)
    }
}

/// Loads dropped files, then hands them over together.
@MainActor func load(_ providers: [NSItemProvider], then done: @escaping @MainActor ([URL]) -> Void) -> Bool {
    let mine = providers.filter { $0.canLoadObject(ofClass: URL.self) }
    guard !mine.isEmpty else { return false }
    Task { @MainActor in
        var urls: [URL] = []
        for provider in mine {
            let url: URL? = await withCheckedContinuation { next in _ = provider.loadObject(ofClass: URL.self) { url, _ in next.resume(returning: url) } }
            if let url, url.isFileURL { urls.append(url) }
        }
        done(urls)
    }
    return true
}

@MainActor func chooseFiles(for tool: Tool?) -> [URL] {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = tool?.accepts.contains(.folder) ?? true
    panel.canChooseFiles = tool?.accepts != [.folder]
    NSApp.activate()
    guard panel.runModal() == .OK else { return [] }
    return panel.urls.filter { tool?.accepts.contains(FileKind(url: $0)) ?? true }
}

struct Notice: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let text = model.notice {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundStyle(.secondary)
                Text(text).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Dismiss")
            }.padding(12).card(12)
        }
    }
}
