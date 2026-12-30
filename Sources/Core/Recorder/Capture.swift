import AppKit
import AVFoundation
import CoreMedia
import Registry
import ScreenCaptureKit

/// Writes one stream of samples to one file, starting its clock at the first sample.
private final class Track: @unchecked Sendable {
    let writer: AVAssetWriter, input: AVAssetWriterInput
    private(set) var first: CMTime?, last: CMSampleBuffer?
    init(_ url: URL, _ type: AVFileType, _ media: AVMediaType, _ settings: [String: Any]) throws {
        writer = try AVAssetWriter(url: url, fileType: type)
        input = AVAssetWriterInput(mediaType: media, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw Problem("This Mac can’t record in that format.") }
        writer.add(input)
    }
    func add(_ sample: CMSampleBuffer) {
        let time = sample.presentationTimeStamp
        if first == nil { guard writer.startWriting() else { return }; writer.startSession(atSourceTime: time); first = time }
        if input.isReadyForMoreMediaData, input.append(sample) { last = sample }
    }
    /// A still screen sends no new frames, so the last one is repeated to hold the picture until the end.
    func finish(at end: CMTime?) async throws {
        guard first != nil else { writer.cancelWriting(); return }
        if let end, let last, end > last.presentationTimeStamp {
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: end, decodeTimeStamp: .invalid), copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: last, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
            for _ in 0..<50 where !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(10)) }
            if let copy, input.isReadyForMoreMediaData { input.append(copy) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}

public struct CaptureOptions: Sendable {
    public var camera: String?, microphone: String?, sound = false
    public init(camera: String? = nil, microphone: String? = nil, sound: Bool = false) { self.camera = camera; self.microphone = microphone; self.sound = sound }
}

