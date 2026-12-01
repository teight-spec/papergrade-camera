import AVFoundation
import Combine
import CoreImage
import UIKit

enum CameraMode: Equatable {
    case off, opening, requesting, blocked, restricted, noCamera, ready, shooting, interrupted, failed(String)
}

extension UIInterfaceOrientation {
    var papergradeVideo: AVCaptureVideoOrientation? {
        switch self {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return nil
        }
    }
}

extension AVCaptureVideoOrientation {
    var papergradeTurn: FinderTurn? {
        switch self {
        case .landscapeRight: return .natural
        case .portrait: return .clockwise
        case .landscapeLeft: return .half
        case .portraitUpsideDown: return .counterclockwise
        @unknown default: return nil
        }
    }
}

private struct FinderLook {
    let recipe: Recipe
    let seed: UInt32
    let film: PapergradeFilm
    var revision: UInt64
    var open: Bool
    var orientation: AVCaptureVideoOrientation
    var output: ObjectIdentifier? = nil
    var meters: FinderMeterBasis? = nil
}

private final class LookGate {
    private let lock = NSLock()
    private var value = FinderLook(recipe: Recipe(), seed: 0, film: PapergradeFilm(paper: 0, filter: 0, grain: 0, seed: 0),
                                   revision: 0, open: false, orientation: .portrait)
    func get() -> FinderLook { lock.lock(); defer { lock.unlock() }; return value }
    func invalidate() { lock.lock(); defer { lock.unlock() }; value.revision &+= 1; value.meters = nil }
    func publishGeometry(_ basis: FinderMeterBasis?, revision: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard value.revision == revision else { return false }
        value.meters = basis
        return true
    }
    func fromOutput(_ output: AVCaptureVideoDataOutput?) {
        lock.lock(); defer { lock.unlock() }
        value.output = output.map { ObjectIdentifier($0) }; value.meters = nil; value.revision &+= 1
    }
    func update(recipe: Recipe? = nil, seed: UInt32? = nil, open: Bool? = nil, orientation: AVCaptureVideoOrientation? = nil) {
        lock.lock(); defer { lock.unlock() }
        let r = recipe ?? value.recipe, s = seed ?? value.seed, o = open ?? value.open, a = orientation ?? value.orientation
        guard r != value.recipe || s != value.seed || o != value.open || a != value.orientation else { return }
        value = FinderLook(recipe: r, seed: s, film: PapergradeFilm(paper: r.paper, filter: r.filter, grain: r.grain, seed: s),
                           revision: value.revision &+ 1, open: o, orientation: a, output: value.output)
    }
}

// A stalled main thread may hold one pending frame, never a FIFO of obsolete bitmaps.
private final class FrameInbox {
    private let lock = NSLock()
    private var pending: FinderFrame?
    func offer(_ frame: FinderFrame) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let needsDelivery = pending == nil; pending = frame; return needsDelivery
    }
    func take() -> FinderFrame? { lock.lock(); defer { lock.unlock() }; let f = pending; pending = nil; return f }
}

struct ExposedImage { let bytes: Data; let recipe: Recipe; let seed: UInt32 }
private struct PendingShot {
    let id: Int64, look: FinderLook
    var bytes: Data?
    var error: Error?
    let complete: (Result<ExposedImage,Error>) -> Void
}

