import Foundation

/// Finds tools from the words people actually use, such as "heic to jpg" or "disk full".
public enum Finding {
    public struct Hit: Sendable, Identifiable {
        public let tool: Tool
        /// Choices the words already made, such as JPEG.
        public let settings: SettingValues
        public let score: Double
        /// The kind of file named, such as "heic", when the words were a conversion.
        public var from: String?
        public var id: String { tool.id }
    }

    public static func hits(_ text: String, in tools: [Tool] = Tools.ready) -> [Hit] {
        let found = matches(text, in: tools)
        // "Under 2 MB" is a choice already made.
        guard let size = TargetSize.mentioned(in: text) else { return found }
        return found.map { hit in hit.tool.sizeSetting.map { Hit(tool: hit.tool, settings: hit.settings.merging([$0.id: .number(size)]) { $1 }, score: hit.score, from: hit.from) } ?? hit }
    }
    private static func matches(_ text: String, in tools: [Tool]) -> [Hit] {
        let said = words(text)
        // A tab is found by its own name, though browsing shows only the panel it's in.
        let tools = tools + tools.filter { $0.engine == .panel }.flatMap { Tools.tabs(of: $0.id) }
        switch conversion(said) {
        case .tool(let id, let settings, let from)?:
            // The words said exactly what's wanted, so nothing else is offered beside it.
            return tools.filter { $0.id == id }.map { Hit(tool: $0, settings: settings, score: 1_000, from: from) }
        case .none?: return []
        case nil: break
        }
        let all = weigh(said, tools), sure = all.filter(\.fits)
        if !sure.isEmpty || !soundsLikeAJob(said) || gap(Set(said)) != nil { return sure.map { Hit(tool: $0.tool, settings: [:], score: $0.score) }.cut() }
        // Nothing fits every word, so the closest are offered. Saying there's no tool would be a guess, and often a wrong one.
        return all.filter { $0.part >= 0.5 }.prefix(3).map { Hit(tool: $0.tool, settings: [:], score: $0.score) }
    }

    /// Every word that says something has to fit the tool. One shared word isn't enough: "cut video" is not Compress Video.
    private static func weigh(_ said: [String], _ tools: [Tool]) -> [(tool: Tool, score: Double, fits: Bool, part: Double)] {
        var asked = said.filter { !skipped.contains($0) }
        // Someone still typing, or a stray letter.
        if asked.count > 1 { asked.removeAll { $0.count == 1 } }
        guard !asked.isEmpty else { return [] }
        return tools.compactMap { tool in
            let terms = terms(tool)
            var score = 0.0, matched = 0.0, missed: [String] = []
            for word in asked {
                let best = terms.reduce(0.0) { max($0, closeness(word, $1.word) * $1.weight) }
                score += best; if best >= 1.05 { matched += 1 } else { missed.append(word) }
            }
            guard matched > 0 else { return nil }
            // A word no tool knows is let go only when the rest already say what to do, and to what.
            let fits = missed.isEmpty || (matched >= 2 && missed.count == 1 && !vocabulary.contains { closeness(missed[0], $0) >= 0.7 })
            // Its whole name comes before tools that only share a word with it.
            let named = words(tool.name) == asked ? 1.0 : 0
            return (tool, score / Double(asked.count) + named, fits, matched / Double(asked.count))
        }.sorted { $0.score > $1.score }
    }

