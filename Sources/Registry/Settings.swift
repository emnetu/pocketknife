import Foundation

public enum SettingValue: Codable, Hashable, Sendable {
    case text(String), number(Double), flag(Bool)

    public init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if let v = try? box.decode(Bool.self) { self = .flag(v) }
        else if let v = try? box.decode(Double.self) { self = .number(v) }
        else { self = .text(try box.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .text(let v): try box.encode(v)
        case .number(let v): try box.encode(v)
        case .flag(let v): try box.encode(v)
        }
    }

    public var text: String? { if case .text(let v) = self { v } else { nil } }
    public var number: Double? { if case .number(let v) = self { v } else { nil } }
    public var flag: Bool? { if case .flag(let v) = self { v } else { nil } }
}

public typealias SettingValues = [String: SettingValue]

/// One control in a tool's settings, and the only values anyone, the AI included, may put in it.
public struct Setting: Sendable, Identifiable {
    public struct Option: Sendable, Hashable {
        public let id: String, title: String
        public init(_ id: String, _ title: String) { self.id = id; self.title = title }
    }
    public enum Control: Equatable, Sendable {
        case choice([Option])
        case range(ClosedRange<Double>, step: Double, unit: String)
        case toggle
        /// Words the person types. The AI can fill in ordinary ones, never a secret.
        case words(hint: String, secret: Bool = false)
        /// How big each file may be in megabytes, with the sizes people pick most. 0 lets the app choose.
        case size(picks: [Double])
        /// What someone did in the tool's own editor. Never shown as a setting, and never offered to the AI.
        case edits
    }
    public let id: String, title: String, control: Control, initial: SettingValue
    /// The one format it's about, if it does nothing for the others.
    public let only: Format?

    public init(_ id: String, _ title: String, _ control: Control, initial: SettingValue, only: Format? = nil) {
        self.id = id; self.title = title; self.control = control; self.initial = initial; self.only = only
    }

    public var isSecret: Bool { switch control { case .words(_, true), .edits: true; default: false } }

    public func allows(_ value: SettingValue) -> Bool {
        switch (control, value) {
        case (.choice(let options), .text(let v)): options.contains { $0.id == v }
        case (.range(let range, _, _), .number(let v)): v.isFinite && range.contains(v)
        case (.toggle, .flag): true
        case (.words, .text(let v)): v.count <= 200 && !v.contains(where: \.isNewline)
        case (.size, .number(let v)): v == TargetSize.automatic || TargetSize.range.contains(v)
        case (.edits, .text(let v)): v.utf8.count <= 4_000_000
        default: false
        }
    }
}
