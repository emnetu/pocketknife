import AppKit
import Core
import SwiftUI

/// How much the battery still holds, first and large. Then how much it has been used, and what it's doing now.
struct BatteryView: View {
    @State private var health: Battery.Health?
    @State private var problem: String?
    #if DEBUG
    /// Made-up, for pictures.
    static var stand: Battery.Health?
    #endif

    var body: some View {
        GeometryReader { room in ScrollView {
            Group {
                if let health { VStack(spacing: 14) { whole(health); HStack(spacing: 14) { cycles(health); charge(health) }.fixedSize(horizontal: false, vertical: true); Button("Open Battery Settings") { open() }.buttonStyle(.link).font(.system(size: 13)).padding(.top, 8) } }
                else if let problem { ContentUnavailableView(problem, systemImage: "battery.slash") }
                else { ProgressView().controlSize(.large) }
            }.frame(maxWidth: 620).padding(32).frame(maxWidth: .infinity, minHeight: room.size.height)
        }.scrollBounceBehavior(.basedOnSize) }
        .task {
            // The charge moves while someone watches.
            while !Task.isCancelled {
                do { health = try await look() } catch { if health == nil { problem = error.localizedDescription } }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
    private func look() async throws -> Battery.Health {
        #if DEBUG
        if let stand = Self.stand { return stand }
        #endif
        return try await Battery.report()
    }
    private func open() { if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(url) } }

    private func whole(_ h: Battery.Health) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(h.capacity.map { "\($0)%" } ?? "–").font(.system(size: 84, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                if let bad = h.needsService {
                    Label(bad ? "Service recommended" : "Normal", systemImage: bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(bad ? .orange : .green)
                        .help("What macOS says about this battery")
                }
                Spacer(minLength: 0)
            }
            Text(h.capacity == nil ? "This Mac doesn’t say how much its battery still holds." : "of what it held when it was new").font(.system(size: 15)).foregroundStyle(.secondary)
            ProgressView(value: Double(h.capacity ?? 0) / 100).progressViewStyle(Bar(color: h.needsService == true ? .orange : .green, height: 12)).padding(.top, 20)
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading).card()
            .accessibilityElement(children: .ignore).accessibilityLabel((h.capacity.map { "Holds \($0)% of what it held when it was new" } ?? "Capacity unknown") + (h.needsService.map { $0 ? ". Service recommended" : ". Normal" } ?? ""))
    }
    private func cycles(_ h: Battery.Health) -> some View {
        part("Charge cycles", "arrow.triangle.2.circlepath", h.cycles.map { $0.formatted() } ?? "–", h.cycles.flatMap { c in h.madeFor.map { Double(c) / Double($0) } }, h.madeFor.map { "Made for about \($0.formatted())" } ?? "Full charges so far", (h.cycles ?? 0) > (h.madeFor ?? .max) ? .orange : .teal)
    }
    private func charge(_ h: Battery.Health) -> some View {
        let time = h.minutes.map { $0 < 60 ? "\($0) min" : "\($0 / 60) h \($0 % 60) min" }
        let note = h.isCharging ? time.map { "Full in about \($0)" } ?? "Charging" : h.isPluggedIn ? "Plugged in" : time.map { "About \($0) left" } ?? "On battery"
        return part("Charge now", h.isCharging || h.isPluggedIn ? "bolt.fill" : "battery.75percent", h.charge.map { "\($0)%" } ?? "–", h.charge.map { Double($0) / 100 }, note, .green)
    }
    private func part(_ title: String, _ symbol: String, _ value: String, _ share: Double?, _ note: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
            if let share { ProgressView(value: min(1, max(0, share))).progressViewStyle(Bar(color: color)) }
            Text(note).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
            .accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(value). \(note)")
    }
}