    /// Something people ask for that's known not to be here, and the closest tools that are.
    public static func missing(_ text: String) -> (wanted: String, nearest: [Tool])? {
        let said = words(text)
        if case .none(let from, let to)? = conversion(said) { return ("turning \(from) into \(to)", []) }
        return gap(Set(said)).map { ($0.wanted, $0.nearest.compactMap(Tools.find)) }
    }
    private static func gap(_ has: Set<String>) -> (needs: [Set<String>], wanted: String, nearest: [String])? { gaps.first { $0.needs.allSatisfy { !has.isDisjoint(with: $0) } } }
    /// "invoice march" is somebody's file, not a job for a tool.
    private static func soundsLikeAJob(_ said: [String]) -> Bool {
        let asked = said.filter { !skipped.contains($0) }
        return asked.contains { word in actions.contains { closeness(word, $0) >= 0.85 } } || (asked.count > 1 && asked.allSatisfy { word in vocabulary.contains { closeness(word, $0) >= 0.85 } })
    }
    private static let actions = Set(["convert", "compress", "shrink", "cut", "trim", "crop", "merge", "join", "split", "rotate", "resize", "remove", "delete", "clean", "hide", "blur", "record", "translate", "rename", "sign", "lock", "unlock", "edit", "extract", "copy", "scan", "sort", "organize", "download", "turn", "add", "find", "fix", "reset", "test", "check", "draw", "animate", "colorize", "restore", "recover", "burn", "sync", "backup", "upscale", "sharpen", "stabilize", "schedule", "block", "monitor"].map(stem))
    /// Every word any tool answers to.
    private static let vocabulary: Set<String> = Set(Tools.working.flatMap { terms($0).filter { $0.weight > 1 }.map(\.word) }).union(actions)

