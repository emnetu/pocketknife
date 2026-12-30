import Foundation
import IOKit

/// One upscaling model. What the app offers is listed in UpscaleModels.swift.
public struct UpscaleModel: Identifiable, Sendable, Equatable, Codable {
    /// The kinds of model the helper can run.
    public enum Family: String, Sendable, Codable { case realPLKSR = "realplksr", seedVR2 = "seedvr2", kandinskyFlash = "kandinsky-flash" }

    public struct File: Sendable, Equatable, Codable {
        /// What the helper uses it for, the name it is kept under, and what it must be exactly.
        public let role: String, name: String, bytes: Int64, sha256: String
        /// Nothing for the model inside the app.
        public let address: URL?
        public init(_ role: String, _ name: String, _ bytes: Int64, _ sha256: String, _ address: String?) {
            self.role = role; self.name = name; self.bytes = bytes; self.sha256 = sha256; self.address = address.flatMap(URL.init(string:))
        }
    }
    /// An amount that grows with the size of the picture. Times are seconds on the Mac the models were measured on, `Mac.measured`.
    public struct Cost: Sendable, Equatable, Codable {
        public let start: Double, perMegapixel: Double
        public init(start: Double, perMegapixel: Double) { self.start = start; self.perMegapixel = perMegapixel }
    }

    public let id: String, name: String, engine: String, best: String
    public let family: Family
    public let files: [File]
    /// In gigabytes: the least a Mac needs.
    public let memory: Int
    /// The most memory it held while running, in gigabytes: some at any size, and some for each megapixel made.
    public let held: Cost
    public let cost: Cost
    public let licence: String, credit: String, page: String

    /// The two larger kinds paint in detail that wasn't there, and small letters can come out as other letters.
    public var mayChangeText: Bool { family != .realPLKSR }
    /// Whether it came from a link someone pasted.
    public var isAdded: Bool { id.hasPrefix("hf-") }
    public var isBuiltIn: Bool { files.allSatisfy { $0.address == nil } }
    public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
}

/// What matters about a Mac when choosing a model.
public struct Mac: Sendable, Equatable {
    public let chip: String, cores: Int, memory: Int
    public init(chip: String, cores: Int, memory: Int) { self.chip = chip; self.cores = cores; self.memory = memory }

    /// The Mac every number in UpscaleModels.swift was measured on.
    public static let measured = Mac(chip: "Apple M3 Pro", cores: 18, memory: 18)

    public static let this: Mac = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        let gpu = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        defer { if gpu != 0 { IOObjectRelease(gpu) } }
        let cores = gpu == 0 ? nil : IORegistryEntryCreateCFProperty(gpu, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
        return Mac(chip: String(cString: name), cores: cores ?? 8, memory: Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded()))
    }()

    /// The graphics power Apple publishes for one core of each generation, in trillions of operations a second.
    private var power: Double {
        let generation = chip.split(separator: " ").compactMap { $0.first == "M" ? Int($0.dropFirst()) : nil }.first ?? 1
        return Double(cores) * [1: 0.325, 2: 0.36, 3: 0.355, 4: 0.425][generation, default: 0.425]
    }
    /// How many times faster than the Mac the models were measured on.
    public var speed: Double { power / Mac.measured.power }
}

extension UpscaleModel {
    public func fits(_ mac: Mac) -> Bool { mac.memory >= memory }
    /// Whether there's room for a picture this large. macOS lets graphics work use about 70% of the memory.
    public func hasRoom(width: Int, height: Int, on mac: Mac = .this) -> Bool { held.start + held.perMegapixel * Double(width * height) / 1_000_000 <= Double(mac.memory) * 0.7 }
    public func tooLarge(_ mac: Mac = .this) -> String { "\(name) needs more memory than this Mac has for a picture this large. Choose a smaller size, or Fast." }

    /// About how long a picture of this size takes. `pace` is how this Mac compared with the estimate the last time it ran this model.
    public func seconds(width: Int, height: Int, on mac: Mac = .this, pace: Double = 1) -> Double {
        (cost.start + cost.perMegapixel * Double(width * height) / 1_000_000) / mac.speed * pace
    }

    /// One slow run on a busy Mac shouldn't move the badge or bring up a warning. Being a good deal slower than expected should.
    public static func steady(_ pace: Double) -> Double { pace > 1.3 ? pace : 1 }
    /// The best model that fits this Mac and makes a 4K picture in under a minute.
    public static func recommended(for mac: Mac, pace: (UpscaleModel) -> Double = { _ in 1 }) -> UpscaleModel {
        curated.dropFirst().first { $0.fits(mac) && $0.seconds(width: 3840, height: 2160, on: mac, pace: steady(pace($0))) < 60 } ?? curated[0]
    }
}

/// How large to make a picture.
public enum UpscaleSize: String, CaseIterable, Sendable, Identifiable {
    case double = "2x", fourK = "4k", max
    public var id: String { rawValue }
    public var title: String { switch self { case .double: "2x"; case .fourK: "4K"; case .max: "Max" } }

    /// The final size, or nothing if the picture is already that large.
    public func result(width: Int, height: Int) -> (width: Int, height: Int)? {
        let long = Double(Swift.max(width, height))
        guard long > 0 else { return nil }
        // A tiny picture has too little in it to fill a 4K screen, and past 8K files stop being useful.
        let scale = switch self {
        case .double: min(2, 7680 / long)
        case .fourK: min(3840 / long, 8)
        case .max: min(4, 7680 / long)
        }
        guard scale > 1 else { return nil }
        return (Swift.max(1, Int((Double(width) * scale).rounded())), Swift.max(1, Int((Double(height) * scale).rounded())))
    }
    public static func isAlready4K(width: Int, height: Int) -> Bool { Swift.max(width, height) >= 3840 }
}
