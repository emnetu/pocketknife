/// The SF Symbol for each tool. All of them exist on macOS 15.
extension Tool {
    public var symbol: String { Self.symbols[id] ?? "wrench.and.screwdriver" }

    static let symbols: [String: String] = [
        // Video
        "record-screen": "record.circle", "trim-video": "scissors", "compress-video": "arrow.down.right.and.arrow.up.left", "convert-video": "arrow.triangle.2.circlepath", "video-to-gif": "repeat",
        "mute-video": "speaker.slash.fill", "change-speed": "gauge.with.needle", "resize-video": "crop.rotate", "merge-videos": "rectangle.stack.badge.plus", "replace-audio": "music.note.tv",
        "extract-frames": "square.grid.3x3", "burn-subtitles": "captions.bubble",
        // Audio
        "extract-audio": "waveform", "trim-audio": "scissors", "compress-audio": "arrow.down.right.and.arrow.up.left", "convert-audio": "music.note", "clean-audio": "waveform.badge.magnifyingglass",
        // Images
        "mark-up": "pencil.tip.crop.circle", "convert-images": "photo.on.rectangle.angled", "compress-images": "arrow.down.right.and.arrow.up.left", "remove-background": "person.and.background.dotted", "resize-images": "arrow.up.left.and.arrow.down.right",
        "upscale-image": "plus.magnifyingglass", "rotate-images": "rotate.right", "remove-metadata": "location.slash", "blur-faces": "face.dashed", "beautify-screenshot": "macwindow.on.rectangle", "watermark": "signature",
        "screenshot-sweep": "camera.viewfinder",
        // Documents
        "merge-pdfs": "doc.on.doc", "organize-pdf": "square.grid.2x2", "fill-sign": "signature", "redact": "eye.slash.fill", "images-to-pdf": "photo.on.rectangle", "pdf-to-images": "photo.stack", "convert-documents": "arrow.triangle.2.circlepath", "word-to-pdf": "doc.badge.arrow.up",
        "extract-text": "text.viewfinder", "office-to-pdf": "chart.bar.doc.horizontal", "compress-pdf": "arrow.down.right.and.arrow.up.left", "split-pdf": "scissors", "searchable-pdf": "doc.text.magnifyingglass", "pdf-to-word": "doc.richtext",
        "crop-pdf": "crop", "scan-document": "doc.viewfinder", "lock-pdf": "lock.fill", "unlock-pdf": "lock.open.fill",
        // Files
        "storage-explorer": "internaldrive", "find-duplicates": "square.on.square", "free-up-space": "trash", "archive-projects": "archivebox", "ask": "sparkle.magnifyingglass",
        "screenshot": "camera.viewfinder", "color-picker": "eyedropper", "capture-text": "text.magnifyingglass", "record-audio": "mic.fill", "download-video": "arrow.down.to.line",
        "media-info": "info.circle", "web-to-pdf": "globe", "coordinate-picker": "scope",
        "batch-rename": "character.cursor.ibeam", "organize-downloads": "tray.and.arrow.down", "organize-mac": "list.bullet.indent", "rules": "gearshape.arrow.triangle.2.circlepath",
        "zip": "doc.zipper", "unzip": "shippingbox", "qr-code": "qrcode",
        // Text
        "transcribe": "text.bubble", "summarize": "list.bullet.rectangle", "ask-document": "questionmark.bubble", "translate": "character.bubble", "text-to-speech": "speaker.wave.2.fill",
        "word-counter": "textformat.123", "case-converter": "textformat",
        // Mac
        "slow-mac": "tortoise.fill", "keep-awake": "cup.and.saucer.fill", "clipboard-history": "list.clipboard", "eject-disks": "eject.fill", "wifi-qr": "wifi", "battery-health": "battery.75percent", "network-speed": "speedometer", "disk-speed": "gauge.with.dots.needle.67percent",
        "uninstall-app": "xmark.app", "startup-items": "power", "presentation-mode": "play.display", "clean-keyboard": "keyboard", "dead-pixels": "square.grid.3x3.middle.filled", "display-control": "display", "mouse-fixes": "computermouse.fill",
        "hidden-settings": "switch.2", "damaged-app": "bandage.fill", "reset-permissions": "hand.raised.fill",
        // Developer
        "developer": "wrench.and.screwdriver", "json-formatter": "curlybraces", "csv-json": "tablecells", "base64": "arrow.left.arrow.right", "hash-generator": "number", "uuid-generator": "barcode", "password-generator": "key.fill",
        "timestamp-converter": "clock", "jwt-decoder": "ticket", "diff-checker": "plus.forwardslash.minus", "regex-tester": "asterisk", "clean-links": "link", "unicode-inspector": "character.textbox", "lorem-ipsum": "text.alignleft",
    ]
}
