import Foundation
import PDFKit
import Registry
import Vision

struct ExtractText: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.each { input, progress in
            var pages: [String] = []
            if FileKind(url: input) == .pdf {
                let document = try PDFs.open(input, name: input.lastPathComponent)
                for i in 0..<document.pageCount {
                    try Task.checkCancellation()
                    guard let page = document.page(at: i) else { continue }
                    let text = page.string ?? ""
                    // A scan has no text of its own, or only a stray page number, so it's read as a picture.
                    pages.append(text.filter { !$0.isWhitespace }.count > 12 ? text : try Reader.text(in: PDFs.picture(of: page, dpi: 200)) )
                    progress(Double(i + 1) / Double(document.pageCount))
                }
            } else {
                pages = [try Reader.text(in: Pictures.upright(Pictures.open(input), name: input.lastPathComponent))]
            }
            let text = pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            guard !text.isEmpty else { throw Problem("No text was found in “\(input.lastPathComponent)”.") }
            let out = work.scratch("txt")
            try Data((text + "\n").utf8).write(to: out)
            return out
        }
    }
}

/// Reads the words in a picture, on this Mac.
enum Reader {
    /// macOS sometimes refuses text recognition when several programs ask at once, or right after an update while it
    /// prepares its models. Another try a moment later works, and the processor alone is the last resort.
    static func perform(_ request: VNImageBasedRequest, on image: CGImage) throws {
        for attempt in 1...4 {
            try Task.checkCancellation()
            do { return try VNImageRequestHandler(cgImage: image).perform([request]) } catch {
                guard attempt < 4 else { throw Problem("macOS couldn't read this picture just now. Try again in a moment.") }
                if attempt == 3 {
                    for (stage, devices) in (try? request.supportedComputeStageDevices) ?? [:] {
                        if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) { request.setComputeDevice(cpu, for: stage) }
                    }
                } else { Thread.sleep(forTimeInterval: Double(attempt) * 0.4) }
            }
        }
    }

    static func text(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate; request.usesLanguageCorrection = true; request.automaticallyDetectsLanguage = true
        try perform(request, on: image)
        var result = "", last: CGRect?
        for line in request.results ?? [] {
            guard let words = line.topCandidates(1).first?.string else { continue }
            let box = line.boundingBox
            if let last {
                let sameLine = abs(box.midY - last.midY) < min(box.height, last.height) * 0.5, gap = last.minY - box.maxY
                result += sameLine ? "\t" : gap > max(box.height, last.height) * 0.9 || gap < -last.height * 2 ? "\n\n" : "\n"
            }
            result += words; last = box
        }
        return result
    }
}
