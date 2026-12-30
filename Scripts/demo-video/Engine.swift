import AppKit
import AVFoundation
import CoreText
import Metal
import MetalPerformanceShaders
import simd

// Draws the launch video: flat pieces in a 3D space, one camera, and real motion blur. Cut.swift says what happens when.

let place = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEMO"] ?? "build/demo-video")
let gpu = MTLCreateSystemDefaultDevice()!, line = gpu.makeCommandQueue()!

let shaders = """
#include <metal_stdlib>
using namespace metal;
struct Piece { float4x4 spot; float4 uv; float4 tint; float2 size; float radius; float opacity; float blur; float kind; float wide; float spare; };
struct Out { float4 at [[position]]; float2 uv; float2 p; };
vertex Out corner(uint v [[vertex_id]], constant Piece& k [[buffer(0)]]) {
  float2 c = float2(v & 1, v >> 1); Out o; float grow = k.kind == 3 ? k.wide * 3 : k.kind == 1 || k.kind == 5 ? 0 : 1.5;
  float2 p = (c - 0.5) * (k.size + 2 * grow); o.at = k.spot * float4(p, 0, 1); o.p = p; o.uv = mix(k.uv.xy, k.uv.zw, (p / k.size) + 0.5); return o;
}
float box(float2 p, float2 half_, float r) { float2 q = abs(p) - half_ + r; return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r; }
fragment float4 paint(Out in [[stage_in]], constant Piece& k [[buffer(0)]], texture2d<float> pic [[texture(0)]], texture2d_array<float> soft [[texture(1)]], texture3d<float> look [[texture(2)]]) {
  constexpr sampler s(filter::linear, mip_filter::linear, max_anisotropy(12), address::clamp_to_edge), g(filter::linear, address::clamp_to_edge);
  int kind = int(k.kind + 0.5); float2 half_ = k.size / 2;
  if (kind == 3) { // a soft shadow or glow of a rounded box
    float d = box(in.p, half_, min(k.radius, min(half_.x, half_.y))); float a = 1 - smoothstep(-k.wide * 1.6, k.wide * 2.4, d); return float4(k.tint.rgb * a * a, a * a) * k.tint.a * k.opacity;
  }
  if (kind == 4) { float d = length(in.p / half_); float a = exp(-d * d * 3.2) * smoothstep(1.0, 0.55, d); return float4(k.tint.rgb * a, a) * k.opacity * k.tint.a; } // light, added
  if (kind == 1) { // words, from sharp to soft
    float level = clamp(k.blur, 0.0, 1.0) * 5; float low = floor(level); float a = mix(soft.sample(g, in.uv, uint(low)).r, soft.sample(g, in.uv, uint(min(low + 1, 5.0))).r, level - low); a *= k.opacity;
    return float4(k.tint.rgb * a, a) * k.tint.a;
  }
  float d = box(in.p, half_, k.radius), edge = max(fwidth(d), 1e-4), in_ = saturate(0.5 - d / edge);
  if (kind == 2) { float a = in_ * k.opacity * k.tint.a; if (k.wide > 0) a *= saturate(0.5 + (d + k.wide) / edge); return float4(k.tint.rgb * a, a); }
  float4 c = k.blur > 0 ? pic.sample(s, in.uv, bias(k.blur)) : pic.sample(s, in.uv);
  if (kind == 5) return c * k.opacity; // the pointer, already in our colours
  if (k.spare > 0.5) { c.rgb = c.a > 0.001 ? c.rgb / c.a : c.rgb; } else c.a = 1;
  c.rgb = look.sample(g, c.rgb * (32.0 / 33.0) + 0.5 / 33.0).rgb; c.rgb = mix(c.rgb, k.tint.rgb, k.tint.a);
  return float4(c.rgb * c.a, c.a) * in_ * k.opacity;
}
vertex Out whole(uint v [[vertex_id]]) { float2 c = float2(v & 1, v >> 1); Out o; o.at = float4(c * 2 - 1, 0, 1); o.uv = float2(c.x, 1 - c.y); o.p = c; return o; }
float3 toLight(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }
float3 toScreen(float3 c) { return select(1.055 * pow(max(c, 0.0), 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }
fragment float4 gather(Out in [[stage_in]], texture2d<float> pic [[texture(0)]], constant float& part [[buffer(0)]]) { return float4(toLight(saturate(pic.read(uint2(in.at.xy)).rgb)) * part, part); }
struct Finish { float dark; float grain; float seed; float vignette; float2 size; };
fragment float4 finish(Out in [[stage_in]], texture2d<float> pic [[texture(0)]], constant Finish& f [[buffer(0)]]) {
  float4 c = pic.read(uint2(in.at.xy)); float3 rgb = toScreen(c.rgb / max(c.a, 1e-5)); float2 q = in.uv - 0.5; rgb *= 1 - f.vignette * smoothstep(0.35, 0.95, length(q * float2(1.0, 0.8)) * 1.25);
  float n = fract(sin(dot(in.at.xy + f.seed * 71.3, float2(12.9898, 78.233))) * 43758.5453), m = fract(sin(dot(in.at.yx + f.seed * 37.7, float2(39.346, 11.135))) * 24634.6345);
  rgb += (n + m - 1) * f.grain; return float4(saturate(rgb * (1 - f.dark)), 1);
}
"""
struct Piece { var spot = matrix_identity_float4x4, uv = SIMD4<Float>(0, 0, 1, 1), tint = SIMD4<Float>(0, 0, 0, 0), size = SIMD2<Float>(1, 1), radius: Float = 0, opacity: Float = 1, blur: Float = 0, kind: Float = 0, wide: Float = 0, spare: Float = 0 }
struct Finish { var dark: Float = 0, grain: Float = 0.006, seed: Float = 0, vignette: Float = 0.22, size = SIMD2<Float>(1, 1) }

