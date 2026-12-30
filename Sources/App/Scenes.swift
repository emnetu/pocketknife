import Core
import Registry
import SwiftUI

/// How a tool that works on its own begins: a picture of what it does, what it's for, and one thing to press.
struct Welcome<Scene: View, Controls: View>: View {
    let title: String, note: String
    @ViewBuilder var scene: Scene
    @ViewBuilder var controls: Controls
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { room in ScrollView {
            VStack(spacing: 24) {
                scene.environment(\.colorScheme, .light).environment(\.night, scheme == .dark).frame(width: 300, height: 170).clipShape(.rect(cornerRadius: 16, style: .continuous)).shadow(color: .black.opacity(0.14), radius: 14, y: 6).accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text(title).font(.system(size: 22, weight: .bold))
                    Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.multilineTextAlignment(.center).frame(maxWidth: 400)
                controls
            }.padding(32).frame(maxWidth: .infinity, minHeight: room.size.height)
        }.scrollBounceBehavior(.basedOnSize) }
    }
}

/// While it's looking.
struct Working: View {
    let title: String
    var note: String?
    var part: Double?
    let stop: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            if let part { ProgressView(value: part).frame(width: 260) } else { ProgressView().controlSize(.large) }
            VStack(spacing: 4) {
                Text(title).font(.system(size: 17, weight: .semibold))
                if let note { Text(note).monospacedDigit().foregroundStyle(.secondary).contentTransition(.numericText()) }
            }
            Button("Stop", action: stop).keyboardShortcut(.cancelAction)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Nothing to do, or nothing done.
struct Message: View {
    let symbol: String, title: String
    var note = ""
    var button: String?
    var action: () -> Void = {}
    var body: some View {
        ContentUnavailableView { Label(title, systemImage: symbol) } description: { Text(note) } actions: { if let button { Button(button, action: action).controlSize(.large) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A flat sheet of the category's colour, for a scene to sit on.
struct Backing: View {
    let category: ToolCategory
    @Environment(\.night) private var night
    var body: some View { ZStack { night ? Color(white: 0.12) : .white; Theme.color(category).opacity(night ? 0.34 : 0.22) } }
}
/// The things in a scene are always lit the same. Only what they sit on goes dark.
extension EnvironmentValues { @Entry var night = false }

struct SweepScene: View {
    var body: some View {
        ZStack {
            Backing(category: .files)
            shot(-13, -62, 6) { chat }
            shot(12, 62, 8) { chart }
            shot(0, 0, -4) { page }
        }
    }
    private func shot(_ turn: Double, _ x: Double, _ y: Double, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 112, height: 82, alignment: .topLeading).background(.white).clipShape(.rect(cornerRadius: 8, style: .continuous)).shadow(color: .black.opacity(0.2), radius: 8, y: 4).rotationEffect(.degrees(turn)).offset(x: x, y: y)
    }
    private func line(_ w: Double, _ dark: Bool = false) -> some View { Capsule().fill(.black.opacity(dark ? 0.5 : 0.13)).frame(width: w, height: dark ? 6 : 4) }
    private var page: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.85)).frame(width: 4, height: 4) } }
            line(44, true); line(84); line(70); RoundedRectangle(cornerRadius: 3).fill(Theme.color(.files)).frame(width: 34, height: 11).padding(.top, 2)
        }.padding(10)
    }
    private var chat: some View {
        VStack(spacing: 6) {
            Capsule().fill(Color(white: 0.88)).frame(width: 52, height: 13).frame(maxWidth: .infinity, alignment: .leading)
            Capsule().fill(Theme.color(.developer)).frame(width: 60, height: 13).frame(maxWidth: .infinity, alignment: .trailing)
            Capsule().fill(Color(white: 0.88)).frame(width: 38, height: 13).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(10)
    }
    private var chart: some View {
        HStack(alignment: .bottom, spacing: 6) { ForEach([22.0, 38, 30, 52, 44], id: \.self) { RoundedRectangle(cornerRadius: 2).fill(Theme.color(.docs)).frame(width: 12, height: $0) } }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

struct MapScene: View {
    private let blocks: [(Double, ToolCategory)] = [(30, .video), (18, .images), (14, .files), (11, .audio), (9, .docs), (7, .images), (6, .video), (5, .text)]
    var body: some View {
        ZStack {
            Backing(category: .files)
            GeometryReader { g in
                let frames = Treemap.layout(blocks.map(\.0), in: CGRect(origin: .zero, size: g.size))
                ForEach(blocks.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.color(blocks[i].1).gradient).frame(width: frames[i].width - 4, height: frames[i].height - 4).offset(x: frames[i].minX + 2, y: frames[i].minY + 2)
                }
            }.frame(width: 220, height: 116).padding(6).background(.white, in: .rect(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.16), radius: 10, y: 5)
        }
    }
}

struct TwinScene: View {
    var body: some View {
        ZStack {
            Backing(category: .files)
            leaf.rotationEffect(.degrees(9)).offset(x: 40, y: 5).opacity(0.55)
            leaf.rotationEffect(.degrees(-5)).offset(x: -26, y: -1)
                .overlay { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 28, height: 28).background(Theme.color(.files), in: .circle).overlay(Circle().strokeBorder(.white, lineWidth: 2)).offset(x: 14, y: 46) }
        }
    }
    private var leaf: some View {
        Still(subject: .face).frame(width: 88, height: 112).clipShape(.rect(cornerRadius: 10, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white, lineWidth: 3)).shadow(color: .black.opacity(0.18), radius: 8, y: 4)
    }
}