    // MARK: Words

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "wi-fi", with: "wifi").replacingOccurrences(of: "'s", with: "").replacingOccurrences(of: "'", with: "").split { !$0.isLetter && !$0.isNumber }.map { stem(String($0)) }
            // "2mb" says how big, whatever the number.
            .map { word in ["kb", "mb", "gb"].contains { word.hasSuffix($0) && word.dropLast(2).allSatisfy(\.isNumber) } ? "size" : word }
    }
    static func stem(_ word: String) -> String {
        if word.count > 6, word.hasSuffix("ing") { let base = String(word.dropLast(3)); let c = Array(base); return c.count > 2 && c.last == c[c.count - 2] && !"sl".contains(c.last!) ? String(base.dropLast()) : base }
        if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }
    /// 1 for the same word, less for the start of one or a single slip of the fingers.
    static func closeness(_ said: String, _ term: String) -> Double {
        if said == term { return 1 }
        if said.count >= 2, term.hasPrefix(said) { return said.count >= 4 ? 0.85 : 0.7 }
        if term.count >= 4, said.hasPrefix(term), said.count - term.count <= 2 { return 0.75 }
        if said.count >= 5, term.count >= 4, slips(said, term) { return 0.7 }
        return 0
    }
    /// One letter missing, extra, wrong, or swapped with its neighbour.
    static func slips(_ a: String, _ b: String) -> Bool {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= 1 else { return false }
        var i = 0; while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        var j = 0; while j < min(a.count, b.count) - i, a[a.count - 1 - j] == b[b.count - 1 - j] { j += 1 }
        let left = a.count - i - j, right = b.count - i - j
        return left <= 1 && right <= 1 || left == 2 && right == 2 && a[i] == b[i + 1] && a[i + 1] == b[i]
    }

    private static func terms(_ tool: Tool) -> [(word: String, weight: Double)] {
        // A tool answers to the names of the files it takes, and hardly at all when it takes nearly everything.
        let few = tool.accepts.count <= 3, things = tool.accepts.flatMap { called[$0] ?? [] }
        return words(tool.name).map { ($0, 3) } + (keywords[tool.id].map(words) ?? []).map { ($0, 2.8) } + things.map { (stem($0), few ? 1.8 : 1.1) } + words(tool.summary).filter { !skipped.contains($0) }.map { ($0, 1) }
    }
    private static let called: [FileKind: [String]] = [
        .image: ["photo", "picture", "image", "pic", "jpg", "jpeg", "png", "heic"], .video: ["video", "movie", "clip", "film", "footage", "mp4", "mov"], .audio: ["audio", "sound", "song", "music", "recording", "podcast", "voice", "mp3", "wav"],
        .pdf: ["pdf"], .document: ["document", "word", "docx", "text"], .office: ["powerpoint", "excel", "slide", "spreadsheet", "xlsx", "pptx", "keynote"], .archive: ["archive", "zip"],
    ]
    private static let skipped: Set<String> = Set(["a", "an", "the", "my", "to", "from", "for", "in", "on", "of", "it", "i", "is", "with", "up", "make", "do", "want", "need", "how", "can", "please", "this", "that", "too", "into", "what", "and", "me", "some", "get", "as", "wont", "file", "which", "at", "are", "be", "just", "all", "so", "when", "where", "there", "have", "has", "use", "using", "tool", "app", "whats", "s", "t", "computer", "really", "very", "let", "out", "off", "should", "would", "could", "help", "way", "one", "every", "see", "show", "your", "its", "or", "by", "not", "cant", "dont", "if", "am", "was", "before", "after", "lot", "bunch", "few", "multiple", "several", "two", "three", "single", "ok", "okay", "completely", "than", "less", "under", "away", "whole", "new", "old", "thing", "stuff"].map(stem))

    // MARK: From one format to another

    private enum Turn { case tool(String, SettingValues, from: String?), none(from: String, to: String) }
    private static func conversion(_ said: [String]) -> Turn? {
        guard let i = said.indices.last(where: { ["to", "into"].contains(said[$0]) || (said[$0] == "a" && $0 > 0 && kind(said[$0 - 1]) != nil) }), i > 0, let goal = said[(i + 1)...].first(where: { !["a", "an", "one", "single", "the"].contains($0) }) else { return nil }
        let before = said[..<i].reversed()
        // "video to sound" names kinds, not formats. "Add music to video" isn't a conversion at all.
        let kinds: [String: Format] = said.contains("add") || said.contains("put") ? [:] : ["video": .mp4, "movie": .mp4, "audio": .m4a, "sound": .m4a, "photo": .jpeg, "picture": .jpeg, "image": .jpeg]
        guard let to = format(goal) ?? kinds[goal] else {
            // Formats people name that nothing here makes.
            guard let wanted = unmade[goal], let from = before.lazy.compactMap({ w in kind(w).map { _ in w } }).first else { return nil }
            return .none(from: name(from), to: wanted)
        }
        guard let word = before.first(where: { kind($0) != nil }) ?? (FileKind(fileExtension: to.rawValue) == .audio ? "sound" : nil), let from = kind(word) else { return nil }
        let set: SettingValues = ["format": .text(to.rawValue)], exact = format(word)
        func pick(_ id: String) -> Turn? { Tools.find(id).map { tool in .tool(id, tool.settings.contains { $0.id == "format" && $0.allows(.text(to.rawValue)) } ? set : [:], from: exact == nil ? nil : word) } }
        switch (from, to) {
        case (.image, .pdf): return pick("images-to-pdf")
        case (.image, .gif), (.image, .mp4), (.image, .mov): return .none(from: "pictures", to: to == .gif ? "a GIF" : "a video")
        case (.image, _): return pick(to == .txt || to == .docx ? "extract-text" : "convert-images")
        case (.video, .gif): return pick("video-to-gif")
        case (.video, .mp3), (.video, .m4a), (.video, .wav), (.video, .flac): return pick("extract-audio")
        case (.video, .txt): return pick("transcribe")
        case (.video, .jpeg), (.video, .png): return pick("extract-frames")
        case (.video, _): return pick("convert-video")
        case (.audio, .txt), (.audio, .docx): return pick("transcribe")
        case (.audio, .mp4), (.audio, .mov), (.audio, .gif), (.audio, .webm): return .none(from: "sound", to: "a video")
        case (.audio, _): return pick("convert-audio")
        case (.pdf, .docx): return pick("pdf-to-word")
        case (.pdf, .jpeg), (.pdf, .png): return pick("pdf-to-images")
        case (.pdf, .txt): return pick("extract-text")
        case (.document, .pdf): return pick("word-to-pdf")
        case (.document, _): return pick("convert-documents")
        case (.office, .pdf): return pick("office-to-pdf")
        case (.pdf, _), (.office, _): return .none(from: name(word), to: to.title)
        default: return nil
        }
    }
    private static func name(_ word: String) -> String { format(word)?.title ?? ["excel": "Excel", "powerpoint": "PowerPoint", "xlsx": "Excel", "pptx": "PowerPoint"][word] ?? (word == word.lowercased() && word.count <= 4 ? word.uppercased() : word) }
    private static let unmade = ["excel": "Excel", "xlsx": "Excel", "xl": "Excel", "spreadsheet": "a spreadsheet", "powerpoint": "PowerPoint", "pptx": "PowerPoint", "ppt": "PowerPoint", "slide": "slides", "epub": "EPUB", "mobi": "MOBI", "svg": "SVG", "vector": "a vector", "ico": "ICO", "icns": "ICNS", "raw": "RAW", "psd": "PSD", "avi": "AVI", "mkv": "MKV", "wmv": "WMV", "avif": "AVIF", "bmp": "BMP", "ogg": "OGG", "aac": "AAC", "midi": "MIDI", "pages": "Pages", "page": "Pages", "keynote": "Keynote"]
    private static func format(_ word: String) -> Format? {
        switch word {
        case "jpg", "jpeg", "jpe": .jpeg
        case "word", "doc", "docx": .docx
        case "text", "txt": .txt
        case "tif", "tiff": .tiff
        case "heif": .heic
        case "md": .markdown
        default: Format(rawValue: word)
        }
    }
    private static func kind(_ word: String) -> FileKind? {
        switch word {
        case "photo", "picture", "image", "pic", "screenshot", "scan": return .image
        case "video", "movie", "clip", "film": return .video
        case "audio", "sound", "song", "music", "voice", "memo", "podcast", "recording": return .audio
        case "word", "document": return .document
        case "excel", "powerpoint", "spreadsheet", "keynote", "slide": return .office
        default: let kind = FileKind(fileExtension: word); return kind == .other ? nil : kind
        }
    }

    // MARK: What people call things

    private static let keywords: [String: String] = [
        "record-screen": "record screen capture demo tutorial screencast loom film walkthrough", "compress-video": "compress shrink smaller reduce email size big large heavy long upload send whatsapp discord handbrake",
        "convert-video": "convert change format mov mp4 webm mkv avi", "video-to-gif": "gif loop animate animation meme make", "mute-video": "mute silent silence sound audio remove no off strip volume", "change-speed": "slow slower motion fast faster speed timelapse time lapse double lecture talk class",
        "resize-video": "resize crop rotate vertical portrait tall square landscape sideways turn aspect tiktok reel shorts instagram story 9 16", "merge-videos": "merge join combine clip stitch together concatenate append", "replace-audio": "replace add swap music sound song soundtrack voiceover background dub",
        "extract-frames": "frame still picture photo grab snapshot image", "burn-subtitles": "caption subtitle srt vtt add text translate",
        "extract-audio": "extract sound audio music rip save mp3 pull", "convert-audio": "convert change format mp3 m4a wav flac aac ogg song", "compress-audio": "compress shrink smaller reduce email size big large heavy long upload send sound song music podcast voice memo recording mp3 wav", "clean-audio": "clean noise background hiss hum denoise volume louder level normalise normalize voice podcast",
        "convert-images": "convert change format heic jpg jpeg png webp tiff photo picture open iphone windows android compatible", "compress-images": "screenshot compress shrink smaller reduce big large heavy upload email send size photo picture optimise optimize lighter",
        "remove-background": "remove background transparent cut cutout out subject erase delete isolate sticker", "upscale-image": "upscale enlarge enhance sharpen sharper bigger larger increase resolution quality blurry unblur pixelated 4k hd low small photo picture improve restore ai", "resize-images": "screenshot resize smaller shrink big large upload dimension pixel scale size photo picture thumbnail half", "rotate-images": "rotate turn sideway flip mirror upside down photo picture straighten",
        "remove-metadata": "metadata exif location gps place camera date private privacy strip remove photo picture", "blur-faces": "blur face hide anonymise anonymize pixelate censor cover people person", "beautify-screenshot": "beautify screenshot nice pretty look mockup background frame shadow polish",
        "watermark": "watermark logo sign copyright stamp name protect", "screenshot-sweep": "screenshot delete old clear clean remove tidy sort organise organize desktop",
        "merge-pdfs": "merge combine join pdf together append scan single", "images-to-pdf": "photo picture image pdf combine jpg png", "pdf-to-images": "pdf image picture photo jpg png page export", "convert-documents": "convert document markdown html rtf word text docx txt",
        "word-to-pdf": "word docx doc pdf document export", "extract-text": "ocr text copy read words image photo picture scan grab recognise recognize extract", "compress-pdf": "compress shrink smaller reduce big large heavy email upload size pdf", "split-pdf": "split separate page divide extract pdf break",
        "searchable-pdf": "ocr searchable search select scan pdf text", "pdf-to-word": "pdf word edit docx editable change", "crop-pdf": "crop trim margin pdf cut", "scan-document": "scan scanner paper receipt document camera flatten", "lock-pdf": "lock password protect encrypt secure pdf",
        "unlock-pdf": "unlock remove password decrypt open pdf", "storage-explorer": "storage taking space big biggest large huge folder disk drive full usage what find daisydisk grandperspective eat eating hog", "find-duplicates": "duplicate find same twice copy copies double identical repeat photo picture delete remove", "free-up-space": "free taking space disk drive full clean clear storage delete remove junk room low old download installer unused mac slow",
        "archive-projects": "archive old project projects repo repos repository repositories code node_modules build cache unused untouched stale put away store external drive icloud restore",
        "zip": "zip compress archive pack bundle folder", "unzip": "unzip open extract unpack uncompress 7z tar gz archive zip decompress", "ask": "ask ai claude chatgpt copilot", "qr-code": "qr code link barcode",
        "word-counter": "word count character reading length", "case-converter": "case uppercase lowercase capital title camel snake letter",
        "developer": "developer dev programmer coding code",
        "json-formatter": "json prettify pretty beautify format validate lint minify", "csv-json": "csv json spreadsheet table", "base64": "base64 encode decode", "hash-generator": "hash checksum sha sha256 md5 verify", "uuid-generator": "uuid guid id random unique", "password-generator": "password random strong generate secure new",
        "timestamp-converter": "timestamp unix time epoch date convert", "jwt-decoder": "jwt token decode bearer", "diff-checker": "diff compare two text difference changed", "regex-tester": "regex regular expression pattern", "clean-links": "utm tracking tracker link url clean remove strip", "unicode-inspector": "unicode invisible hidden character emoji zero width", "lorem-ipsum": "lorem ipsum placeholder filler dummy text",
        "trim-video": "trim cut shorten shorter length part start end beginning middle clip split remove section",
        "trim-audio": "trim cut shorten shorter part start end beginning middle remove section ringtone split",
        "mark-up": "annotate mark markup arrow draw circle highlight write text number box screenshot",
        "redact": "redact black hide cover censor blur sensitive name number email card permanently pixelate address phone",
        "organize-pdf": "organize organise reorder rearrange move delete remove rotate turn page pull extract order pdf",
        "fill-sign": "sign signature fill form tick checkbox esign docusign contract type write",
        "office-to-pdf": "powerpoint excel slide deck spreadsheet sheet presentation keynote xlsx pptx pdf export convert",
        "screenshot": "screenshot capture screen grab window picture snap area take",
        "color-picker": "color colour picker eyedropper hex rgb pick dropper what",
        "capture-text": "copy text screen ocr grab capture read select word video live",
        "record-audio": "record audio voice memo microphone mic sound dictaphone podcast myself",
        "download-video": "download video youtube save link url web vimeo tiktok instagram twitter downloader mp3",
        "media-info": "info detail codec resolution bitrate length metadata frame rate inspect about",
        "web-to-pdf": "web page website site webpage pdf save print article url",
        "coordinate-picker": "coordinate position pixel measure ruler distance size screen point",
        "batch-rename": "rename bulk batch many name number multiple",
        "organize-downloads": "organize organise sort tidy clean download folder mess messy desktop",
        "rules": "rule rules automate automation automatic automatically auto always whenever every watch folder keep tidy hazel shortcut background new download",
        "organize-mac": "organize organise structure restructure folder scattered messy home mac tidy project merge arrange rearrange hierarchy tree declutter",
        "transcribe": "transcribe transcript transcription speech text subtitle caption dictation voice memo meeting interview write srt",
        "summarize": "summarize summarise summary tldr short shorten article key point long",
        "ask-document": "ask question document pdf chat answer about contract",
        "translate": "translate translation language spanish french german english japanese chinese foreign letter",
        "text-to-speech": "read aloud speak speech voice listen text say narrate audiobook tts",
        "slow-mac": "slow slowing mac memory ram cpu gpu processor process processes activity monitor fan fans hot heat lag laggy freeze frozen beachball quit kill free up pressure what agent agents node docker port", "keep-awake": "awake asleep laptop fall falling sleep sleeping caffeine caffeinate amphetamine stop prevent mac screen on turning", "clipboard-history": "clipboard history copied copy paste earlier before did last", "eject-disks": "eject unmount disk drive usb remove", "wifi-qr": "wifi password qr share network guest", "battery-health": "battery health cycle charge capacity dead worn", "network-speed": "network internet wifi speed test bandwidth download upload slow",
        "disk-speed": "disk drive ssd speed test benchmark read write", "uninstall-app": "uninstall delete remove app application leftover rid", "startup-items": "startup login background boot launch start starting open automatically item stop disable app", "presentation-mode": "presentation present hide desktop icon meeting", "clean-keyboard": "clean wipe keyboard lock key", "dead-pixels": "flicker dot spot dead stuck pixel screen test monitor",
        "display-control": "display monitor resolution screen scale size bigger smaller text", "mouse-fixes": "mouse scroll wheel direction pointer reverse", "hidden-settings": "hidden setting file show finder defaults tweak dock", "damaged-app": "damaged app open quarantine gatekeeper unidentified developer cant broken", "reset-permissions": "permission reset privacy camera microphone access",
    ]
    /// Things people ask for that nothing here does. Each needs a word from every group.
    private static let gaps: [(needs: [Set<String>], wanted: String, nearest: [String])] = [
        ([["crop"], ["photo", "picture", "image", "pic", "screenshot", "jpg", "png"]], "cropping pictures", ["resize-images"]),
        ([["square"], ["photo", "picture", "image", "pic", "screenshot", "jpg", "png"]], "cropping pictures", ["resize-images"]),
        ([["remove", "erase", "delete"], ["people", "person", "someone", "stranger", "object"]], "taking people or things out of a picture", ["remove-background"]),
        ([["merge", "combine", "join"], ["word", "docx", "doc"]], "joining Word files", ["word-to-pdf", "merge-pdfs"]),
        ([["edit"], ["spreadsheet", "excel", "xlsx", "sheet"]], "editing spreadsheets", ["csv-json"]),
        ([["brightness", "brighter", "dim", "dimmer", "night"], ["screen", "display", "monitor", "mac"]], "screen brightness", ["display-control"]),
        ([["gif"], ["big", "large", "smaller", "compress", "shrink", "size", "heavy", "reduce"]], "making a GIF smaller", ["video-to-gif"]),
        ([["video", "movie", "clip"], ["no", "lost", "missing", "without"], ["sound", "audio"], ["has", "have", "lost", "missing", "why"]], "bringing back lost sound", ["replace-audio", "media-info"]),
        ([["schedule"], ["email", "mail", "message"]], "scheduling email", []),
        ([["colorize", "colourize", "colorise"]], "coloring old photos", []),
        ([["stabilize", "stabilise", "shaky"]], "steadying a shaky video", []),
        ([["rar", "unrar"]], "opening RAR files", ["unzip"]),
        ([["virus", "malware", "antivirus"]], "finding viruses", []),
        ([["recover", "undelete"], ["file", "photo", "deleted", "delete", "lost"]], "recovering deleted files", []),
        ([["vpn"]], "a VPN", []),
        ([["backup", "sync"]], "backups", []),
    ].map { ($0.0.map { Set($0.map(stem)) }, $0.1, $0.2) }
}
extension [Finding.Hit] {
    /// A long tail of weaker matches only gets in the way.
    fileprivate func cut() -> Self { guard let top = first?.score else { return self }; return filter { $0.score >= top * 0.55 } }
}