// MARK: Numbers

func clamp(_ x: Double, _ a: Double = 0, _ b: Double = 1) -> Double { min(b, max(a, x)) }
func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func part(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp((t - a) / max(1e-6, b - a)) }
func outCubic(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
func outExpo(_ t: Double) -> Double { t >= 1 ? 1 : 1 - pow(2, -10 * t) }
func inCubic(_ t: Double) -> Double { t * t * t }
func inOut(_ t: Double) -> Double { t * t * (3 - 2 * t) }
/// Slow off, very quick through the middle, slow in. `sharp` says how quick.
func whip(_ t: Double, _ sharp: Double = 3.4, _ late: Double = 0.5) -> Double { let u = pow(t, log(0.5) / log(late)); return u < 0.5 ? 0.5 * pow(2 * u, sharp) : 1 - 0.5 * pow(2 * (1 - u), sharp) }
/// A spring let go at 0, on its way to 1.
func spring(_ t: Double, _ response: Double = 0.4, _ damping: Double = 0.78) -> Double {
    guard t > 0 else { return 0 }
    let w = 2 * .pi / response, d = min(damping, 0.9999), wd = w * sqrt(1 - d * d); return 1 - exp(-d * w * t) * (cos(wd * t) + d * w / wd * sin(wd * t))
}
/// The song starts at 14.234 s, at the end of a short pause. The first full hit, at 14.284 s, lands three frames in.
struct Beat { static let first = 0.05, long = 0.444444; static func at(_ n: Double) -> Double { first + long * n } }

// MARK: Pictures

enum Colours {
    /// From this display's own colours to sRGB, as a cube.
    static let cube: MTLTexture = {
        let n = 33, from = NSScreen.main?.colorSpace?.cgColorSpace ?? CGDisplayCopyColorSpace(CGMainDisplayID()), to = CGColorSpace(name: CGColorSpace.sRGB)!
        var source = [Float](repeating: 1, count: n * n * n * 4), i = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n { source[i] = Float(r) / 32; source[i + 1] = Float(g) / 32; source[i + 2] = Float(b) / 32; i += 4 } } }
        let info = CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        let data = source.withUnsafeBytes { Data($0) }, image = CGImage(width: n * n, height: n, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: n * n * 16, space: from, bitmapInfo: .init(rawValue: info), provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false, intent: .relativeColorimetric)!
        // Rows are blue, each n*n wide: green then red.
        var made = [Float](repeating: 0, count: source.count)
        made.withUnsafeMutableBytes { p in let c = CGContext(data: p.baseAddress, width: n * n, height: n, bitsPerComponent: 32, bytesPerRow: n * n * 16, space: to, bitmapInfo: info)!; c.interpolationQuality = .none; c.setBlendMode(.copy); c.draw(image, in: .init(x: 0, y: 0, width: n * n, height: n)) }
        let d = MTLTextureDescriptor(); d.textureType = .type3D; d.pixelFormat = .rgba32Float; d.width = n; d.height = n; d.depth = n; d.usage = .shaderRead
        let t = gpu.makeTexture(descriptor: d)!
        // Half floats would filter faster, but this is read once a pixel.
        made.withUnsafeBytes { t.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 16, bytesPerImage: n * n * 16) }
        return t
    }()
}
func picture(_ image: CGImage, smaller: Double = 1) -> MTLTexture {
    let w = Int(Double(image.width) * smaller), h = Int(Double(image.height) * smaller), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: true); d.usage = [.shaderRead, .renderTarget]
    let t = gpu.makeTexture(descriptor: d)!; var bytes = [UInt8](repeating: 0, count: w * h * 4)
    bytes.withUnsafeMutableBytes { p in let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!; c.interpolationQuality = .high; c.draw(image, in: .init(x: 0, y: 0, width: w, height: h)); t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: p.baseAddress!, bytesPerRow: w * 4) }
    let b = line.makeCommandBuffer()!, e = b.makeBlitCommandEncoder()!; e.generateMipmaps(for: t); e.endEncoding(); b.commit(); return t
}