// Session configuration, intent and photo delegate completion are serialized on sessionQ.
// Published state is delivered only on the main thread; pixel work stays on videoQ.
final class CaptureRig: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
    @Published private(set) var mode: CameraMode = .off
    @Published private(set) var hasMatchingFrame = false
    @Published private(set) var differentFrameRatio = false
    private var stillAspect: Double?
    @Published private(set) var evValues = [Float]()
    @Published private(set) var exposureBias: Float = 0
    @Published private(set) var applyingBias = false
    @Published private(set) var canCenter = false
    @Published private(set) var meterNote: String?
    let feed = FinderFeed()

    private let session = AVCaptureSession()
    private let sessionQ = DispatchQueue(label: "papergrade.capture", qos: .userInitiated)
    private let videoQ = DispatchQueue(label: "papergrade.finder", qos: .userInitiated)
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private let gate = LookGate(), inbox = FrameInbox()
    private var photos: AVCapturePhotoOutput?
    private var video: AVCaptureVideoDataOutput?
    private var observers = [NSObjectProtocol]()
    private var wanted = false, asking = false
    private var pending: PendingShot?
    private var lastPTS: Double = -.infinity
    private var selectedOrientation: AVCaptureVideoOrientation = .portrait
    private var presenting = false
    private var biasTicket: UUID?
    private var device: AVCaptureDevice? { (session.inputs.first as? AVCaptureDeviceInput)?.device }
    private func clearMeterCommand() {
        biasTicket = nil
        DispatchQueue.main.async { self.applyingBias = false }
    }
    private func offerMeter(_ d: AVCaptureDevice) {
        let controls: [Float] = [-1, -0.5, 0, 0.5, 1]
        let rangeWorks = d.isExposureModeSupported(.continuousAutoExposure) && d.minExposureTargetBias.isFinite &&
                         d.maxExposureTargetBias.isFinite && d.minExposureTargetBias < d.maxExposureTargetBias
        let stops: [Float] = rangeWorks ? Array(Set(controls.map { min(max($0, d.minExposureTargetBias), d.maxExposureTargetBias) })).sorted() : []
        let dimensions = photos?.maxPhotoDimensions
        let aspect = dimensions.flatMap { d -> Double? in
            let major = max(d.height, d.width), minor = min(d.height, d.width)
            return minor > 0 ? Double(major)/Double(minor) : nil
        }
        let bias = d.exposureTargetBias
        let supportsMeter = d.position == .back && d.deviceType == .builtInWideAngleCamera &&
            (focusMode(d, tapped: true) != nil || exposureMode(d) != nil)
        DispatchQueue.main.async {
            self.stillAspect = aspect
            self.evValues = stops.count > 1 ? stops : []; self.exposureBias = bias
            self.canCenter = supportsMeter
        }
    }
    // Values are read from the current sensor. No image-space exposure compensation.
    func setBias(_ requested: Float) {
        guard mode == .ready, !applyingBias, requested.isFinite, evValues.contains(requested) else { return }
        applyingBias = true; meterNote = nil
        sessionQ.async {
            guard self.wanted, self.session.isRunning, self.pending == nil, self.biasTicket == nil, let d = self.device,
                  d.isExposureModeSupported(.continuousAutoExposure) else { self.clearMeterCommand(); return }
            let bounded = min(max(requested, d.minExposureTargetBias), d.maxExposureTargetBias)
            let ticket = UUID(); self.biasTicket = ticket
            do {
                try d.lockForConfiguration(); defer { d.unlockForConfiguration() }
                if d.exposureMode != .continuousAutoExposure { d.exposureMode = .continuousAutoExposure }
                d.setExposureTargetBias(bounded) { [weak self] _ in
                    guard let self else { return }
                    self.sessionQ.async {
                        guard self.biasTicket == ticket else { return }
                        self.biasTicket = nil; self.gate.invalidate()
                        let confirmed = d.exposureTargetBias
                        DispatchQueue.main.async { self.feed.clear(); self.exposureBias = confirmed; self.applyingBias = false }
                    }
                }
            } catch {
                self.clearMeterCommand()
                DispatchQueue.main.async { self.meterNote = "相机未接受曝光调整，请重试。" }
                return
            }
            self.sessionQ.asyncAfter(deadline: .now() + 4) {
                guard self.biasTicket == ticket else { return }
                self.clearMeterCommand(); self.offerMeter(d)
                DispatchQueue.main.async { self.meterNote = "未收到曝光稳定信号。请检查画面后重试。" }
            }
        }
    }
    private func focusMode(_ device: AVCaptureDevice, tapped: Bool) -> AVCaptureDevice.FocusMode? {
        guard device.isFocusPointOfInterestSupported else { return nil }
        if tapped && device.isFocusModeSupported(.autoFocus) { return .autoFocus }
        if device.isFocusModeSupported(.continuousAutoFocus) { return .continuousAutoFocus }
        return device.isFocusModeSupported(.autoFocus) ? .autoFocus : nil
    }

    private func exposureMode(_ device: AVCaptureDevice) -> AVCaptureDevice.ExposureMode? {
        guard device.isExposurePointOfInterestSupported else { return nil }
        if device.isExposureModeSupported(.continuousAutoExposure) { return .continuousAutoExposure }
        return device.isExposureModeSupported(.autoExpose) ? .autoExpose : nil
    }

    func centerMeter() { meter(at: nil, interface: nil) }

    func tapMeter(_ tap: FinderTap, interface: UIInterfaceOrientation) { meter(at: tap, interface: interface) }

    private func meter(at tap: FinderTap?, interface: UIInterfaceOrientation?) {
        let look = gate.get()
        guard presenting, mode == .ready, canCenter, !applyingBias, look.open,
              let stamp = feed.stamp, stamp.revision == look.revision, stamp.isFresh() else { return }
        if let tap {
            guard interface?.papergradeVideo == look.orientation, feed.matches(tap),
                  tap.basis.geometry.turn == look.orientation.papergradeTurn else { return }
        }
        sessionQ.async {
            func current() -> Bool {
                let actual = self.gate.get()
                return actual.open && actual.revision == look.revision && actual.output == look.output &&
                    self.wanted && self.session.isRunning && !self.session.isInterrupted &&
                    self.pending == nil && self.biasTicket == nil && stamp.isFresh() &&
                    (tap.map { $0.stamp.isFresh() && actual.meters == $0.basis } ?? true)
            }
            guard current(), let d = self.device, d.position == .back, d.deviceType == .builtInWideAngleCamera else { return }
            let focus = self.focusMode(d, tapped: tap != nil), exposure = self.exposureMode(d)
            guard focus != nil || exposure != nil else { return }

            let point: CGPoint
            if let tap {
                guard let output = self.video, ObjectIdentifier(output) == tap.basis.output,
                      let c = output.connection(with: .video), c.isActive, c.isEnabled,
                      c.videoOrientation == .landscapeRight, !c.isVideoMirrored,
                      !c.isVideoStabilizationSupported || c.activeVideoStabilizationMode == .off,
                      let patch = tap.basis.geometry.region(at: tap.unit),
                      let sensor = FinderGeometry.calibratedPoint(output: patch,
                        toSensor: { output.metadataOutputRectConverted(fromOutputRect: $0) },
                        toOutput: { output.outputRectConverted(fromMetadataOutputRect: $0) }) else { return }
                point = sensor
            } else { point = CGPoint(x: 0.5, y: 0.5) }

            do {
                try d.lockForConfiguration(); defer { d.unlockForConfiguration() }
                guard current() else { return }
                if let focus { d.focusPointOfInterest = point; d.focusMode = focus }
                if let exposure { d.exposurePointOfInterest = point; d.exposureMode = exposure }
                DispatchQueue.main.async {
                    let latest = self.gate.get()
                    guard self.mode == .ready, latest.revision == look.revision else { return }
                    if let tap {
                        if latest.meters == tap.basis { self.feed.showMark(for: tap) }
                    } else {
                        self.meterNote = focus != nil && exposure != nil ? "已请求中央对焦与测光。" :
                            focus != nil ? "已请求中央对焦。" : "已请求中央测光。"
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    if self.gate.get().revision == look.revision { self.meterNote = "相机未接受对焦或测光请求。" }
                }
            }
        }
    }

    override init() {
        super.init()
        feed.readinessChanged = { [weak self] ready in self?.hasMatchingFrame = ready }
        gate.update(seed: UInt32.random(in: .min ... .max))
        let center = NotificationCenter.default
        for event in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.interruptionEndedNotification, AVCaptureSession.runtimeErrorNotification] {
            observers.append(center.addObserver(forName: event, object: session, queue: nil) { [weak self] n in
                guard let self else { return }
                self.sessionQ.async { self.handle(n) }
            })
        }
    }
    deinit { for token in observers { NotificationCenter.default.removeObserver(token) } }

    private func phase(_ mode: CameraMode) {
        DispatchQueue.main.async { [weak self] in self?.mode = mode }
    }

    // Main-thread UI commands.
    func select(_ recipe: Recipe) {
        guard recipe.valid, recipe != gate.get().recipe else { return }
        gate.update(recipe: recipe); feed.clear()
    }
    func interface(_ orientation: UIInterfaceOrientation) {
        guard let new = orientation.papergradeVideo, gate.get().orientation != new else { return }
        gate.update(orientation: new); feed.clear()
        sessionQ.async { self.selectedOrientation = new; self.applyOrientation() }
    }
    func setPresenting(_ shouldRun: Bool, force: Bool = false) {
        guard force || shouldRun != presenting else { return }
        presenting = shouldRun
        if force { gate.invalidate() }
        gate.update(open: shouldRun); feed.clear()
        sessionQ.async {
            self.wanted = shouldRun
            if !shouldRun || force { self.clearMeterCommand() }
            if shouldRun {
                if force && self.pending == nil {
                    if self.session.isRunning { self.session.stopRunning() }
                    self.video?.setSampleBufferDelegate(nil, queue: nil); self.video = nil; self.photos = nil
                    self.gate.fromOutput(nil)
                }
                self.ensureRunning()
            }
            else {
                self.finishShot(.failure(StudioError.interrupted))
                if self.session.isRunning { self.session.stopRunning() }
                self.phase(.off)
            }
        }
    }
    func nextExposure() {
        gate.update(seed: UInt32.random(in: .min ... .max)); feed.clear()
    }

    private func ensureRunning() {
        guard wanted else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            phase(.requesting); guard !asking else { return }; asking = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                guard let self else { return }
                self.sessionQ.async { self.asking = false; self.ensureRunning() }
            }
            return
        case .denied: phase(.blocked); return
        case .restricted: phase(.restricted); return
        case .authorized: break
        @unknown default: phase(.restricted); return
        }
        guard !session.isInterrupted else { phase(.interrupted); return }
        if session.isRunning, photos != nil {
            if let device { offerMeter(device) }
            phase(pending == nil ? .ready : .shooting); return
        }
        phase(.opening)
        do {
            if photos == nil { try configure() }
            applyOrientation()
            session.startRunning()
            if let device { offerMeter(device) }
            if session.isInterrupted { phase(.interrupted) }
            else { phase(session.isRunning ? .ready : .failed("相机未能启动。请关闭其他使用相机的应用后重试。")) }
        } catch SetupError.noBackCamera { phase(.noCamera) }
        catch { phase(.failed("相机配置失败。可重试，或继续查看已有底片。")) }
    }
    private enum SetupError: Error { case noBackCamera, configuration }
    private func configure() throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { throw SetupError.noBackCamera }
        let camera = try AVCaptureDeviceInput(device: device)
        let still = AVCapturePhotoOutput(), frames = AVCaptureVideoDataOutput()
        // Negotiate BGRA and let Core Image perform the tagged camera-space → sRGB conversion.
        frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        frames.alwaysDiscardsLateVideoFrames = true
        frames.setSampleBufferDelegate(self, queue: videoQ)
        session.beginConfiguration()
        do {
            for input in session.inputs { session.removeInput(input) }
            for output in session.outputs { session.removeOutput(output) }
            if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
            guard session.canAddInput(camera) else { throw SetupError.configuration }
            session.addInput(camera)
            guard session.canAddOutput(still) else { throw SetupError.configuration }; session.addOutput(still)
            guard session.canAddOutput(frames) else { throw SetupError.configuration }; session.addOutput(frames)
            still.maxPhotoQualityPrioritization = .balanced
            // On older devices where there is only one offered size, still use that supported size.
            let sizes = device.activeFormat.supportedMaxPhotoDimensions.sorted {
                Int64($0.width)*Int64($0.height) < Int64($1.width)*Int64($1.height)
            }
            if let size = sizes.last(where: { Int64($0.width)*Int64($0.height) <= Int64(Darkroom.maxPixels) }) ?? sizes.first {
                still.maxPhotoDimensions = size
            }
            video = frames; photos = still
            applyOrientation()
            session.commitConfiguration()
            gate.fromOutput(frames)
        } catch {
            for output in session.outputs { session.removeOutput(output) }
            for input in session.inputs { session.removeInput(input) }
            photos = nil; video = nil; gate.fromOutput(nil); session.commitConfiguration(); throw error
        }
    }
    private func applyOrientation() {
        // The analysis output stays unrotated even during a 180° interface change.
        // This prevents pre-rotation samples from being labeled with the new orientation.
        for (connection, target) in [(video?.connection(with: .video), AVCaptureVideoOrientation.landscapeRight),
                                     (photos?.connection(with: .video), selectedOrientation)] {
            guard let c = connection else { continue }
            if c.isVideoOrientationSupported && c.videoOrientation != target { c.videoOrientation = target }
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
            if c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = .off }
        }
    }
    private func handle(_ notice: Notification) {
        if notice.name == AVCaptureSession.wasInterruptedNotification {
            clearMeterCommand()
            gate.invalidate(); DispatchQueue.main.async { self.feed.clear() }
            finishShot(.failure(StudioError.interrupted))
            if wanted { phase(.interrupted) }
        } else if notice.name == AVCaptureSession.interruptionEndedNotification {
            if wanted { ensureRunning() }
        } else if notice.name == AVCaptureSession.runtimeErrorNotification {
            clearMeterCommand()
            finishShot(.failure(StudioError.interrupted))
            if session.isRunning { session.stopRunning() }
            video?.setSampleBufferDelegate(nil, queue: nil); video = nil; photos = nil; gate.fromOutput(nil)
            DispatchQueue.main.async { self.feed.clear() }
            if wanted { phase(.failed("相机服务已中断。请重新打开取景器。")) }
        }
    }

    func expose(_ complete: @escaping (Result<ExposedImage,Error>) -> Void) {
        let look = gate.get()
        guard presenting, mode == .ready, !applyingBias, look.open,
              let stamp = feed.stamp, stamp.revision == look.revision, stamp.isFresh() else {
            feed.expireIfNeeded()
            complete(.failure(StudioError.shot)); return
        }
        mode = .shooting
        sessionQ.async {
            guard self.wanted, self.session.isRunning, !self.session.isInterrupted, self.pending == nil,
                  self.biasTicket == nil, self.gate.get().revision == look.revision, let output = self.photos,
                  output.availablePhotoCodecTypes.contains(.jpeg), stamp.isFresh() else {
                DispatchQueue.main.async { self.feed.expireIfNeeded(); complete(.failure(StudioError.shot)) }
                if self.wanted { self.ensureRunning() }; return
            }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.flashMode = .off; settings.photoQualityPrioritization = .balanced
            let size = output.maxPhotoDimensions
            if size.width > 0 && size.height > 0 { settings.maxPhotoDimensions = size }
            let shotID = settings.uniqueID
            self.pending = PendingShot(id: shotID, look: look, complete: complete)
            output.capturePhoto(with: settings, delegate: self)
            self.sessionQ.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self, self.pending?.id == shotID else { return }
                self.finishShot(.failure(StudioError.shot))
                if self.session.isRunning { self.session.stopRunning() }
                self.gate.invalidate(); DispatchQueue.main.async { self.feed.clear() }
                if self.wanted { self.phase(.failed("相机没有完成曝光。请重新打开取景器后重试。")) }
            }
        }
    }
    private func finishShot(_ result: Result<ExposedImage,Error>) {
        guard let shot = pending else { return }; pending = nil
        DispatchQueue.main.async { shot.complete(result) }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let bytes = error == nil ? photo.fileDataRepresentation() : nil
        sessionQ.async {
            guard self.pending?.id == id else { return }
            self.pending?.bytes = bytes; self.pending?.error = error
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        sessionQ.async {
            guard let shot = self.pending, shot.id == settings.uniqueID else { return }
            if let e = error ?? shot.error { self.finishShot(.failure(e)) }
            else if let bytes = shot.bytes { self.finishShot(.success(ExposedImage(bytes: bytes, recipe: shot.look.recipe, seed: shot.look.seed))) }
            else { self.finishShot(.failure(StudioError.shot)) }
            if self.wanted { self.phase(self.session.isInterrupted ? .interrupted : .ready) }
        }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Mark arrival before rendering; time spent on either queue must not freshen an old frame.
        let receivedAt = DispatchTime.now()
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        if time.isFinite && time >= lastPTS && time-lastPTS < 1.0/12.0 { return }
        lastPTS = time
        let look = gate.get(), outputID = ObjectIdentifier(output)
        guard look.open, look.output == outputID, let turn = look.orientation.papergradeTurn,
              connection.videoOrientation == .landscapeRight, !connection.isVideoMirrored,
              let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels)
        guard w >= h, h >= 2 else { return }
        autoreleasepool {
            let src = CIImage(cvPixelBuffer: pixels)
            let encoded = CGSize(width: w, height: h), extent = CGRect(origin: .zero, size: encoded)
            let inputExtent = src.extent
            let aligned = inputExtent == extent
            var aperture = CGRect(origin: .zero, size: inputExtent.size)
            var verified = false
            if aligned, let desc = CMSampleBufferGetFormatDescription(sample) {
                let dims = CMVideoFormatDescriptionGetDimensions(desc)
                let clean = CMVideoFormatDescriptionGetCleanAperture(desc, originIsAtTopLeft: true)
                let presentation = CMVideoFormatDescriptionGetPresentationDimensions(desc, usePixelAspectRatio: true, useCleanAperture: false)
                // No guessed offset for a format whose advertised encoded pixels disagree
                // with the delivered buffer, or whose presentation has non-square pixels.
                if dims.width == Int32(w), dims.height == Int32(h), extent.contains(clean), clean.width >= 2, clean.height >= 2,
                   abs(presentation.width - encoded.width) < 0.01, abs(presentation.height - encoded.height) < 0.01 {
                    aperture = clean; verified = true
                }
            }
            guard let geometry = FinderGeometry(encoded: inputExtent.size, aperture: aperture, turn: turn) else {
                _ = gate.publishGeometry(nil, revision: look.revision); return
            }
            // A new differing raw geometry invalidates a previous tap immediately, not just
            // after the photo processing queue makes the newly resized image visible.
            let sampleBasis = verified ? FinderMeterBasis(geometry: geometry, output: outputID) : nil
            guard gate.publishGeometry(sampleBasis, revision: look.revision) else { return }
            // If Core Image reports a different extent, preserve an honest finder but don't meter
            // against guessed coordinates.
            let localImage = aligned ? src : src.transformed(by: CGAffineTransform(translationX: -inputExtent.minX, y: -inputExtent.minY))
            guard let rgb = ci.createCGImage(geometry.raster(localImage), from: CGRect(origin: .zero, size: geometry.bitmap),
                                             format: .RGBA8, colorSpace: Darkroom.sRGB),
                  let image = try? Darkroom.positive(rgb, film: look.film) else {
                _ = gate.publishGeometry(nil, revision: look.revision); return
            }
            let stamp = FinderStamp(revision: look.revision, receivedAt: receivedAt)
            let basis = CGSize(width: image.width, height: image.height) == geometry.bitmap ? sampleBasis : nil
            guard gate.publishGeometry(basis, revision: look.revision) else { return }
            if inbox.offer(FinderFrame(image: image, stamp: stamp, meter: basis)) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let frame = self.inbox.take() else { return }
                    let current = self.gate.get()
                    guard current.open, self.feed.deliver(frame, revision: current.revision) else { return }
                    let ratio = Double(max(frame.image.width, frame.image.height)) / Double(min(frame.image.width, frame.image.height))
                    let differs = self.stillAspect.map { abs($0-ratio) > 0.025 } ?? false
                    if self.differentFrameRatio != differs { self.differentFrameRatio = differs }
                }
            }
        }
    }
}
