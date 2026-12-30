import AppKit
import Core
import QuickLookThumbnailing
import Registry
import SwiftUI
import UniformTypeIdentifiers

struct FileIcon: View {
    let url: URL
    var size = 30.0
    @State private var image: NSImage?
    var body: some View {
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: 4))
            .accessibilityHidden(true)
            .task(id: url) {
                let request = QLThumbnailGenerator.Request(fileAt: url, size: .init(width: size, height: size), scale: 2, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            }
    }
}

struct JobRow: View {
    @ObservedObject var job: Job
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            CutoutView(id: job.tool.id, color: Theme.color(job.tool.category), size: 28, surface: Theme.foam)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.name).font(Theme.Text.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text(job.detail).font(Theme.Text.small).foregroundStyle(failed ? Theme.alert : Theme.quiet).lineLimit(failed ? 3 : 1).truncationMode(.middle)
                if job.state == .running { ProgressView(value: job.progress).progressViewStyle(Bar(color: Theme.color(job.tool.category))) }
            }
            Spacer(minLength: 4)
            if job.isActive { button("Cancel", "xmark") { model.queue.cancel(job) } }
            if job.canUndo {
                if job.tool.id == "extract-text", let file = job.outputs.first?.url {
                    button("Copy the text", "doc.on.doc") {
                        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                        model.notice = "The text is on the clipboard."
                    }
                }
                button("Undo. Moves the new file to the Trash", "arrow.uturn.backward") {
                    do { try model.queue.undo(job) } catch { model.notice = error.localizedDescription }
                }
                button("Show in Finder", "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting(job.outputs.map(\.url)) }
            }
        }
        .contentShape(.rect)
        .onDrag { job.outputs.first.flatMap { NSItemProvider(contentsOf: $0.url) } ?? NSItemProvider() }
        .accessibilityElement(children: .contain)
    }

    private var failed: Bool { if case .failed = job.state { true } else { false } }
    private func button(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink).frame(width: 26, height: 26).contentShape(.rect) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

struct Bar: ProgressViewStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { space in
            Capsule().fill(Theme.ink.opacity(0.12))
            Capsule().fill(color).frame(width: max(5, space.size.width * (configuration.fractionCompleted ?? 0)))
        }.frame(height: 5)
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
            HStack(alignment: .top) {
                Text(text).font(Theme.Text.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Dismiss") { model.notice = nil }.buttonStyle(.plain).font(Theme.Text.strong).foregroundStyle(Theme.ink)
            }.padding(Theme.Space.m).card(Theme.Radius.control)
        }
    }
}