/// One filmed take: its pictures by moment, and where the pointer was.
final class Take {
    let name: String, asset: AVURLAsset, times: [Double], path: [[Double]], marks: [String: [Double]], part: CGRect, slow: Double, wide: Int, high: Int, clear: Bool
    private var reader: AVAssetReader?, output: AVAssetReaderTrackOutput?, next = 0, kept: [(Int, MTLTexture)] = [], spare: [MTLTexture] = []
    private static let cache: CVMetalTextureCache = { var c: CVMetalTextureCache?; CVMetalTextureCacheCreate(nil, nil, gpu, nil, &c); return c! }()
    init(_ name: String, clear: Bool = false) {
        let file = place.appendingPathComponent("takes/\(name).json"), said = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any], p = said["part"] as! [Double], grain = said["grain"] as! Double
        self.name = name; self.clear = clear; asset = AVURLAsset(url: file.deletingPathExtension().appendingPathExtension("mov")); times = said["times"] as! [Double]; path = said["path"] as! [[Double]]; slow = said["slow"] as! Double
        part = .init(x: p[0], y: p[1], width: p[2], height: p[3]); wide = Int(p[2] * grain) / 2 * 2; high = Int(p[3] * grain) / 2 * 2
        var m: [String: [Double]] = [:]; for one in said["marks"] as! [[String: Any]] { m[one["name"] as! String, default: []].append(one["at"] as! Double) }; marks = m
    }
    /// When something happened. Counts from 0 when it happened more than once.
    func mark(_ name: String, _ n: Int = 0) -> Double { guard let m = marks[name], m.count > n else { fatalError("\(self.name) has no \(name)") }; return m[n] }
    func pointer(_ at: Double) -> CGPoint {
        var a = 0, b = path.count - 1; if at <= path[0][0] { return .init(x: path[0][1], y: path[0][2]) }; if at >= path[b][0] { return .init(x: path[b][1], y: path[b][2]) }
        while b - a > 1 { let m = (a + b) / 2; if path[m][0] <= at { a = m } else { b = m } }
        let t = (at - path[a][0]) / max(1e-6, path[b][0] - path[a][0]); return .init(x: mix(path[a][1], path[b][1], t), y: mix(path[a][2], path[b][2], t))
    }
    func index(_ at: Double) -> Int { var a = 0, b = times.count - 1; while b - a > 1 { let m = (a + b) / 2; if times[m] <= at { a = m } else { b = m } }; return abs(times[b] - at) < abs(times[a] - at) ? b : a }
    func picture(_ at: Double) -> MTLTexture {
        let want = index(at); if let have = kept.first(where: { $0.0 == want }) { return have.1 }
        if reader == nil || want < next || want > next + 90 { open(want) }
        while true {
            guard let sample = output!.copyNextSampleBuffer() else { print("ran out of", name, want, next); if let last = kept.last { return last.1 }; fatalError("no picture in \(name)") }
            let i = Int((CMSampleBufferGetPresentationTimeStamp(sample).seconds * 60).rounded()); next = i + 1
            guard i >= want, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let t = keep(buffer); kept.append((i, t)); if kept.count > 4 { spare.append(kept.removeFirst().1) }; return t
        }
    }
    /// Every picture at half size, held at once, for when many pieces of one take each run on their own time.
    lazy var album: [MTLTexture] = {
        let r = try! AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: asset.tracks(withMediaType: .video)[0], outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]); r.add(o); r.startReading(); var all: [MTLTexture] = []
        while let sample = o.copyNextSampleBuffer() { guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let big = keep(buffer), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: big.width / 2, height: big.height / 2, mipmapped: true); d.usage = .shaderRead; d.storageMode = .private; let t = gpu.makeTexture(descriptor: d)!, b = line.makeCommandBuffer()!, e = b.makeBlitCommandEncoder()!
            let levels = min(t.mipmapLevelCount, big.mipmapLevelCount - 1); e.copy(from: big, sourceSlice: 0, sourceLevel: 1, to: t, destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: levels); e.endEncoding(); b.commit(); b.waitUntilCompleted(); spare.append(big); all.append(t) }
        return all
    }()
    private func open(_ from: Int) {
        reader?.cancelReading(); let r = try! AVAssetReader(asset: asset), track = asset.tracks(withMediaType: .video)[0]
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]); o.alwaysCopiesSampleData = false
        r.add(o); r.timeRange = .init(start: .init(value: CMTimeValue(from), timescale: 60), duration: .positiveInfinity); guard r.startReading() else { fatalError("can't read \(name): \(String(describing: r.error))") }; reader = r; output = o; next = from
    }
    private func keep(_ buffer: CVPixelBuffer) -> MTLTexture {
        var held: CVMetalTexture?; CVMetalTextureCacheCreateTextureFromImage(nil, Self.cache, buffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &held); let from = CVMetalTextureGetTexture(held!)!
        let to = spare.popLast() ?? { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: from.width, height: from.height, mipmapped: true); d.usage = [.shaderRead, .renderTarget]; d.storageMode = .private; return gpu.makeTexture(descriptor: d)! }()
        let b = line.makeCommandBuffer()!, e = b.makeBlitCommandEncoder()!; e.copy(from: from, sourceSlice: 0, sourceLevel: 0, to: to, destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: 1); e.generateMipmaps(for: to); e.endEncoding(); b.addCompletedHandler { _ in _ = held; _ = buffer }; b.commit(); return to
    }
}

