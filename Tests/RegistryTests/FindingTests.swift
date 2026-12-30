import Testing
@testable import Registry

/// Everyday phrases, most of them written by someone other than the author of the search.
@Suite struct FindingTests {
    /// Any of the tools may come first, and the rest have to be in the top four.
    static let phrases: [(String, [String], String?)] = [
        ("heic to jpg", ["convert-images"], "jpeg"), ("png to webp", ["convert-images"], "webp"), ("make photo smaller", ["compress-images", "resize-images"], nil), ("picture too big to upload", ["compress-images", "resize-images"], nil),
        ("cut out background", ["remove-background"], nil), ("transparent background", ["remove-background"], nil), ("hide faces", ["blur-faces"], nil), ("remove location from photo", ["remove-metadata"], nil), ("exif", ["remove-metadata"], nil),
        ("turn picture sideways", ["rotate-images"], nil), ("make screenshot look nice", ["beautify-screenshot"], nil),
        ("shrink video for email", ["compress-video"], nil), ("mov to mp4", ["convert-video"], "mp4"), ("make a gif", ["video-to-gif"], nil), ("remove sound from video", ["mute-video"], nil), ("slow motion", ["change-speed"], nil), ("join clips", ["merge-videos"], nil),
        ("add captions", ["burn-subtitles"], nil), ("stills from video", ["extract-frames"], nil), ("vertical video", ["resize-video"], nil), ("mp4 to mp3", ["extract-audio"], "mp3"), ("wav to mp3", ["convert-audio"], "mp3"), ("background noise", ["clean-audio"], nil), ("record my screen", ["record-screen"], nil), ("make a demo", ["record-screen"], nil),
        ("combine pdf", ["merge-pdfs"], nil), ("photos to pdf", ["images-to-pdf"], nil), ("pdf to jpg", ["pdf-to-images"], "jpeg"), ("pdf too large", ["compress-pdf"], nil), ("docx to pdf", ["word-to-pdf"], "pdf"), ("edit pdf in word", ["pdf-to-word"], nil), ("ocr", ["extract-text", "searchable-pdf"], nil),
        ("copy text from image", ["extract-text"], nil), ("password protect pdf", ["lock-pdf"], nil), ("unlock pdf", ["unlock-pdf"], nil), ("separate pages", ["split-pdf"], nil),
        ("disk full", ["free-up-space", "storage-explorer"], nil), ("what's taking up space", ["storage-explorer", "free-up-space"], nil), ("same file twice", ["find-duplicates"], nil), ("delete old screenshots", ["screenshot-sweep"], nil), ("open tar.gz", ["unzip"], nil),
        ("stop mac from sleeping", ["keep-awake"], nil), ("wifi speed", ["network-speed"], nil), ("battery", ["battery-health"], nil), ("app won't open damaged", ["damaged-app"], nil),
        ("prettify json", ["json-formatter"], nil), ("random password", ["password-generator"], nil), ("unix time", ["timestamp-converter"], nil), ("compare two texts", ["diff-checker"], nil), ("remove utm", ["clean-links"], nil),
        ("voice memo to mp3", ["convert-audio"], "mp3"), ("flip photo", ["rotate-images"], nil),
        ("HEIC to JPGs", ["convert-images"], "jpeg"), ("comprss video", ["compress-video"], nil), ("comrpess video", ["compress-video"], nil),
    ]
    @Test(arguments: phrases) func finds(_ phrase: String, _ tools: [String], _ format: String?) {
        let hits = Finding.hits(phrase), ids = hits.map(\.tool.id)
        #expect(tools.contains(ids.first ?? ""), "“\(phrase)” gave \(ids.prefix(5))")
        #expect(Set(tools).isSubset(of: ids.prefix(4)), "“\(phrase)” gave \(ids.prefix(5))")
        if let format { #expect(hits.first?.settings["format"] == .text(format), "“\(phrase)” chose \(String(describing: hits.first?.settings))") }
    }
    @Test func halfAWord() { #expect(Set(["compress-video", "compress-images", "compress-pdf", "compress-audio"]).isSubset(of: Finding.hits("comp").map(\.tool.id))) }
    @Test(arguments: ["invoice march", "tax 2025", "holiday barcelona", "budget final"]) func leavesFilesAlone(_ phrase: String) { #expect(Finding.hits(phrase).isEmpty, "“\(phrase)” gave \(Finding.hits(phrase).map(\.tool.id))") }
    static let second: [(String, String)] = [
        ("find big files", "storage-explorer"), ("archive old projects", "archive-projects"), ("old repos with node_modules", "archive-projects"), ("move an old project to an external drive", "archive-projects"), ("cut video", "trim-video"), ("which apps start at login", "startup-items"), ("clean downloads", "organize-downloads"), ("color picker", "color-picker"), ("what colour is this", "color-picker"),
        ("transcribe", "transcribe"), ("voice memo to text", "transcribe"), ("sign a contract", "fill-sign"), ("rename lots of photos", "batch-rename"), ("read this aloud", "text-to-speech"), ("translate to spanish", "translate"), ("shorten a recording", "trim-audio"),
        ("draw arrow on screenshot", "mark-up"), ("black out a name in a pdf", "redact"), ("delete a page from pdf", "organize-pdf"), ("powerpoint to pdf", "office-to-pdf"), ("save website as pdf", "web-to-pdf"), ("download youtube video", "download-video"), ("copy text from a video on screen", "capture-text"),
        ("make my grandma video smaller", "compress-video"), ("remove duplicates photos", "find-duplicates"), ("scroll wheel wrong direction", "mouse-fixes"), ("app cant use the camera permission", "reset-permissions"), ("reorder pdf pages", "organize-pdf"),
    ]
    @Test(arguments: second) func findsTheRightOne(_ phrase: String, _ tool: String) { let ids = Finding.hits(phrase).map(\.tool.id); #expect(ids.first == tool, "“\(phrase)” gave \(ids.prefix(5))") }
    /// Everything here was once told there's no tool for it, or was sent to the wrong one.
    static let third: [(String, String)] = [
        ("join two clips", "merge-videos"), ("turn my pictures into one pdf", "images-to-pdf"), ("translate a letter to french", "translate"), ("mp3 from youtube video", "download-video"), ("make a photo less than 2mb", "compress-images"), ("iphone photos won't open on windows", "convert-images"),
        ("black out my address", "redact"), ("what's eating my disk", "storage-explorer"), ("is my battery ok", "battery-health"), ("get rid of an app completely", "uninstall-app"), ("get words off a picture", "extract-text"),
        ("take the sound out of a video", "mute-video"), ("put two pdfs together", "merge-pdfs"), ("find photos I have twice", "find-duplicates"), ("compress mp4", "compress-video"), ("compress mp3", "compress-audio"), ("make a podcast smaller", "compress-audio"), ("shrink a voice memo", "compress-audio"),
        ("combine scans into a single file", "merge-pdfs"), ("what did I copy earlier", "clipboard-history"), ("screen flickering dot", "dead-pixels"), ("speed up a lecture", "change-speed"), ("shrink a screenshot", "compress-images"), ("make a video square", "resize-video"), ("combine pdf documents", "merge-pdfs"), ("screenshot", "screenshot"), ("change excel to pdf", "office-to-pdf"),
    ]
    @Test(arguments: third) func neverSaysNoWrongly(_ phrase: String, _ tool: String) { let ids = Finding.hits(phrase).map(\.tool.id); #expect(ids.first == tool, "“\(phrase)” gave \(ids.prefix(5))"); #expect(Finding.missing(phrase) == nil) }
    /// One shared word isn't a match. It says so instead.
    @Test(arguments: ["pdf to excel", "screen brightness", "gif too big", "crop photo", "open rar", "photo to video", "video to avi", "schedule email", "colorize photo", "stabilize video", "pdf to powerpoint", "recover deleted photos", "video has no sound", "make this picture square", "remove people behind me", "merge word documents", "edit a spreadsheet"]) func saysWhatIsMissing(_ phrase: String) {
        #expect(Finding.hits(phrase).isEmpty || Finding.missing(phrase) != nil, "“\(phrase)” gave \(Finding.hits(phrase).map(\.tool.id))")
        #expect(Finding.missing(phrase) != nil, "“\(phrase)” says nothing")
    }
    @Test(arguments: ["heic to jpg", "crop pdf", "compress", "invoice march", "holiday barcelona"]) func doesntClaimAGap(_ phrase: String) { #expect(Finding.missing(phrase) == nil) }
    @Test func everyToolAnswersToItsName() { for tool in Tools.ready + Tools.working { #expect(Finding.hits(tool.name).prefix(3).contains { $0.tool.id == tool.id }, "\(tool.name) gave \(Finding.hits(tool.name).map(\.tool.id))") } }
    @Test func onlyOffersWhatExists() { for hit in ["pdf", "video", "photo", "mac"].flatMap({ Finding.hits($0) }) { #expect(hit.tool.status == .ready) } }
}
