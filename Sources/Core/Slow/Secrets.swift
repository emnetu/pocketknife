import Foundation

/// Takes anything that could be a password, a key or a name out of a command line before it's shown or sent.
/// It would rather hide something harmless than let a key through.
public enum Secrets {
    static let mark = "[hidden]"

    public static func hide(_ line: String) -> String { hide(line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)) }

    public static func hide(_ arguments: [String], limit: Int = 240) -> String {
        var said: [String] = [], hideNext = false, codeNext = false
        for word in arguments {
            if codeNext { codeNext = false; said.append("[code]"); continue }
            if hideNext {
                hideNext = false
                // "-p 3000" is a port. A flag after a flag means the first one stood alone.
                if !(word.count <= 5 && word.allSatisfy(\.isNumber)), !word.hasPrefix("--") { hideNext = isScheme(word); said.append(mark); continue }
            }
            if ["-e", "-c", "-p", "--eval", "--print", "--command"].contains(word), let runs = said.first, runsCode(runs, word) { codeNext = true; said.append(word); continue }
            // A password written straight after its flag, as MySQL and curl take it.
            if word.count > 3, word.hasPrefix("-p"), !word.dropFirst(2).allSatisfy(\.isNumber) { said.append("-p" + mark); continue }
            if word.count > 3, word.hasPrefix("-u"), word.contains(":") { said.append("-u" + mark); continue }
            if word.hasPrefix("-"), !word.contains("="), !word.contains(" "), isTelling(word) || ["-u", "-p", "-P", "-a", "-H", "-k"].contains(word) { hideNext = true; said.append(word); continue }
            if isScheme(word) { hideNext = true; said.append(mark); continue }
            said.append(clean(word))
        }
        let line = said.joined(separator: " ").replacingOccurrences(of: NSHomeDirectory(), with: "~").replacing(#//Users/[^/\s]+/#, with: "~")
        return line.count > limit ? line.prefix(limit) + "…" : line
    }

    private static func runsCode(_ program: String, _ flag: String) -> Bool { let name = Known.base(program); return Known.shells.contains(name) && flag == "-c" || Known.isRuntime(name) || name == "osascript" }
    private static func isScheme(_ word: String) -> Bool { let w = word.lowercased(); return ["bearer", "basic", "authorization:", "token"].contains(w) || w.hasSuffix("authorization:") }

    private static let telling = ["token", "secret", "passw", "pwd", "passphrase", "apikey", "api-key", "api_key", "access-key", "access_key", "accesskey", "private", "credential", "auth", "bearer", "cookie", "session", "signature", "jwt", "dsn", "webhook-url", "license", "header", "user"]
    /// Whether a name says that what follows it is private.
    private static func isTelling(_ name: String) -> Bool { let n = name.lowercased(); return telling.contains { n.contains($0) } || n.hasSuffix("key") }

    private static func clean(_ word: String) -> String {
        // NAME=value and --name=value.
        if let at = word.firstIndex(of: "="), !word.contains("://") || word[..<at].allSatisfy({ $0.isLetter || $0.isNumber || "-_".contains($0) }) {
            let name = String(word[..<at]), value = String(word[word.index(after: at)...])
            return "\(name)=\(isTelling(name) ? mark : clean(value))"
        }
        if let web = word.firstRange(of: "://") {
            // The computer's name and the port are enough. Sign-ins, paths and queries can all carry keys.
            let rest = word[web.upperBound...], place = rest.prefix { !"/?#".contains($0) }, host = place.split(separator: "@").last.map(String.init) ?? ""
            return word[..<web.upperBound] + (looksRandom(host) ? mark : host) + (rest.count > place.count + 1 ? "/…" : "")
        }
        if word.contains(" ") || word.contains(":") && isTelling(String(word.prefix { $0 != ":" })) { return word.contains(" ") && !word.contains(":") && !word.contains("=") ? word.split(separator: " ").map { clean(String($0)) }.joined(separator: " ") : mark }
        if word.contains("@"), !word.hasPrefix("@"), !word.contains("/") { return word.wholeMatch(of: #/[\w.-]+@[\d.]+|[\w-]+@latest/#) != nil ? word : mark }
        return word.split(separator: "/", omittingEmptySubsequences: false).map { looksRandom(String($0)) ? mark : String($0) }.joined(separator: "/")
    }

    private static let starts = ["sk-", "sk_", "pk_", "rk_", "ghp_", "gho_", "ghs_", "ghu_", "github_pat_", "glpat-", "xox", "akia", "asia", "aiza", "whsec_", "npm_", "hf_", "eyj", "ya29.", "sbp_", "shpat_", "dop_v1_", "lin_api_", "key-"]
    static func looksRandom(_ word: String) -> Bool {
        let w = word.lowercased()
        if word.count >= 12, starts.contains(where: w.hasPrefix) { return true }
        // A long run of letters and digits with nothing to break it up isn't something a person named.
        return word.split(whereSeparator: { !($0.isLetter || $0.isNumber || "+=".contains($0)) }).contains { part in
            part.count >= 20 && part.contains(where: \.isNumber) && part.contains(where: \.isLetter) || part.count >= 32
        }
    }
}