/// Words as shapes, with softer and softer copies for coming into focus.
final class Word { let soft: MTLTexture, size: CGSize, pad: Double
    init(_ soft: MTLTexture, _ size: CGSize, _ pad: Double) { self.soft = soft; self.size = size; self.pad = pad } }
enum Type {
    private static var made: [String: Word] = [:]
    /// Drawn this many times larger than the 1920-wide space, so it holds in 4K and in a push-in.
    static let fine = 3.0
    static func font(_ size: Double, _ weight: NSFont.Weight, _ round: Bool = false, digits: Bool = false) -> NSFont {
        var f = NSFont.systemFont(ofSize: size, weight: weight); if round, let d = f.fontDescriptor.withDesign(.rounded) { f = NSFont(descriptor: d, size: size)! }
        if digits { f = NSFont(descriptor: f.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]]]), size: size) ?? f }; return f
    }
    static func text(_ s: String, _ size: Double, _ weight: NSFont.Weight, _ round: Bool = false, digits: Bool = false) -> NSAttributedString { .init(string: s, attributes: [.font: font(size, weight, round, digits: digits), .kern: -size * (size > 60 ? 0.026 : 0.012), .foregroundColor: NSColor.white]) }
    static func width(_ s: String, _ size: Double, _ weight: NSFont.Weight, _ round: Bool = false, digits: Bool = false) -> Double { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text(s, size, weight, round, digits: digits)), nil, nil, nil) }
    static func word(_ s: String, _ size: Double, _ weight: NSFont.Weight, _ round: Bool = false, digits: Bool = false) -> Word {
        let key = "\(s)|\(size)|\(weight.rawValue)|\(round)|\(digits)"; if let k = made[key] { return k }
        // Big letters need fewer extra pixels.
        let fine = min(self.fine, 3600 / max(1, width(s, size, weight, round, digits: digits) + size)), l = CTLineCreateWithAttributedString(text(s, size, weight, round, digits: digits)); var up = 0.0 as CGFloat, down = 0.0 as CGFloat; let across = CTLineGetTypographicBounds(l, &up, &down, nil), pad = size * 0.5
        let w = Int((across + pad * 2) * fine), h = Int((Double(up + down) + pad * 2) * fine); var bytes = [UInt8](repeating: 0, count: w * h)
        bytes.withUnsafeMutableBytes { p in let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!; c.scaleBy(x: fine, y: fine); c.setAllowsFontSmoothing(false); c.textPosition = .init(x: pad, y: pad + Double(down)); CTLineDraw(l, c) }
        let one = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false); one.usage = [.shaderRead, .shaderWrite]; let sharp = gpu.makeTexture(descriptor: one)!; sharp.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w)
        let all = MTLTextureDescriptor(); all.textureType = .type2DArray; all.pixelFormat = .r8Unorm; all.width = w; all.height = h; all.arrayLength = 6; all.usage = [.shaderRead, .shaderWrite]; let soft = gpu.makeTexture(descriptor: all)!
        let b = line.makeCommandBuffer()!
        for i in 0..<6 {
            var from = sharp
            if i > 0 { let t = gpu.makeTexture(descriptor: one)!; MPSImageGaussianBlur(device: gpu, sigma: Float(size * fine * 0.011 * pow(1.75, Double(i - 1)))).encode(commandBuffer: b, sourceTexture: sharp, destinationTexture: t); from = t }
            let e = b.makeBlitCommandEncoder()!; e.copy(from: from, sourceSlice: 0, sourceLevel: 0, to: soft, destinationSlice: i, destinationLevel: 0, sliceCount: 1, levelCount: 1); e.endEncoding()
        }
        b.commit(); b.waitUntilCompleted(); let word = Word(soft, .init(width: Double(w) / fine, height: Double(h) / fine), pad); made[key] = word; return word
    }
}

