import AppKit
import Registry

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { NSLog("PK launched") }
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(open(_:reply:)), forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }
    @objc func open(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? -1
        let sender = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
        let s = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue ?? ""
        let line = "pid=\(pid) sender=\(sender) req=\(String(describing: URL(string: s).flatMap(FinderRequest.init(url:))))\n"
        try? line.write(toFile: NSTemporaryDirectory() + "pk-spike.txt", atomically: true, encoding: .utf8)
    }
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
