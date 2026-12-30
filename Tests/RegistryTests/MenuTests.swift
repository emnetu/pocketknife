import Foundation
import Testing
@testable import Registry

private func urls(_ names: String...) -> [URL] { names.map { URL(fileURLWithPath: "/tmp/x/\($0)", isDirectory: $0.hasSuffix("/")) } }

@Suite struct MenuTests {
    @Test func photoOffersLikelyFormatsButNotItsOwn() {
        let menu = FileMenu(urls: urls("a.jpg"))
        #expect(menu.convert.count == 1)
        #expect(menu.convert[0].title == nil)
        #expect(menu.convert[0].items.map(\.title).prefix(4) == ["PNG", "HEIC", "WebP", "PDF"])
    }

    @Test func mixedSelectionKeepsEachKindApart() {
        let menu = FileMenu(urls: urls("a.png", "b.heic", "c.mov"))
        #expect(menu.convert.map(\.title) == ["2 images", "1 video"])
        #expect(menu.convert[1].items.allSatisfy { $0.paths == ["/tmp/x/c.mov"] })
    }

    @Test func mergeNeedsTwoFiles() {
        #expect(!FileMenu(urls: urls("a.pdf")).actions.contains { $0.action == "tool:merge-pdfs" })
        #expect(FileMenu(urls: urls("a.pdf", "b.pdf")).actions.contains { $0.action == "tool:merge-pdfs" })
    }

    @Test func unfinishedToolsCannotBeReached() {
        for tool in Tools.all where tool.status == .building {
            #expect(Tools.find(tool.id) == nil)
            #expect(FileAction("tool:\(tool.id)") == nil)
        }
        #expect(FileAction("tool:rm") == nil)
        #expect(FileAction("convert:exe") == nil)
    }

    @Test func developerToolsAreTabsOfOnePanel() {
        let tabs = Tools.tabs(of: "developer")
        #expect(tabs.count == 14 && tabs.allSatisfy { Tools.find($0.id) != nil })
        #expect(Tools.ready.filter { $0.category == .developer }.map(\.id) == ["developer"])
        #expect(Tools.working.count == Tools.ready.count - 1 + tabs.count)
        #expect(!FileMenu(urls: urls("a.txt")).actions.contains { $0.action == "tool:developer" })
    }

    @Test func settingsRefuseAnythingNotOffered() throws {
        let tool = try #require(Tools.find("convert-images"))
        #expect(try tool.checked(["format": .text("png")])["quality"] == .number(0.85))
        #expect(throws: Tool.BadSetting(id: "format")) { try tool.checked(["format": .text("exe")]) }
        #expect(throws: Tool.BadSetting(id: "quality")) { try tool.checked(["quality": .number(7)]) }
        #expect(throws: Tool.BadSetting(id: "path")) { try tool.checked(["path": .text("/")]) }
    }

    @Test func idsAreUniqueAndRequestsSurviveTheTrip() {
        #expect(Set(Tools.all.map(\.id)).count == Tools.all.count)
        let request = FinderRequest(action: "convert:png", paths: ["/tmp/a b+ü&?.jpg"])
        #expect(request.url.flatMap(FinderRequest.init(url:)) == request)
    }
}