// MARK: The space

/// Where the camera looks, how close it is, and how it's turned. At `near` 1, one unit is one pixel of a 1920-wide picture.
struct View { var x = 0.0, y = 0.0, near = 1.0, yaw = 0.0, pitch = 0.0, roll = 0.0
    static func between(_ a: View, _ b: View, _ t: Double) -> View { View(x: mix(a.x, b.x, t), y: mix(a.y, b.y, t), near: exp(mix(log(a.near), log(b.near), t)), yaw: mix(a.yaw, b.yaw, t), pitch: mix(a.pitch, b.pitch, t), roll: mix(a.roll, b.roll, t)) }
}
/// A stretch where the camera drifts from one view to another. Between two of them it flies.
struct Hold { let from: Double, to: Double, a: View, b: View; var sharp = 3.4, late = 0.5
    func view(_ t: Double) -> View { var v = View.between(a, b, (t - from) / max(0.001, to - from)); v.near = max(v.near, 0.02); return v } }
struct Camera { let holds: [Hold]; var hits: [(Double, Double)] = []
    /// The camera takes a small knock on each hit of the music.
    func view(_ t: Double) -> View { var v = path(t); for (at, much) in hits where t > at && t < at + 0.8 { v.near *= 1 + much * exp(-(t - at) * 7) * min(1, (t - at) / 0.035) }; return v }
    private func path(_ t: Double) -> View {
        guard let i = holds.lastIndex(where: { $0.from <= t }) else { return holds[0].view(t) }
        let h = holds[i]; if t <= h.to || i == holds.count - 1 { return h.view(t) }
        let n = holds[i + 1]; let k = whip((t - h.to) / (n.from - h.to), n.sharp, n.late)
        // Both drifts run on underneath, so the speed never jumps. They're eased off so a long flight doesn't overshoot.
        let over = min(t - h.to, 0.25), under = max(t - n.from, -0.25); return View.between(h.view(h.to + over), n.view(n.from + under), k)
    }
}
func matrix(_ v: View, _ frame: CGSize) -> float4x4 {
    // The frame is measured in units of a 1920-wide picture, or 1080 for a tall one.
    let f = 2600.0, w = Double(frame.width), h = Double(frame.height), far = f / v.near
    func rows(_ m: [[Double]]) -> float4x4 { float4x4(rows: m.map { SIMD4<Float>(Float($0[0]), Float($0[1]), Float($0[2]), Float($0[3])) }) }
    let shift = rows([[1, 0, 0, -v.x], [0, 1, 0, -v.y], [0, 0, 1, 0], [0, 0, 0, 1]])
    let cy = cos(v.yaw), sy = sin(v.yaw), cp = cos(v.pitch), sp = sin(v.pitch), cr = cos(v.roll), sr = sin(v.roll)
    let yaw = rows([[cy, 0, sy, 0], [0, 1, 0, 0], [-sy, 0, cy, 0], [0, 0, 0, 1]]), pitch = rows([[1, 0, 0, 0], [0, cp, -sp, 0], [0, sp, cp, 0], [0, 0, 0, 1]]), roll = rows([[cr, -sr, 0, 0], [sr, cr, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]])
    let back = rows([[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, far], [0, 0, 0, 1]])
    let lens = rows([[2 * f / w, 0, 0, 0], [0, -2 * f / h, 0, 0], [0, 0, 0.5, 0], [0, 0, 1, 0]])
    return lens * back * roll * pitch * yaw * shift
}

