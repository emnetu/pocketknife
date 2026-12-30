import Foundation

/// Test options only work in debug builds. A release build used to ignore them and open as the real app, on
/// someone's real files and rules. Now it says so and quits before it does anything.
public enum StartUp {
    /// Why a release build shouldn't start like this, or nil when it should.
    public static func refusal(_ arguments: [String], _ environment: [String: String]) -> String? {
        let why = "This is a release build, and a test option would be ignored: it would open as the real app, on real files and rules. Run Scripts/build-app.sh debug first."
        if let name = ["PK_FIXTURE", "PK_ONLY"].first(where: { environment[$0] != nil }) { return "\(name) is set. \(why)" }
        var left = arguments.dropFirst()
        // The one option a release build has. It draws the screens into a folder and quits before rules start.
        if let i = left.firstIndex(of: "--snapshots") {
            guard let folder = left.dropFirst(i - left.startIndex + 1).first, !folder.hasPrefix("--") else { return "--snapshots needs a folder to put the pictures in." }
            left.remove(at: i)
        }
        // Anything else with two dashes, so an option added later is covered too. What macOS passes has one.
        return left.first { $0.hasPrefix("--") }.map { "\($0) was given. \(why)" }
    }
}