/// Records the clean screen, the camera, the sound and the pointer, each on its own. Everything else is added afterwards.
public final class Capture: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "capture", qos: .userInteractive)
    private let folder: URL, options: CaptureOptions, size: (Int, Int), scale: Double
    private var stream: SCStream?, session: AVCaptureSession?
    private var screen: Track?, camera: Track?, microphone: Track?, sound: Track?
    private var area: CGRect
    private var log: [(t: Double, x: Double, y: Double, click: Bool)] = []
    private var monitors: [Any] = [], timer: DispatchSourceTimer?
    /// Called if macOS or the person ends the recording from outside the app.
    public var ended: @Sendable (Error?) -> Void = { _ in }

    public init(_ filter: SCContentFilter, options: CaptureOptions, folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder; self.options = options
        area = filter.contentRect; scale = Double(filter.pointPixelScale)
        // Encoders want even sizes, and nothing is gained past 4K.
        let fit = min(1, 3840 / max(area.width * scale, area.height * scale))
        size = (Int(area.width * scale * fit / 2) * 2, Int(area.height * scale * fit / 2) * 2)
        guard size.0 > 0, size.1 > 0 else { throw Problem("That window has closed.") }
        super.init()

        let video: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: size.0, AVVideoHeightKey: size.1,
                                    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: size.0 * size.1 * 8, AVVideoExpectedSourceFrameRateKey: 60]]
        screen = try Track(Recording.screen(folder), .mov, .video, video)
        let config = SCStreamConfiguration()
        config.width = size.0; config.height = size.1
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60); config.queueDepth = 6
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange; config.colorSpaceName = CGColorSpace.itur_709
        // The pointer is drawn later, so it can be smoothed and made bigger.
        config.showsCursor = false
        let audio: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000]
        if options.sound { config.capturesAudio = true; config.excludesCurrentProcessAudio = true; config.sampleRate = 48_000; config.channelCount = 2; sound = try Track(Recording.sound(folder), .m4a, .audio, audio) }
        if let id = options.microphone { config.captureMicrophone = true; config.microphoneCaptureDeviceID = id; microphone = try Track(Recording.microphone(folder), .m4a, .audio, audio) }
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if options.sound { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if options.microphone != nil { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        self.stream = stream
        if let id = options.camera { try prepareCamera(id) }
    }

    private func prepareCamera(_ id: String) throws {
        guard let device = AVCaptureDevice(uniqueID: id) else { throw Problem("That camera isn’t connected any more.") }
        let session = AVCaptureSession(), input = try AVCaptureDeviceInput(device: device), output = AVCaptureVideoDataOutput()
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Problem("That camera can’t be used right now.") }
        session.addInput(input); session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        self.session = session
    }

    @MainActor public func start() async throws {
        session?.startRunning()
        do { try await stream?.startCapture() } catch { session?.stopRunning(); throw error }
        // Mouse clicks can be watched without the Accessibility permission. Keys can't, and aren't.
        let watch: (NSEvent) -> Void = { [weak self] _ in self?.note(click: true) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: watch) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { watch($0); return $0 }) { monitors.append(m) }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.note(click: false) }
        timer.resume(); self.timer = timer
    }

    /// Mouse positions come from the bottom left of the main screen. ScreenCaptureKit counts from the top left.
    private func note(click: Bool) {
        let t = CMClockGetTime(CMClockGetHostTimeClock()).seconds, at = NSEvent.mouseLocation, top = NSScreen.screens.first?.frame.maxY ?? 0
        queue.async { [self] in
            guard area.width > 0, area.height > 0 else { return }
            log.append((t, (at.x - area.minX) / area.width, (top - at.y - area.minY) / area.height, click))
        }
    }

    @MainActor public func stop() async throws -> Recording {
        monitors.forEach(NSEvent.removeMonitor); monitors = []; timer?.cancel(); timer = nil
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        try? await stream?.stopCapture()
        session?.stopRunning()
        return try await finish(end)
    }

    private func finish(_ end: CMTime) async throws -> Recording {
        let parts = await withCheckedContinuation { next in queue.async { next.resume(returning: (self.screen, self.camera, self.microphone, self.sound, self.log)) } }
        guard let screen = parts.0, let first = screen.first else { throw Problem("macOS didn’t send any picture. Check that \(AppInfo.name) may record the screen, in System Settings under Privacy & Security.") }
        try await screen.finish(at: end)
        for track in [parts.1, parts.2, parts.3] { try? await track?.finish(at: nil) }
        func offset(_ track: Track?) -> Double? { track?.first.map { ($0 - first).seconds } }
        let length = (end - first).seconds, start = first.seconds
        let points = parts.4.filter { $0.t >= start }.map { (PointerLog.Point(t: $0.t - start, x: $0.x, y: $0.y), $0.click) }
        let info = Recording.Info(width: size.0, height: size.1, length: length, scale: Double(size.0) / max(1, area.width), camera: offset(parts.1), microphone: offset(parts.2), sound: offset(parts.3))
        let recording = Recording(folder: folder, info: info, log: PointerLog(moves: points.filter { !$0.1 }.map(\.0), clicks: points.filter(\.1).map(\.0)))
        try recording.save()
        return recording
    }

    // MARK: Samples, all on `queue`

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid else { return }
        switch type {
        case .screen:
            guard let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
            // A window can be moved while it's being recorded.
            if let rect = info[.screenRect].flatMap({ CGRect(dictionaryRepresentation: $0 as! CFDictionary) }), rect.width > 0 { area = rect }
            screen?.add(sample)
        case .audio: sound?.add(sample)
        case .microphone: microphone?.add(sample)
        @unknown default: break
        }
    }
    public func stream(_ stream: SCStream, didStopWithError error: Error) { ended(error) }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if camera == nil, let format = sample.formatDescription {
            let d = format.dimensions
            camera = try? Track(Recording.camera(folder), .mov, .video, [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(d.width), AVVideoHeightKey: Int(d.height)])
        }
        // The camera may keep its own time. Put it on the same clock as the screen.
        guard let clock = session?.synchronizationClock else { return }
        let time = CMSyncConvertTime(sample.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(duration: sample.duration, presentationTimeStamp: time, decodeTimeStamp: .invalid), copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
        if let copy { camera?.add(copy) }
    }
}