/// What's in one moment of the film.
struct Moment {
    struct Draw { var piece: Piece, pic: MTLTexture?, soft: MTLTexture?, adds = false }
    var draws: [Draw] = [], camera = View(), back = SIMD3<Double>(0.035, 0.036, 0.042), dark = 0.0
    let frame: CGSize
    var eye: float4x4 { matrix(camera, frame) }
    init(_ frame: CGSize) { self.frame = frame }
    private func spot(_ x: Double, _ y: Double, _ z: Double, turn: Double, flat: Bool, tilt: SIMD2<Double> = .zero, scale: Double = 1) -> float4x4 {
        var m = matrix_identity_float4x4; let c = Float(cos(turn) * scale), s = Float(sin(turn) * scale); m.columns.0 = .init(c, s, 0, 0); m.columns.1 = .init(-s, c, 0, 0)
        if tilt != .zero { let a = Float(tilt.x), b = Float(tilt.y); let ry = float4x4(rows: [.init(cos(a), 0, sin(a), 0), .init(0, 1, 0, 0), .init(-sin(a), 0, cos(a), 0), .init(0, 0, 0, 1)]), rx = float4x4(rows: [.init(1, 0, 0, 0), .init(0, cos(b), -sin(b), 0), .init(0, sin(b), cos(b), 0), .init(0, 0, 0, 1)]); m = ry * rx * m }
        m.columns.3 = .init(Float(x), Float(y), Float(z), 1); return (flat ? matrix(View(), frame) : eye) * m
    }
    /// `flat` pins a piece to the picture instead of the space.
    mutating func film(_ take: Take, at: Double, x: Double, y: Double, width: Double, z: Double = 0, crop: CGRect? = nil, radius: Double = 0, opacity: Double = 1, tilt: SIMD2<Double> = .zero, turn: Double = 0, blur: Double = 0, flat: Bool = false, shade: SIMD4<Float> = .zero, scale: Double = 1, pic: MTLTexture? = nil) {
        guard opacity > 0.002 else { return }
        let c = crop ?? take.part, high = width * c.height / c.width; var p = Piece(); p.spot = spot(x, y, z, turn: turn, flat: flat, tilt: tilt, scale: scale); p.size = .init(Float(width), Float(high)); p.radius = Float(radius); p.opacity = Float(opacity); p.blur = Float(blur); p.spare = take.clear ? 1 : 0; p.tint = shade
        p.uv = .init(Float((c.minX - take.part.minX) / take.part.width), Float((c.minY - take.part.minY) / take.part.height), Float((c.maxX - take.part.minX) / take.part.width), Float((c.maxY - take.part.minY) / take.part.height)); draws.append(.init(piece: p, pic: pic ?? take.picture(at), soft: nil))
    }
    mutating func image(_ pic: MTLTexture, x: Double, y: Double, width: Double, z: Double = 0, radius: Double = 0, opacity: Double = 1, turn: Double = 0, tilt: SIMD2<Double> = .zero, flat: Bool = false, scale: Double = 1) {
        guard opacity > 0.002 else { return }; var p = Piece(); p.spot = spot(x, y, z, turn: turn, flat: flat, tilt: tilt, scale: scale); p.size = .init(Float(width), Float(width * Double(pic.height) / Double(pic.width))); p.radius = Float(radius); p.opacity = Float(opacity); p.kind = 5; draws.append(.init(piece: p, pic: pic, soft: nil))
    }
    mutating func box(x: Double, y: Double, width: Double, height: Double, z: Double = 0, radius: Double = 0, colour: SIMD4<Float>, opacity: Double = 1, line: Double = 0, tilt: SIMD2<Double> = .zero, flat: Bool = false) {
        guard opacity > 0.002, width > 0.01 else { return }; var p = Piece(); p.spot = spot(x, y, z, turn: 0, flat: flat, tilt: tilt); p.size = .init(Float(width), Float(height)); p.radius = Float(min(radius, min(width, height) / 2)); p.tint = colour; p.opacity = Float(opacity); p.kind = 2; p.wide = Float(line); draws.append(.init(piece: p, pic: nil, soft: nil))
    }
    mutating func shadow(x: Double, y: Double, width: Double, height: Double, z: Double = 0, radius: Double, soft: Double, colour: SIMD4<Float> = .init(0, 0, 0, 0.55), opacity: Double = 1, tilt: SIMD2<Double> = .zero, flat: Bool = false) {
        guard opacity > 0.002 else { return }; var p = Piece(); p.spot = spot(x, y, z, turn: 0, flat: flat, tilt: tilt); p.size = .init(Float(width), Float(height)); p.radius = Float(radius); p.tint = colour; p.opacity = Float(opacity); p.kind = 3; p.wide = Float(soft); draws.append(.init(piece: p, pic: nil, soft: nil))
    }
    /// Coloured light behind things.
    mutating func light(x: Double, y: Double, width: Double, height: Double, colour: SIMD3<Float>, strength: Double, flat: Bool = true) {
        guard strength > 0.002 else { return }; var p = Piece(); p.spot = spot(x, y, 0, turn: 0, flat: flat); p.size = .init(Float(width), Float(height)); p.tint = .init(colour, 1); p.opacity = Float(strength); p.kind = 4; draws.append(.init(piece: p, pic: nil, soft: nil, adds: true))
    }
    /// One piece of type. x and y are the middle of it, or its left edge.
    mutating func type(_ s: String, x: Double, y: Double, size: Double, weight: NSFont.Weight = .bold, round: Bool = false, digits: Bool = false, colour: SIMD3<Float> = .init(0.961, 0.961, 0.969), opacity: Double = 1, blur: Double = 0, scale: Double = 1, z: Double = 0, left: Bool = false, flat: Bool = false) {
        guard opacity > 0.002, !s.isEmpty else { return }; let w = Type.word(s, size, weight, round, digits: digits); var p = Piece(); let inner = Double(w.size.width) - 2 * w.pad
        p.spot = spot(left ? x + inner / 2 : x, y, z, turn: 0, flat: flat, scale: scale); p.size = .init(Float(w.size.width), Float(w.size.height)); p.tint = .init(colour, 1); p.opacity = Float(opacity); p.blur = Float(blur); p.kind = 1; draws.append(.init(piece: p, pic: nil, soft: w.soft))
    }
}

