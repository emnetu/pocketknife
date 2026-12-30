import Darwin
import Foundation

enum FinderStatus {
    /// Any app or web page can open our URL. Only the extension inside this very app is listened to.
    static func isOurExtension(_ pid: pid_t) -> Bool {
        guard pid > 0, let plugins = Bundle.main.builtInPlugInsURL?.resolvingSymlinksInPath().path else { return false }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path.hasPrefix(plugins + "/")
    }
}
