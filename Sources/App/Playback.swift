import AVKit
import Core
import SwiftUI

/// A film or a recording to play, and once it's smaller, both versions to switch between at the same moment.
struct Playback: View {
    let original: URL, made: URL?, poster: Picture?, isSound: Bool
    @State private var player = AVPlayer()
    @State private var plays: Set<URL> = []
    @State private var showsMade = true
    @Environment(\.accessibilityReduceMotion) private var still

    private var shown: URL { showsMade ? made ?? original : original }
    /// Some formats, such as MKV, play nowhere in macOS. Those show a picture until there's a version that plays.
    private var canPlay: Bool { plays.contains(shown) }

    var body: some View {
        VStack(spacing: 14) {
            Group {
                if isSound { VStack(spacing: 18) { if let poster { picture(poster).frame(maxWidth: 220, maxHeight: 220) }; if canPlay { SoundBar(player: player).frame(maxWidth: 420) } } }
                else if canPlay { PlayerView(player: player, controls: .inline).aspectRatio(ratio, contentMode: .fit).clipShape(.rect(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.22), radius: 22, y: 10) }
                else if let poster { picture(poster).shadow(color: .black.opacity(0.22), radius: 22, y: 10) }
                else { Color.clear }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let made, plays.contains(original), plays.contains(made) {
                Picker("Play", selection: $showsMade) { Text("Original, \(original.bytes.bytes)").tag(false); Text("Smaller, \(made.bytes.bytes)").tag(true) }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 340).help("Switch while it plays to compare the two")
            }
        }
        .task(id: [original, made]) {
            showsMade = true
            for url in [original, made].compactMap({ $0 }) where !plays.contains(url) { if (try? await AVURLAsset(url: url).load(.isPlayable)) == true { plays.insert(url) } }
            if !Task.isCancelled { show() }
        }
        .onChange(of: showsMade) { show() }
        .onDisappear { player.pause(); player.replaceCurrentItem(with: nil) }
    }
    private var ratio: CGFloat { poster.map { max(0.3, $0.pixels.width / max(1, $0.pixels.height)) } ?? 16 / 9 }
    private func picture(_ poster: Picture) -> some View { Image(decorative: poster.image, scale: 1).resizable().interpolation(.high).scaledToFit().clipShape(.rect(cornerRadius: 10, style: .continuous)) }

    /// Carries on from the same moment, playing if it was playing.
    private func show() {
        guard canPlay, (player.currentItem?.asset as? AVURLAsset)?.url != shown else { return }
        let at = player.currentTime(), playing = player.rate > 0
        player.replaceCurrentItem(with: AVPlayerItem(url: shown))
        if at.isNumeric, at.seconds > 0 { player.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero) }
        if playing { player.play() }
    }
}

/// Play, and where it is.
private struct SoundBar: View {
    let player: AVPlayer
    @State private var now = 0.0
    @State private var length = 0.0
    @State private var playing = false
    private let tick = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    var body: some View {
        HStack(spacing: 12) {
            Button { if playing { player.pause() } else { if length - now < 0.15 { player.seek(to: .zero) }; player.play() }; playing.toggle() } label: { Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 15)).frame(width: 34, height: 34).background(Theme.well, in: .circle).contentShape(.circle) }.buttonStyle(.plain).accessibilityLabel(playing ? "Pause" : "Play")
            Text(clock(now)).monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding { min(now, length) } set: { now = $0; player.seek(to: .init(seconds: $0, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }, in: 0...max(length, 0.1)).controlSize(.small).labelsHidden().accessibilityLabel("Position")
            Text(clock(length)).monospacedDigit().foregroundStyle(.secondary)
        }.font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 8).card(12)
        .onReceive(tick) { _ in
            now = max(0, player.currentTime().seconds); playing = player.rate > 0
            if let all = player.currentItem?.duration.seconds, all.isFinite, all != length { length = all }
        }
    }
    private func clock(_ t: Double) -> String { let s = t.isFinite ? Int(t) : 0; return s >= 3_600 ? String(format: "%d:%02d:%02d", s / 3_600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
}