// MARK: Drawing it

final class Painter {
    let wide: Int, high: Int, frame: CGSize, one: MTLTexture, sum: MTLTexture, last: MTLTexture, blank: MTLTexture, blankSoft: MTLTexture
    private let over: MTLRenderPipelineState, add: MTLRenderPipelineState, gather: MTLRenderPipelineState, finish: MTLRenderPipelineState, gate = DispatchSemaphore(value: 2)
    init(wide: Int, high: Int) {
        self.wide = wide; self.high = high; let tall = high > wide; frame = tall ? .init(width: 1080, height: 1080 * Double(high) / Double(wide)) : .init(width: 1920, height: 1920 * Double(high) / Double(wide))
        let lib = try! gpu.makeLibrary(source: shaders, options: nil)
        func state(_ v: String, _ f: String, _ format: MTLPixelFormat, _ blend: Int) -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor(); d.vertexFunction = lib.makeFunction(name: v); d.fragmentFunction = lib.makeFunction(name: f); let a = d.colorAttachments[0]!; a.pixelFormat = format
            if blend > 0 { a.isBlendingEnabled = true; a.sourceRGBBlendFactor = .one; a.sourceAlphaBlendFactor = .one; a.destinationRGBBlendFactor = blend == 1 ? .oneMinusSourceAlpha : .one; a.destinationAlphaBlendFactor = blend == 1 ? .oneMinusSourceAlpha : .one }
            return try! gpu.makeRenderPipelineState(descriptor: d)
        }
        over = state("corner", "paint", .rgba16Float, 1); add = state("corner", "paint", .rgba16Float, 2); gather = state("whole", "gather", .rgba32Float, 2); finish = state("whole", "finish", .bgra8Unorm, 0)
        func canvas(_ f: MTLPixelFormat, _ shared: Bool = false) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: wide, height: high, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = shared ? .shared : .private; return gpu.makeTexture(descriptor: d)! }
        one = canvas(.rgba16Float); sum = canvas(.rgba32Float); last = canvas(.bgra8Unorm, true)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false); blank = gpu.makeTexture(descriptor: d)!; d.textureType = .type2DArray; d.pixelFormat = .r8Unorm; blankSoft = gpu.makeTexture(descriptor: d)!
    }
    /// The moments of one frame while its shutter is open, laid over each other as light.
    func paint(_ moments: [Moment], seed: Int, to target: MTLTexture? = nil) {
        let buffer = line.makeCommandBuffer()!
        for (i, m) in moments.enumerated() {
            let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = one; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store; p.colorAttachments[0].clearColor = .init(red: m.back.x, green: m.back.y, blue: m.back.z, alpha: 1)
            let e = buffer.makeRenderCommandEncoder(descriptor: p)!; e.setFragmentTexture(Colours.cube, index: 2)
            // A nudge of less than a pixel for each, which smooths every edge.
            let jx = (Double((i * 7 + 3) % 16) / 16 - 0.47) * 0.9, jy = (Double((i * 11 + 5) % 16) / 16 - 0.47) * 0.9
            var nudge = matrix_identity_float4x4; nudge.columns.3 = .init(Float(jx * 2 / Double(wide)), Float(jy * 2 / Double(high)), 0, 1)
            for d in m.draws { var piece = d.piece; piece.spot = nudge * piece.spot; e.setRenderPipelineState(d.adds ? add : over); e.setVertexBytes(&piece, length: MemoryLayout<Piece>.stride, index: 0); e.setFragmentBytes(&piece, length: MemoryLayout<Piece>.stride, index: 0); e.setFragmentTexture(d.pic ?? blank, index: 0); e.setFragmentTexture(d.soft ?? blankSoft, index: 1); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4) }
            e.endEncoding()
            let q = MTLRenderPassDescriptor(); q.colorAttachments[0].texture = sum; q.colorAttachments[0].loadAction = i == 0 ? .clear : .load; q.colorAttachments[0].storeAction = .store; q.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
            let g = buffer.makeRenderCommandEncoder(descriptor: q)!; var share = Float(1); g.setRenderPipelineState(gather); g.setFragmentTexture(one, index: 0); g.setFragmentBytes(&share, length: 4, index: 0); g.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); g.endEncoding()
        }
        let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = target ?? last; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store
        let f = buffer.makeRenderCommandEncoder(descriptor: r)!; var said = Finish(); said.seed = Float(seed % 97); said.dark = Float(moments[moments.count / 2].dark); f.setRenderPipelineState(finish); f.setFragmentTexture(sum, index: 0); f.setFragmentBytes(&said, length: MemoryLayout<Finish>.stride, index: 0); f.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); f.endEncoding()
        buffer.commit(); buffer.waitUntilCompleted(); if let e = buffer.error { print("gpu", e) }
    }
    func still() -> CGImage {
        var bytes = [UInt8](repeating: 0, count: wide * high * 4); last.getBytes(&bytes, bytesPerRow: wide * 4, from: MTLRegionMake2D(0, 0, wide, high), mipmapLevel: 0)
        return CGContext(data: &bytes, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!.makeImage()!
    }
}
