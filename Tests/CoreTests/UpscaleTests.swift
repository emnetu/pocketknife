import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Registry
import Testing
@testable import Core

/// Stands in for the model site: sends a file in pieces, and can carry on from the middle.
private final class FakeSite: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var files: [String: Data] = [:], asked: [String] = [], ignoresRange = false, slow = false
    private static let lock = NSLock()
    static func reset(_ files: [String: Data]) { lock.withLock { self.files = files; asked = []; ignoresRange = false; slow = false } }
    static var configuration: URLSessionConfiguration { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [FakeSite.self]; return c }
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped = true }
    override func startLoading() {
        let url = request.url!, range = request.value(forHTTPHeaderField: "Range")
        Self.lock.withLock { Self.asked.append(range ?? "all") }
        guard let data = Self.files[url.lastPathComponent] else {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self); return
        }
        let from = Self.ignoresRange ? 0 : range.flatMap { Int($0.dropFirst(6).dropLast()) } ?? 0
        let headers = from > 0 ? ["Content-Range": "bytes \(from)-\(data.count - 1)/\(data.count)"] : [:]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: from > 0 ? 206 : 200, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        send(data, from)
    }
    private func send(_ data: Data, _ at: Int) {
        guard !stopped else { return }
        guard at < data.count else { client?.urlProtocolDidFinishLoading(self); return }
        let end = min(at + 50_000, data.count)
        client?.urlProtocol(self, didLoad: data[at..<end])
        let me = Moved(self)
        DispatchQueue.global().asyncAfter(deadline: .now() + (Self.slow ? 0.05 : 0)) { me.value.send(data, end) }
    }
    private struct Moved: @unchecked Sendable { let value: FakeSite; init(_ v: FakeSite) { value = v } }
}

