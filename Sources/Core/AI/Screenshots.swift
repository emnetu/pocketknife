import CoreGraphics
import Foundation
import ImageIO
import Vision

/// What a screenshot was probably for, worked out on this Mac from the words in it.
public enum ScreenshotPurpose: String, CaseIterable, Sendable {
    case receipts, tickets, messages, code, other
    public var title: String {
        switch self {
        case .receipts: "Receipts and payments"
        case .tickets: "Bookings and codes"
        case .messages: "Messages"
        case .code: "Code and errors"
        case .other: "Everything else"
        }
    }
    /// Kept unless someone says otherwise, since these are the ones people come back for.
    public var worthKeeping: Bool { self == .receipts || self == .tickets }

    public static func guess(_ text: String) -> ScreenshotPurpose {
        let text = text.lowercased()
        func hits(_ words: [String]) -> Int { words.reduce(0) { $0 + (text.contains($1) ? 1 : 0) } }
        let money = text.range(of: #"[$€£]\s?\d+[.,]\d{2}"#, options: .regularExpression) != nil
        let scores: [(ScreenshotPurpose, Int)] = [
            (.receipts, hits(["receipt", "subtotal", "total", "order number", "invoice", "payment", "paid", "tax"]) + (money ? 1 : 0)),
            (.tickets, hits(["boarding", "gate", "confirmation code", "booking", "reservation", "check-in", "ticket", "recovery code", "verification code", "seat"])),
            (.messages, hits(["imessage", "delivered", "typing", "replied", "sent a message", "read receipt", "unread", "today at"])),
            (.code, hits(["error:", "exception", "func ", "import ", "const ", "traceback", "undefined", "warning:", "return ", "npm ", "git "])),
        ]
        let best = scores.max { $0.1 < $1.1 }!
        return best.1 >= 2 ? best.0 : .other
    }

    /// Reads a small copy of the picture. Nothing is saved.
    public static func read(_ url: URL) -> ScreenshotPurpose {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1400] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return .other }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast; request.usesLanguageCorrection = false
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return .other }
        return guess((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"))
    }
}

public enum ScreenshotAge: String, CaseIterable, Sendable {
    case years, halfYear, months, recent
    public var title: String {
        switch self {
        case .years: "Over a year old"
        case .halfYear: "6 to 12 months old"
        case .months: "1 to 6 months old"
        case .recent: "From the last month"
        }
    }
    public static func of(_ date: Date, now: Date = .now) -> ScreenshotAge {
        let days = now.timeIntervalSince(date) / 86_400
        return days > 365 ? .years : days > 182 ? .halfYear : days > 30 ? .months : .recent
    }
}
