import AppKit
import AVFoundation
import Metal

// demo render FROM TO FILE WIDTH | demo stills WIDTH FOLDER T T T | demo sheet FROM TO STEP COLUMNS FILE. Add "tall" for the upright version, and CUT=short for the 15-second one.
_ = NSApplication.shared
let words = CommandLine.arguments
func number(_ i: Int) -> Double { Double(words[i])! }
let rate = 60.0
/// How long the shutter stays open, as a part of a frame.
let shutter = 0.55

func shot(_ t: Double, _ p: Painter, plain: Bool = false, to target: MTLTexture? = nil) {
    let frame = p.frame, a = moment(t, frame), b = moment(t + shutter / rate, frame)
    // Faster pictures need more of them. This looks how far a few pieces travel while the shutter is open.
    var far = 0.0
    for (x, y) in zip(a.draws, b.draws) where a.draws.count == b.draws.count { for c in [SIMD4<Float>(-0.5, -0.5, 0, 1), .init(0.5, 0.5, 0, 1)] {
        func at(_ d: Moment.Draw) -> SIMD2<Double>? { let v = d.piece.spot * SIMD4<Float>(c.x * d.piece.size.x, c.y * d.piece.size.y, 0, 1); guard v.w > 1 else { return nil }; return .init(Double(v.x / v.w) * Double(p.wide) / 2, Double(v.y / v.w) * Double(p.high) / 2) }
        if let u = at(x), let v = at(y), abs(u.x) < Double(p.wide) * 1.2 || abs(v.x) < Double(p.wide) * 1.2 { far = max(far, simd_length(u - v)) } } }
    // And how far the picture's own middle and edge travel, since a big panel's corners can all be out of sight.
    let u = a.camera, v = b.camera; far = max(far, (hypot(v.x - u.x, v.y - u.y) * u.near + abs(v.near / u.near - 1) * 960) * Double(max(p.wide, p.high)) / 1920)
    let count = plain ? 4 : Int(clamp(far / 2, 8, 64))
    p.paint((0..<count).map { moment(t + shutter / rate * (Double($0) + 0.5) / Double(count), frame) }, seed: Int(t * rate), to: target)
}
func save(_ i: CGImage, _ file: String) { try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file)) }

switch words.count > 1 ? words[1] : "" {
case "stills":
    let w = Int(number(2)), p = Painter(wide: w, high: tall ? w * 16 / 9 : w * 9 / 16); for t in words.dropFirst(4) where t != "tall" { shot(Double(t)!, p); save(p.still(), "\(words[3])/t\(t).png") }
case "sheet":
    let from = number(2), to = number(3), step = number(4), across = Int(number(5)), w = tall ? 360 : 640, h = tall ? 640 : 360, p = Painter(wide: w, high: h), times = Array(stride(from: from, to: to - 1e-6, by: step)), down = (times.count + across - 1) / across
    let c = CGContext(data: nil, width: across * (w + 4), height: down * (h + 4), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!; c.setFillColor(.init(gray: 0.35, alpha: 1)); c.fill(.init(x: 0, y: 0, width: c.width, height: c.height))
    for (i, t) in times.enumerated() { shot(t, p, plain: true); let x = i % across * (w + 4) + 2, y = (down - 1 - i / across) * (h + 4) + 2; c.draw(p.still(), in: .init(x: x, y: y, width: w, height: h))
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: String(format: "%.2f", t), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .bold), .foregroundColor: NSColor.yellow])); c.textPosition = .init(x: x + 6, y: y + h - 18); CTLineDraw(l, c) }
    save(c.makeImage()!, words[6])
case "render":
    let from = number(2), to = number(3), w = Int(number(5)), h = tall ? w * 16 / 9 : w * 9 / 16, p = Painter(wide: w, high: h), file = URL(fileURLWithPath: words[4]); try? FileManager.default.removeItem(at: file)
    let writer = try! AVAssetWriter(outputURL: file, fileType: .mov), input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.proRes422HQ, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
    let sheet = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
    writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero); var cache: CVMetalTextureCache?; CVMetalTextureCacheCreate(nil, nil, gpu, nil, &cache)
    let first = Int((from * rate).rounded()), last = Int((to * rate).rounded()), began = Date.now
    for i in first..<last { autoreleasepool {
        var made: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, sheet.pixelBufferPool!, &made); var held: CVMetalTexture?; CVMetalTextureCacheCreateTextureFromImage(nil, cache!, made!, nil, .bgra8Unorm, w, h, 0, &held)
        shot(Double(i) / rate, p, to: CVMetalTextureGetTexture(held!)!); while !input.isReadyForMoreMediaData { usleep(300) }; sheet.append(made!, withPresentationTime: .init(value: CMTimeValue(i - first), timescale: 60))
    } }
    input.markAsFinished(); let done = DispatchSemaphore(value: 0); writer.finishWriting { done.signal() }; done.wait(); print(String(format: "%d frames in %.0f s", last - first, Date.now.timeIntervalSince(began)))
default: print("render, stills or sheet")
}
