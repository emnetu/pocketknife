import AppKit
import Core

// What another AI app on this Mac starts to use Pocketknife's tools. It reads requests on standard input and answers on standard output.

#if !DEBUG
if let why = StartUp.refusal(CommandLine.arguments, ProcessInfo.processInfo.environment) { fputs(why + "\n", stderr); exit(64) }
#endif
signal(SIGPIPE, SIG_IGN)
// Answers have standard output to themselves. Anything a library prints goes to the log instead.
let out = dup(STDOUT_FILENO); dup2(STDERR_FILENO, STDOUT_FILENO); _ = fcntl(out, F_SETFD, FD_CLOEXEC)
let pipe = FileHandle(fileDescriptor: out), lock = NSLock()

let here = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
Helper.folder = here
Helper.upscaler = here.deletingLastPathComponent().appendingPathComponent("Resources/Upscaler")

// Word files are laid out by WebKit, which wants an app around it. This one has no window, menu or Dock icon.
NSApplication.shared.setActivationPolicy(.prohibited)

let server = MainActor.assumeIsolated { AIServer { line in lock.withLock { try? pipe.write(contentsOf: Data((line + "\n").utf8)) } } }
let leave = { @MainActor in Task { await server.end(); exit(0) } }
let ended = [SIGTERM, SIGINT, SIGHUP].map { sign in
    signal(sign, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sign, queue: .main); source.setEventHandler { MainActor.assumeIsolated { _ = leave() } }; source.resume(); return source
}

Thread.detachNewThread {
    var waiting = Data()
    while true {
        var part = [UInt8](repeating: 0, count: 65_536)
        let count = read(STDIN_FILENO, &part, part.count)
        if count < 0, errno == EINTR { continue }
        guard count > 0 else { break }
        waiting.append(contentsOf: part[0..<count])
        while let end = waiting.firstIndex(of: 10) {
            let line = String(decoding: waiting[waiting.startIndex..<end], as: UTF8.self); waiting = Data(waiting[(end + 1)...])
            DispatchQueue.main.async { MainActor.assumeIsolated { server.hear(line) } }
        }
        // No real request is this long.
        if waiting.count > 8_000_000 { break }
    }
    DispatchQueue.main.async { MainActor.assumeIsolated { _ = leave() } }
}
NSApplication.shared.run()
