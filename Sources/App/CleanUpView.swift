import Core
import Registry
import SwiftUI

/// The five ways of making room, kept side by side so moving between them loses nothing.
@MainActor final class CleanUp: ObservableObject {
    static let shared = CleanUp()
    static let tools = ["free-up-space", "screenshot-sweep", "find-duplicates", "archive-projects", "storage-explorer"]
    static func holds(_ tool: Tool?) -> Bool { tool.map { tools.contains($0.id) } ?? false }
    @Published var tab = "free-up-space"
    let free: FreeUpModel, sweep: SweepModel, copies: DuplicatesModel, projects: ProjectsModel, map: StorageModel
    /// Picked in one view, used by the other too.
    var folder: URL?
    init(free: FreeUpModel? = nil, sweep: SweepModel? = nil, copies: DuplicatesModel? = nil, projects: ProjectsModel? = nil, map: StorageModel? = nil) { self.free = free ?? .init(); self.sweep = sweep ?? .init(); self.copies = copies ?? .init(); self.projects = projects ?? .init(); self.map = map ?? .init() }
}

struct CleanUpView: View {
    var opening: String?
    @ObservedObject var clean = CleanUp.shared
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            switch clean.tab {
            case "screenshot-sweep": SweepView(tool: Tools.find("screenshot-sweep")!, sweep: clean.sweep)
            case "find-duplicates": DuplicatesView(tool: Tools.find("find-duplicates")!, duplicates: clean.copies, folder: Binding { clean.folder } set: { clean.folder = $0 })
            case "archive-projects": ProjectsView(projects: clean.projects)
            case "storage-explorer": StorageView(tool: Tools.find("storage-explorer")!, storage: clean.map, folder: Binding { clean.folder } set: { clean.folder = $0 })
            default: FreeUpView(tool: Tools.find("free-up-space")!, free: clean.free)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .paper(Theme.color(.files))
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $clean.tab) {
                    Text("Suggested").tag("free-up-space"); Text("Screenshots").tag("screenshot-sweep"); Text("Duplicates").tag("find-duplicates"); Text("Projects").tag("archive-projects"); Text("Map").tag("storage-explorer")
                }.pickerStyle(.segmented).fixedSize()
            }
        }
        .onAppear { if let opening { clean.tab = opening } }.onChange(of: opening) { if let opening { clean.tab = opening } }
    }
}
