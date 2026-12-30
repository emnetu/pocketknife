import Core
import Testing

@Suite struct StartUpTests {
    private func why(_ arguments: [String], _ environment: [String: String] = [:]) -> String? { StartUp.refusal(["/Applications/Pocketknife.app/Contents/MacOS/Pocketknife"] + arguments, environment) }

    @Test func testOptionsAreRefused() {
        for option in ["--shots", "--self-check", "--click-through", "--perform", "--find", "--added-next-year"] { #expect(why([option, "folder"])?.hasPrefix("\(option) was given.") == true) }
        #expect(why([], ["PK_FIXTURE": "/tmp/x"])?.hasPrefix("PK_FIXTURE is set.") == true)
        #expect(why([], ["PK_FIXTURE": ""]) != nil)
        #expect(why(["--snapshots", "folder"], ["PK_FIXTURE": "/tmp/x"]) != nil)
        #expect(why(["--snapshots", "folder", "--shots"]) != nil)
    }
    @Test func snapshotsNeedsItsFolder() {
        #expect(why(["--snapshots", "folder"]) == nil); #expect(why(["--snapshots", "folder", "panel"]) == nil)
        #expect(why(["--snapshots"]) != nil); #expect(why(["--snapshots", "--shots"]) != nil)
    }
    @Test func ordinaryStartsAreFine() {
        #expect(why([]) == nil); #expect(why(["-psn_0_12345"]) == nil); #expect(why(["-AppleLanguages", "(da)"]) == nil)
        #expect(why([], ["HOME": "/Users/someone", "PKG_CONFIG_PATH": "/opt"]) == nil)
    }
}
