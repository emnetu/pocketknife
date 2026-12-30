import CryptoKit
import Foundation
import Registry

/// The first part of a safetensors file: a list of what is in it, and never any code.
struct Tensors {
    struct Entry: Equatable { let shape: [Int], type: String }
    let all: [String: Entry]
    static let longest = 8_000_000

    /// Checks that everything listed really fits inside the file, so a made-up list can't send the reader astray.
    init(header: Data, fileBytes: Int64) throws {
        let broken = Problem("One of its files isn't a proper safetensors file.")
        guard let list = try? JSONSerialization.jsonObject(with: header) as? [String: Any], list.count < 20_000 else { throw broken }
        let room = fileBytes - 8 - Int64(header.count), width = ["F64": 8, "F32": 4, "F16": 2, "BF16": 2, "I64": 8, "I32": 4, "U32": 4, "I16": 2, "U16": 2, "I8": 1, "U8": 1, "BOOL": 1]
        var found: [String: Entry] = [:]
        for (name, value) in list where name != "__metadata__" {
            guard let entry = value as? [String: Any], let type = entry["dtype"] as? String, let each = width[type], let shape = entry["shape"] as? [Int], shape.count <= 8,
                  let place = entry["data_offsets"] as? [Int], place.count == 2, place[0] >= 0, place[1] >= place[0], Int64(place[1]) <= room else { throw broken }
            var size = each
            for side in shape {
                let (next, tooFar) = size.multipliedReportingOverflow(by: side)
                guard side >= 0, !tooFar else { throw broken }
                size = next
            }
            guard size == place[1] - place[0] else { throw broken }
            found[name] = Entry(shape: shape, type: type)
        }
        all = found
    }
    init(all: [String: Entry]) { self.all = all }
    static func size(_ first: Data) throws -> Int {
        guard first.count >= 8 else { throw Problem("One of its files is empty.") }
        let size = first.prefix(8).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
        guard size > 1, size <= longest else { throw Problem("One of its files isn't a proper safetensors file.") }
        return Int(size)
    }
    init(file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file); defer { try? handle.close() }
        let size = try Self.size(handle.read(upToCount: 8) ?? Data())
        try self.init(header: handle.read(upToCount: size) ?? Data(), fileBytes: ModelStore.size(file) ?? 0)
    }
    static func joined(_ parts: [Tensors]) -> Tensors { Tensors(all: parts.reduce(into: [:]) { $0.merge($1.all) { a, _ in a } }) }

    /// One line that stands for every name and size, the same whether the numbers are stored in full or squeezed to 4 or 8 bits.
    var outline: String {
        var lines: [String] = []
        for (name, entry) in all {
            let owner = name.split(separator: ".").dropLast().joined(separator: ".")
            if name.hasSuffix(".scales") || name.hasSuffix(".biases") && all[owner + ".scales"] != nil { continue }
            var shape = entry.shape
            if name.hasSuffix(".weight"), let scales = all[owner + ".scales"]?.shape.last, let stored = shape.last, scales > 0 {
                let full = scales * 64, bits = Double(stored * 32) / Double(full)
                shape[shape.count - 1] = entry.type == "U32" && [4, 6, 8].contains(bits) ? full : -1
            }
            lines.append(name + " " + shape.map(String.init).joined(separator: ","))
        }
        return SHA256.hash(data: Data(lines.sorted().joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether this is a RealPLKSR that enlarges four times, piece by piece.
    func checkRealPLKSR() throws {
        guard let first = all["feats.0.weight"]?.shape, first.count == 4, all.keys.contains(where: { $0.hasSuffix(".lk.conv.weight") }) else { throw Problem("It isn't a kind of model this app can run. RealPLKSR works, and so do SeedVR2 3B and Kandinsky ImageSR 2.0 Flash in the layout mflux saves.") }
        let d = first[0], blocks = all.keys.filter { $0.hasSuffix(".lk.conv.weight") }.count, last = "feats.\(blocks + 2)"
        guard let out = all["\(last).weight"]?.shape.first else { throw Problem("It's a version of RealPLKSR this app can't run.") }
        guard out == 48 else { throw Problem(out == 3 ? "It cleans pictures up without making them larger. This tool needs a RealPLKSR that enlarges 4x." : "It doesn't enlarge 4x, which is the only RealPLKSR size this tool runs.") }
        guard (8...256).contains(d), d % 4 == 0, blocks <= 100 else { throw Problem("It's a version of RealPLKSR this app can't run.") }
        var want: [String: [Int]] = ["feats.0.weight": [d, 3, 3, 3], "feats.0.bias": [d], "\(last).weight": [48, d, 3, 3], "\(last).bias": [48]]
        for i in 1...blocks {
            let n = "feats.\(i)", large = all["\(n).lk.conv.weight"]?.shape ?? [], p = large.first ?? 0, k = large.last ?? 0
            guard p > 0, p < d, k % 2 == 1, k <= 31 else { throw Problem("It's a version of RealPLKSR this app can't run.") }
            want.merge(["\(n).channel_mixer.0.weight": [2 * d, d, 3, 3], "\(n).channel_mixer.0.bias": [2 * d], "\(n).channel_mixer.2.weight": [d, 2 * d, 3, 3], "\(n).channel_mixer.2.bias": [d], "\(n).lk.conv.weight": [p, p, k, k], "\(n).lk.conv.bias": [p],
                        "\(n).refine.weight": [d, d, 1, 1], "\(n).refine.bias": [d], "\(n).norm.weight": [d], "\(n).norm.bias": [d]]) { a, _ in a }
            if all["\(n).attn.f.0.weight"] != nil { want["\(n).attn.f.0.weight"] = [d, d, 3, 3]; want["\(n).attn.f.0.bias"] = [d] }
        }
        if all.keys.contains(where: { $0.hasPrefix("to_img.") }) {
            want.merge(["to_img.init_pos": [1, 128, 1, 1], "to_img.offset.weight": [128, 48, 1, 1], "to_img.offset.bias": [128], "to_img.scope.weight": [128, 48, 1, 1], "to_img.end_conv.weight": [3, 48, 1, 1], "to_img.end_conv.bias": [3]]) { a, _ in a }
        }
        guard all.mapValues(\.shape) == want, all.values.allSatisfy({ ["F16", "BF16", "F32"].contains($0.type) }) else { throw Problem("It's a version of RealPLKSR this app can't run.") }
    }
}

/// Models people add themselves, by pasting a Hugging Face link.
/// Only files of numbers are ever fetched. What is in them is checked before the download and again after it, and nothing from the page is run.
public enum AddedModels {
    struct Place: Equatable { var owner: String, name: String; var revision: String? = nil, file: String? = nil }

    static func place(_ text: String) -> Place? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let url = URLComponents(string: text), url.scheme == "https", ["huggingface.co", "www.huggingface.co", "hf.co"].contains(url.host?.lowercased()), url.port == nil, url.user == nil else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, !["datasets", "spaces", "models", "docs", "papers", "collections", "api"].contains(parts[0]), parts.allSatisfy(plain) else { return nil }
        var place = Place(owner: parts[0], name: parts[1])
        if parts.count >= 4, ["blob", "resolve", "tree"].contains(parts[2]) { place.revision = parts[3]; if parts.count > 4 { place.file = parts[4...].joined(separator: "/") } }
        return place
    }
    private static func plain(_ part: String) -> Bool { part != "." && part != ".." && part.count < 200 && part.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-+ ".unicodeScalars.contains($0) } }

    private struct Page: Decodable {
        struct Sibling: Decodable { struct Large: Decodable { let sha256: String, size: Int64 }; let rfilename: String, lfs: Large? }
        /// The licence can be one word or a list, and may be missing.
        struct Card: Decodable {
            let license: String?
            enum Keys: String, CodingKey { case license }
            init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: Keys.self); license = (try? c.decode(String.self, forKey: .license)) ?? (try? c.decode([String].self, forKey: .license))?.joined(separator: ", ") }
        }
        let sha: String, siblings: [Sibling]?, cardData: Card?
    }

    /// Reads the page and the start of each file, and says what the model is and what it needs. Downloads nothing else.
    public static func look(_ text: String, configuration: URLSessionConfiguration = .ephemeral) async throws -> UpscaleModel {
        guard let place = place(text) else { throw Problem("Paste the address of a model on huggingface.co.") }
        let session = URLSession(configuration: configuration); defer { session.finishTasksAndInvalidate() }
        let home = "https://huggingface.co/", repo = "\(place.owner)/\(place.name)"
        guard let address = link(home + "api/models/" + repo + (place.revision.map { "/revision/" + $0 } ?? ""), query: "blobs=true") else { throw Problem("Paste the address of a model on huggingface.co.") }
        let (data, status) = try await read(session, address, from: 0, count: 20_000_000)
        guard status == 200 else { throw Problem([401, 403, 404].contains(status) ? "There's no public model at that address." : "Hugging Face answered with an error (\(status)). Try again later.") }
        guard let page = try? JSONDecoder().decode(Page.self, from: data), page.sha.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil else { throw Problem("That page couldn't be read.") }

        let every = page.siblings ?? [], safe = every.filter { $0.rfilename.lowercased().hasSuffix(".safetensors") }
        guard !safe.isEmpty else {
            let others = every.contains { [".pth", ".pt", ".ckpt", ".bin", ".pkl"].contains(where: $0.rfilename.lowercased().hasSuffix) }
            throw Problem(others ? "Its files are in a format that can hide code, so they can't be added. Look for a version with safetensors files." : "It has no safetensors files, which is the only kind that can be added.")
        }
        func large(_ sibling: Page.Sibling) throws -> Page.Sibling.Large {
            guard let info = sibling.lfs, info.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil, info.size > 8 else { throw Problem("Hugging Face gives no checksum for its files, so they can't be checked.") }
            return info
        }
        func source(_ sibling: Page.Sibling) throws -> URL {
            guard sibling.rfilename.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && plain(String($0)) }), let url = link(home + repo + "/resolve/\(page.sha)/" + sibling.rfilename) else { throw Problem("One of its files has a name that can't be used.") }
            return url
        }
        func header(_ sibling: Page.Sibling) async throws -> Tensors {
            let url = try source(sibling), info = try large(sibling)
            let (first, _) = try await read(session, url, from: 0, count: 8), size = try Tensors.size(first), (list, status) = try await read(session, url, from: 8, count: size)
            guard status == 206 || status == 200, list.count == size else { throw Problem("One of its files couldn't be read.") }
            return try Tensors(header: list, fileBytes: info.size)
        }
        func files(_ role: String, _ list: [Page.Sibling]) throws -> [UpscaleModel.File] {
            try list.enumerated().map { i, s in let info = try large(s); return .init(role, list.count > 1 ? "\(role)-\(i).safetensors" : "\(role).safetensors", info.size, info.sha256, try source(s).absoluteString) }
        }
        func finished(_ like: UpscaleModel, _ files: [UpscaleModel.File], title: String, cost: UpscaleModel.Cost) -> UpscaleModel {
            let extra = Double(files.reduce(0) { $0 + $1.bytes } - like.bytes) / 1_000_000_000
            let id = SHA256.hash(data: Data(files.map { $0.sha256 }.joined().utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
            return UpscaleModel(id: "hf-" + id, name: String(title.prefix(60)), engine: like.engine, best: "Added by you, from \(place.owner)", family: like.family, files: files, memory: like.memory + max(0, Int((extra - 0.1).rounded(.up))), held: .init(start: like.held.start + max(0, extra), perMegapixel: like.held.perMegapixel), cost: cost,
                                licence: String((page.cardData?.license ?? "Not stated").prefix(60)), credit: place.owner, page: home + repo)
        }

        let transformer = safe.filter { $0.rfilename.hasPrefix("transformer/") }.sorted { $0.rfilename < $1.rfilename }, vae = safe.filter { $0.rfilename.hasPrefix("vae/") }.sorted { $0.rfilename < $1.rfilename }
        if !transformer.isEmpty, !vae.isEmpty, transformer.count + vae.count <= 24 {
            var parts: [String: Tensors] = [:]
            for (role, list) in [("transformer", transformer), ("vae", vae)] { var all: [Tensors] = []; for file in list { all.append(try await header(file)) }; parts[role] = .joined(all) }
            let family = try family(parts), like = UpscaleModel.curated.first { $0.family == family }!
            // SeedVR2 also needs one small file that isn't part of the model, and it's always the same one.
            return finished(like, try files("transformer", transformer) + files("vae", vae) + like.files.filter { $0.role == "prompt" }, title: place.name, cost: like.cost)
        }
        let picked = place.file.map { name in safe.filter { $0.rfilename == name } } ?? safe
        guard !picked.isEmpty else { throw Problem("That link isn't to a safetensors file.") }
        // Pages often hold other things beside the model, so each file is looked at.
        var works: [(file: Page.Sibling, inside: Tensors)] = [], why: Error?
        for file in picked.prefix(8) { let inside = try await header(file); do { _ = try family(["model": inside]); works.append((file, inside)) } catch { why = why ?? error } }
        guard let one = works.first else { throw why! }
        guard works.count == 1 else { throw Problem("That page has \(works.count) models. Open one of its safetensors files and paste that link.") }
        let parts = ["model": one.inside], family = try family(parts), like = UpscaleModel.curated.first { $0.family == family }!
        // More numbers to work through means more time, in step.
        let size = Double(parts["model"]!.all.values.reduce(0) { $0 + $1.shape.reduce(1, *) }) / 7_390_000
        let title = place.file.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".safetensors", with: "") } ?? place.name
        return finished(like, try files("model", [one.file]), title: title, cost: .init(start: like.cost.start, perMegapixel: like.cost.perMegapixel * max(size, 0.2)))
    }

    /// Which of the kinds this app runs a set of files is, going by what is in them and not by what the page says.
    static func family(_ parts: [String: Tensors]) throws -> UpscaleModel.Family {
        if let model = parts["model"] { try model.checkRealPLKSR(); return .realPLKSR }
        let outlines = parts.mapValues(\.outline)
        guard let found = UpscaleModel.outlines.first(where: { $0.value.allSatisfy { outlines[$0.key] == $0.value } }) else { throw Problem("It isn't a kind of model this app can run. RealPLKSR works, and so do SeedVR2 3B and Kandinsky ImageSR 2.0 Flash in the layout mflux saves.") }
        return found.key
    }
    /// The same check on the files that arrived.
    static func check(_ model: UpscaleModel, in folder: URL) throws {
        let parts = Dictionary(grouping: model.files.filter { $0.role != "prompt" }, by: \.role)
        guard try family(parts.mapValues { try .joined($0.map { try Tensors(file: folder.appendingPathComponent($0.name)) }) }) == model.family else { throw Problem("Its files don't match what its page said.") }
    }

    private static func link(_ text: String, query: String? = nil) -> URL? {
        guard var parts = URLComponents(string: "https://huggingface.co") else { return nil }
        parts.path = String(text.dropFirst("https://huggingface.co".count)); parts.query = query
        return parts.url
    }
    /// Keeps asking for the same few bytes when the site hands over to its storage server.
    private final class Follow: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let range: String?
        init(_ range: String?) { self.range = range }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard newRequest.url?.scheme == "https" else { return completionHandler(nil) }
            var next = newRequest; next.setValue(range, forHTTPHeaderField: "Range"); completionHandler(next)
        }
    }
    /// Reads part of a file and hangs up, even if the server would send all of it.
    private static func read(_ session: URLSession, _ url: URL, from: Int, count: Int) async throws -> (Data, Int) {
        let range = url.path.contains("/resolve/") ? "bytes=\(from)-\(from + count - 1)" : nil
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(range, forHTTPHeaderField: "Range"); if range != nil { request.setValue("identity", forHTTPHeaderField: "Accept-Encoding") }
        let (bytes, response) = try await session.bytes(for: request, delegate: Follow(range)), status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 206 else { bytes.task.cancel(); return (Data(), status) }
        var data = Data(), skip = status == 200 && range != nil ? from : 0
        for try await byte in bytes { if skip > 0 { skip -= 1; continue }; data.append(byte); if data.count == count { break } }
        bytes.task.cancel()
        return (data, status)
    }

    // MARK: The list

    /// What was added before. Anything that no longer looks like something this file made is left out.
    static func saved(in folder: URL) -> [UpscaleModel] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("added.json")), let list = try? JSONDecoder().decode([UpscaleModel].self, from: data) else { return [] }
        return list.filter { model in
            model.id.range(of: "^hf-[0-9a-f]{12}$", options: .regularExpression) != nil && !model.files.isEmpty && model.files.allSatisfy { file in
                file.name.range(of: "^[a-z]+(-[0-9]+)?\\.safetensors$", options: .regularExpression) != nil && file.bytes > 8 && file.sha256.count == 64
                    && file.address?.scheme == "https" && file.address?.host() == "huggingface.co" && file.address?.path.range(of: "/resolve/[0-9a-f]{40}/", options: .regularExpression) != nil
            }
        }
    }
    static func save(_ list: [UpscaleModel], in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: folder.appendingPathComponent("added.json"), options: .atomic)
    }
}
