import AppKit
import Core
import FinderSync
import Registry
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("settingsPage", store: Kept.store) private var page = "general"
    var body: some View {
        TabView(selection: $page) {
            general.tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            AISettings().tabItem { Label("AI", systemImage: "sparkles") }.tag("ai")
        }
    }

    var general: some View {
        Form {
            Section("Finder") {
                LabeledContent("Right-click menu") {
                    HStack { Text(model.finderEnabled.map { $0 ? "On" : "Off" } ?? "Checking…"); Button("Open System Settings") { FIFinderSyncController.showExtensionManagementInterface() } }
                }
                LabeledContent("Image quality") {
                    HStack { Slider(value: $model.imageQuality, in: 0.4...1).frame(width: 160).accessibilityLabel("Image quality"); Text("\(Int(model.imageQuality * 100))%").monospacedDigit().frame(width: 40, alignment: .trailing) }
                }
            }
            Section("Results from the window") {
                LabeledContent("Save to") {
                    HStack {
                        Text(model.resultsFolder.isEmpty ? "A dated folder in Downloads" : URL(fileURLWithPath: model.resultsFolder).lastPathComponent)
                        Button("Choose…") {
                            let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
                            if panel.runModal() == .OK, let url = panel.url { model.resultsFolder = url.path }
                        }
                        if !model.resultsFolder.isEmpty { Button("Reset") { model.resultsFolder = "" } }
                    }
                }
            }
            Section("New files") { NamingSwitch(rules: .shared) }
            Section("Menu bar") {
                Picker("Shortcut", selection: $model.shortcut) { ForEach(Shortcut.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                    .onChange(of: model.shortcut) { HotKey.shared.register(Shortcut(rawValue: model.shortcut) ?? .none) }
                Toggle("Open at login", isOn: Binding { model.launchAtLogin } set: { model.launchAtLogin = $0 })
                SuggestionSettings()
            }
        }
        .formStyle(.grouped).frame(width: 520, height: 500)
        .onAppear { model.checkFinder() }
    }
}