@Suite(.serialized) @MainActor struct UpscaleTests {
    init() { Helper.upscaler = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Vendor/upscaler").standardizedFileURL; Pace.store = UserDefaults(suiteName: "pk-tests-pace")! }

    @Test func sizes() throws {
        func size(_ s: UpscaleSize, _ w: Int, _ h: Int) -> [Int]? { s.result(width: w, height: h).map { [$0.width, $0.height] } }
        #expect(size(.fourK, 1280, 720) == [3840, 2160]); #expect(size(.fourK, 1000, 2000) == [1920, 3840])
        #expect(size(.fourK, 3840, 2160) == nil); #expect(size(.fourK, 3024, 4032) == nil); #expect(size(.fourK, 100, 50) == [800, 400])
        #expect(size(.double, 1280, 720) == [2560, 1440]); #expect(size(.double, 6000, 3000) == [7680, 3840]); #expect(size(.double, 7680, 4320) == nil)
        #expect(size(.max, 1280, 720) == [5120, 2880]); #expect(size(.max, 4000, 3000) == [7680, 5760]); #expect(size(.max, 0, 0) == nil)
    }

    @Test func catalogIsSafeToShip() {
        #expect(UpscaleModel.curated.map(\.id) == ["fast", "true", "detail"]); #expect(UpscaleModel.curated[0].isBuiltIn)
        for file in UpscaleModel.curated.flatMap(\.files) {
            #expect(file.sha256.count == 64 && file.name.hasSuffix(".safetensors") && file.bytes > 0)
            if let address = file.address { #expect(address.scheme == "https" && address.path.range(of: "/resolve/[0-9a-f]{40}/", options: .regularExpression) != nil, "\(address) isn't pinned to a version") }
        }
        #expect(UpscaleModel.recommended(for: Mac(chip: "Apple M1", cores: 8, memory: 8)).id == "fast")
        #expect(UpscaleModel.recommended(for: Mac(chip: "Apple M4 Max", cores: 40, memory: 64)).id != "fast")
        #expect(Mac.this.memory > 0 && Mac.this.cores > 0 && Mac.this.chip.contains("Apple"))
    }

    @Test func upscalesOnFirstClickAndKeepsTheDetails() async throws {
        let f = try Fixture(), photo = try f.image("Photo.jpg", .jpeg, width: 160, height: 120, orientation: 6), before = try Data(contentsOf: photo)
        let job = try await finish("upscale-image", [photo]); #expect(job.state == .done, "\(job.state)")
        let file = try made(job); #expect(file.lastPathComponent == "Photo 4K.jpg")
        // Turned the right way up, and eight times larger, which is the limit for something this small.
        #expect(try size(file) == [960, 1280]); #expect(Pictures.properties(try Pictures.open(file))[kCGImagePropertyOrientation] as? Int == 1)
        #expect(try Data(contentsOf: photo) == before)
        let new = try Pixels(Pictures.upright(Pictures.open(file), name: "")).colour, old = try Pixels(Pictures.upright(Pictures.open(photo), name: "")).colour
        // Both are one flat colour, and it has to stay that colour overall.
        func average(_ d: Data, _ c: Int) -> Double { stride(from: c, to: d.count, by: 3).reduce(0) { $0 + Double(d[$1]) } / Double(d.count / 3) }
        for c in 0..<3 { #expect(abs(average(new, c) - average(old, c)) < 1.5) }
    }

    @Test func seeThroughPicturesStaySeeThrough() async throws {
        let f = try Fixture(), url = f.folder.appendingPathComponent("Logo.png")
        let space = CGColorSpace(name: CGColorSpace.displayP3)!, context = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: space, components: [1, 0.8, 0, 1])!); context.fillEllipse(in: CGRect(x: 20, y: 20, width: 60, height: 60))
        try Pictures.write(context.makeImage()!, type: .png, to: url)
        let job = try await finish("upscale-image", [url], ["size": .text("2x")]); #expect(job.state == .done, "\(job.state)")
        let image = try Pictures.upright(Pictures.open(made(job)), name: ""); #expect(image.width == 200 && Pictures.hasAlpha(image)); #expect(image.colorSpace?.name == CGColorSpace.displayP3)
        let pixels = try Pixels(image), alpha = try #require(pixels.alpha); #expect(alpha[0] < 4 && alpha[(100 * 200 + 100) * 3] > 251)
        // No dark ring: every pixel that shows is still yellow.
        for i in 0..<200 * 200 where alpha[i * 3] > 128 { #expect(pixels.colour[i * 3] > 225 && pixels.colour[i * 3 + 1] > 170, "\(i)"); if pixels.colour[i * 3] <= 225 { break } }
    }

    @Test func saysWhyNot() async throws {
        let f = try Fixture(), big = try f.image("Big.png", .png, width: 3840, height: 10)
        #expect(why(try await finish("upscale-image", [big])).contains("already 4K or larger, at 3840 by 10"))
        let small = try f.image("Small.png", .png)
        #expect(why(try await finish("upscale-image", [small], ["model": .text("nonsense")])).contains("isn't in the app"))
    }

    private func model(_ files: [String: Data]) -> UpscaleModel {
        UpscaleModel(id: "test", name: "Test", engine: "", best: "", family: .seedVR2, files: files.sorted { $0.key < $1.key }.map { .init($0.key, $0.key, Int64($0.value.count), SHA256.hash(data: $0.value).map { String(format: "%02x", $0) }.joined(), "https://models.test/\($0.key)") }, memory: 1, cost: .init(start: 1, perMegapixel: 1), licence: "", credit: "", page: "")
    }
    private func noise(_ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 8) }) }

    @Test func downloadsStopAndCarryOn() async throws {
        let f = try Fixture(), files = ["a": noise(1_000_000), "b": noise(300_000)], model = model(files)
        FakeSite.reset(files); FakeSite.slow = true
        let store = ModelStore(folder: f.folder, configuration: FakeSite.configuration); #expect(store.state(model) == .absent)
        store.download(model)
        for _ in 0..<200 { if case .downloading(let p) = store.state(model), p > 0.2 { break }; try await Task.sleep(for: .milliseconds(20)) }
        store.cancel(model); await store.settle(model)
        guard case .paused(let share) = store.state(model) else { Issue.record("\(store.state(model))"); return }
        #expect(share > 0.15 && share < 1)
        // A new store, as after a restart, finds the same place.
        FakeSite.slow = false
        let again = ModelStore(folder: f.folder, configuration: FakeSite.configuration); #expect(again.state(model) == .paused(share))
        again.download(model); await again.settle(model); #expect(again.state(model) == .ready)
        #expect(FakeSite.asked.count == 3 && FakeSite.asked[1].hasPrefix("bytes="), "\(FakeSite.asked)")
        for (name, data) in files { #expect(try Data(contentsOf: f.folder.appendingPathComponent("test/\(name)")) == data) }
        try await again.delete(model); #expect(again.state(model) == .absent); #expect(f.names.isEmpty)
    }

    @Test func aDamagedOrWrongFileIsNeverKept() async throws {
        let f = try Fixture(), good = ["a": noise(200_000)], model = model(good)
        var bad = good["a"]!; bad[5] ^= 1
        let store = ModelStore(folder: f.folder, configuration: FakeSite.configuration)
        func tried() async -> String { store.download(model); await store.settle(model); if case .failed(let why) = store.state(model) { return why }; return "\(store.state(model))" }
        FakeSite.reset(["a": bad]); #expect(await tried().contains("damaged")); #expect(try FileManager.default.contentsOfDirectory(atPath: f.folder.appendingPathComponent("test").path).isEmpty)
        FakeSite.reset(["a": noise(250_000)]); #expect(await tried().contains("isn't the one expected"))
        FakeSite.reset([:]); #expect(await tried().contains("no longer at its address"))
        // A server that can't carry on sends everything again, and that has to work too.
        FakeSite.reset(good); FakeSite.ignoresRange = true
        try good["a"]!.prefix(70_000).write(to: f.folder.appendingPathComponent("test/a.part"))
        #expect(await tried() == "ready")
    }
}
