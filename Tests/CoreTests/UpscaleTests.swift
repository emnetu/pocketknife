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
        let from = Self.ignoresRange ? 0 : range.flatMap { Int($0.dropFirst(6).prefix { $0 != "-" }) } ?? 0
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
        #expect(UpscaleModel.steady(1.15) == 1 && UpscaleModel.steady(2) == 2)
        // The badge stays put after a slightly slow run, and moves after a very slow one.
        #expect(UpscaleModel.recommended(for: .measured) { $0.id == "true" ? 1.15 : 1 }.id == "true" && UpscaleModel.recommended(for: .measured) { _ in 2 }.id == "fast")
        let detail = UpscaleModel.curated[2], small = Mac(chip: "Apple M2", cores: 10, memory: 16)
        #expect(detail.hasRoom(width: 3840, height: 2160, on: small) && !detail.hasRoom(width: 7680, height: 4320, on: small)); #expect(UpscaleModel.curated[0].hasRoom(width: 7680, height: 7680, on: Mac(chip: "Apple M1", cores: 8, memory: 8)))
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
        UpscaleModel(id: "test", name: "Test", engine: "", best: "", family: .seedVR2, files: files.sorted { $0.key < $1.key }.map { .init($0.key, $0.key, Int64($0.value.count), SHA256.hash(data: $0.value).map { String(format: "%02x", $0) }.joined(), "https://models.test/\($0.key)") }, memory: 1, held: .init(start: 0, perMegapixel: 0), cost: .init(start: 1, perMegapixel: 1), licence: "", credit: "", page: "")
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

    /// A safetensors file with this list and nothing but zeros in it.
    private func tensors(_ shapes: [String: [Int]]) -> Data {
        var at = 0, list: [String: Any] = [:]
        for (name, shape) in shapes.sorted(by: { $0.key < $1.key }) { let size = shape.reduce(2, *); list[name] = ["dtype": "F16", "shape": shape, "data_offsets": [at, at + size]]; at += size }
        let header = try! JSONSerialization.data(withJSONObject: list)
        return withUnsafeBytes(of: UInt64(header.count).littleEndian) { Data($0) } + header + Data(count: at)
    }
    private func plksr(out: Int = 48) -> [String: [Int]] {
        ["feats.0.weight": [8, 3, 3, 3], "feats.0.bias": [8], "feats.3.weight": [out, 8, 3, 3], "feats.3.bias": [out], "feats.1.channel_mixer.0.weight": [16, 8, 3, 3], "feats.1.channel_mixer.0.bias": [16], "feats.1.channel_mixer.2.weight": [8, 16, 3, 3], "feats.1.channel_mixer.2.bias": [8],
         "feats.1.lk.conv.weight": [2, 2, 17, 17], "feats.1.lk.conv.bias": [2], "feats.1.refine.weight": [8, 8, 1, 1], "feats.1.refine.bias": [8], "feats.1.norm.weight": [8], "feats.1.norm.bias": [8]]
    }

    @Test func readsOnlyModelLinks() {
        #expect(AddedModels.place(" https://huggingface.co/Some-One/a.model_4x ") == .init(owner: "Some-One", name: "a.model_4x"))
        #expect(AddedModels.place("huggingface.co/a/b/blob/main/dir/x.safetensors") == .init(owner: "a", name: "b", revision: "main", file: "dir/x.safetensors"))
        for bad in ["", "http://huggingface.co/a/b", "https://huggingface.co.evil.com/a/b", "https://evil.com/huggingface.co/a/b", "https://me@huggingface.co/a/b", "https://huggingface.co/datasets/a/b", "https://huggingface.co/a", "https://huggingface.co/a/../b", "https://huggingface.co/a/b%2F..", "file:///etc/passwd"] { #expect(AddedModels.place(bad) == nil, "\(bad)") }
    }

    @Test func onlyListsThatFitTheirFileAreRead() throws {
        func read(_ json: String, bytes: Int64 = 1000) throws -> Tensors { try Tensors(header: Data(json.utf8), fileBytes: bytes) }
        #expect(try read(#"{"__metadata__":{"a":"b"},"x":{"dtype":"F16","shape":[2,3],"data_offsets":[0,12]}}"#).all["x"]?.shape == [2, 3])
        for bad in [#"{"x":{"dtype":"F16","shape":[2,3],"data_offsets":[0,13]}}"#, #"{"x":{"dtype":"F16","shape":[900,3],"data_offsets":[0,5400]}}"#, #"{"x":{"dtype":"F16","shape":[-2,-3],"data_offsets":[0,12]}}"#, #"{"x":{"dtype":"F16","shape":[4611686018427387904,4,3],"data_offsets":[0,0]}}"#, #"{"x":{"dtype":"PY","shape":[1],"data_offsets":[0,1]}}"#, #"{"x":{"dtype":"F16","shape":[2],"data_offsets":[-4,0]}}"#, "[]", "nonsense"] { #expect(throws: Problem.self, "\(bad)") { try read(bad) } }
        #expect(throws: Problem.self) { try Tensors.size(Data([255, 255, 255, 255, 255, 255, 255, 127])) }
    }

    @Test func addsAModelFromALink() async throws {
        let f = try Fixture(), sha = String(repeating: "a", count: 40), file = tensors(plksr())
        func page(_ files: [(String, Data)]) -> Data { try! JSONSerialization.data(withJSONObject: ["sha": sha, "cardData": ["license": "mit"], "siblings": files.map { ["rfilename": $0.0, "lfs": ["sha256": SHA256.hash(data: $0.1).map { String(format: "%02x", $0) }.joined(), "size": $0.1.count]] }]) }
        func look(_ files: [(String, Data)], _ link: String = "https://huggingface.co/someone/model") async -> Result<UpscaleModel, Error> {
            FakeSite.reset(files.reduce(into: ["model": page(files)]) { $0[($1.0 as NSString).lastPathComponent] = $1.1 })
            do { return .success(try await AddedModels.look(link, configuration: FakeSite.configuration)) } catch { return .failure(error) }
        }
        func refusal(_ files: [(String, Data)]) async -> String { if case .failure(let e) = await look(files) { return "\((e as? Problem)?.errorDescription ?? "\(e)")" }; return "accepted" }
        #expect(await refusal([("model.pth", file)]).contains("can hide code"))
        #expect(await refusal([("notes.txt", file)]).contains("no safetensors"))
        #expect(await refusal([("a.safetensors", tensors(plksr(out: 3)))]).contains("without making them larger"))
        #expect(await refusal([("a.safetensors", tensors(["x.weight": [4]]))]).contains("isn't a kind"))
        #expect(await refusal([("a.safetensors", tensors(plksr().merging(["feats.1.extra": [1]]) { a, _ in a }))]).contains("version of RealPLKSR"))
        #expect(await refusal([("a.safetensors", file), ("b.safetensors", file)]).contains("2 models"))
        #expect(await refusal([("transformer/0.safetensors", file), ("vae/0.safetensors", file)]).contains("isn't a kind"))
        #expect(await refusal([("../../a.safetensors", file)]).contains("can't be used"))

        let model = try await look([("a.safetensors", file), ("a.pth", Data("code".utf8))]).get()
        #expect(model.isAdded && model.family == .realPLKSR && model.licence == "mit" && model.bytes == file.count && model.files[0].name == "model.safetensors" && model.files[0].address?.path == "/someone/model/resolve/\(sha)/a.safetensors")
        // Only the page and the start of the file were asked for.
        #expect(FakeSite.asked.count == 3 && FakeSite.asked[1] == "bytes=0-7", "\(FakeSite.asked)")
        let store = ModelStore(folder: f.folder, configuration: FakeSite.configuration)
        try store.add(model); try store.add(model); #expect(store.all.count == 4); store.download(model); await store.settle(model); #expect(store.state(model) == .ready)
        let again = ModelStore(folder: f.folder, configuration: FakeSite.configuration); #expect(again.added == [model] && again.state(model) == .ready)
        try await again.delete(model); #expect(again.added.isEmpty && ModelStore(folder: f.folder).added.isEmpty)
        // A list someone has tampered with is ignored.
        let bad = UpscaleModel(id: model.id, name: "x", engine: "", best: "", family: .realPLKSR, files: [.init("model", "../../x.safetensors", 100, model.files[0].sha256, model.files[0].address?.absoluteString)], memory: 8, held: model.held, cost: model.cost, licence: "", credit: "", page: "")
        try AddedModels.save([bad], in: f.folder); #expect(AddedModels.saved(in: f.folder).isEmpty)
    }

    /// Real pages on Hugging Face, read but not downloaded.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LIVE_MODELS"] != nil)) func readsRealPages() async throws {
        for (link, family) in [("https://huggingface.co/Phips/4xNature_realplksr_dysample", UpscaleModel.Family.realPLKSR), ("https://huggingface.co/AbstractFramework/seedvr2-3b-8bit", .seedVR2), ("https://huggingface.co/dissembill/seedvr2-3b-mflux-q4/tree/main", .seedVR2), ("huggingface.co/Phips/4xNomosWebPhoto_RealPLKSR/blob/main/4xNomosWebPhoto_RealPLKSR.safetensors", .realPLKSR)] {
            let model = try await AddedModels.look(link); #expect(model.family == family, "\(link)"); print("LIVE", model.name, model.engine, ModelStore.text(model.bytes), model.memory, model.licence, model.cost, model.files.map(\.name))
        }
        for link in ["https://huggingface.co/Phips/1xDeJPG_realplksr_otf", "https://huggingface.co/mlx-community/SeedVR2-3B-mlx", "https://huggingface.co/ByteDance-Seed/SeedVR2-3B", "https://huggingface.co/benc0/SeedVR2-7B-mlx", "https://huggingface.co/no-such-owner-here/nothing", "https://huggingface.co/openai-community/gpt2"] {
            do { let m = try await AddedModels.look(link); Issue.record("accepted \(m.name)") } catch { print("LIVE", link.split(separator: "/").last!, "->", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
        }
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
