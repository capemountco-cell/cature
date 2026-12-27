import AVFoundation
import CoreImage
import CoreLocation
import UIKit
import CatureCore
import Photos

/// Live exposure values shown in the viewfinder.
struct ExposureReadout: Equatable {
    var iso: Double = 0
    var shutterSeconds: Double = 0
    var aperture: Double = 0
    var bias: Double = 0
    var kelvin: Double = 0
    var lensPosition: Double = 0
}

struct CameraLens: Identifiable, Equatable {
    let id: String
    /// "0.5", "1", "2", "3", "5" - the familiar zoom labels.
    let title: String
    let isFront: Bool
}

enum CameraError: LocalizedError {
    case notReady, busy, noData, refused, capture(String)
    var errorDescription: String? {
        switch self {
        case .notReady: return "The camera isn't ready yet."
        case .busy: return "Still saving the previous photograph."
        case .noData: return "The camera returned no image data."
        case .refused: return "The camera couldn't take that photo. Try again."
        case .capture(let m): return m
        }
    }
}

/// Owns the AVCaptureSession. All session and device mutation happens on `sessionQueue`.
final class CameraEngine: NSObject, ObservableObject {
    enum Status: Equatable {
        case idle, running
        case unauthorized
        case unavailable(String)
        case interrupted(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var lenses: [CameraLens] = []
    @Published private(set) var activeLens: CameraLens?
    @Published private(set) var capabilities = CameraCapabilities()
    @Published private(set) var isCapturing = false
    /// True from the moment a held Capture starts a video until the file is finished.
    @Published private(set) var isRecording = false
    /// When the current video started, for the running time on the record button.
    @Published private(set) var recordingStartedAt: Date?
    /// Called on the main queue when a video has been saved (true) or couldn't be (false, with why).
    var onVideoFinished: ((Bool, String?) -> Void)?
    @Published private(set) var readout = ExposureReadout()
    @Published private(set) var isManualExposure = false
    @Published private(set) var isManualFocus = false
    /// True while the lens is moving to find focus.
    @Published private(set) var isFocusing = false
    @Published private(set) var isManualWhiteBalance = false
    @Published private(set) var isExposureLocked = false
    @Published private(set) var zoomFactor: CGFloat = 1
    @Published private(set) var maxZoom: CGFloat = 1
    @Published var flashMode: AVCaptureDevice.FlashMode = .off
    /// 0 normally; 1 or 2 while the viewfinder is using longer exposures to see in the dark.
    @Published private(set) var nightLevel = 0
    private var nightChangedAt = Date.distantPast

    let session = AVCaptureSession()
    /// Called on the video queue with every viewfinder frame.
    /// Each viewfinder frame and how to turn it upright (`.up` when the connection already did).
    var onFrame: ((CVPixelBuffer, CGImagePropertyOrientation) -> Void)?
    /// Called on the main queue the instant the shutter fires.
    var onShutter: (() -> Void)?

    private let sessionQueue = DispatchQueue(label: "com.cature.camera.session")
    private let videoQueue = DispatchQueue(label: "com.cature.camera.video", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    /// Attached only while a video records, so photographs keep every capability the rest of the time.
    private let movieOutput = AVCaptureMovieFileOutput()
    private var audioInput: AVCaptureDeviceInput?
    /// Set if Capture is let go before recording has actually begun.
    private var stopRequested = false
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var devices: [String: AVCaptureDevice] = [:]
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var processors: [Int64: CaptureProcessor] = [:]
    private var configured = false
    private var readoutTimer: Timer?
    private var bayerFormat: OSType?
    private var proRAWFormat: OSType?

    // MARK: Lifecycle

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: beginSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                if ok { self?.beginSession() } else { self?.publish { $0.status = .unauthorized } }
            }
        default: publish { $0.status = .unauthorized }
        }
    }

    func stop() {
        readoutTimer?.invalidate(); readoutTimer = nil
        sessionQueue.async { [session] in if session.isRunning { session.stopRunning() } }
        if status == .running { status = .idle }
    }

    private func publish(_ change: @escaping (CameraEngine) -> Void) {
        DispatchQueue.main.async { [weak self] in if let self { change(self) } }
    }

    private func beginSession() {
        let manualFocus = isManualFocus
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.configured { self.configure() }
            guard self.configured else { return }
            if !self.session.isRunning { self.session.startRunning() }
            // Coming back to the camera resumes autofocus unless manual focus is deliberately on.
            if let d = self.device, d.focusMode != .continuousAutoFocus, !manualFocus, (try? d.lockForConfiguration()) != nil {
                CameraEngine.continuousFocus(d, at: nil)
                d.unlockForConfiguration()
            }
            self.publish { engine in
                engine.status = .running
                engine.startReadout()
            }
        }
    }

    private func configure() {
        let back = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
                                                    mediaType: .video, position: .back).devices
        let front = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .front).devices
        var found: [CameraLens] = []
        // Label lenses by their focal length relative to the main wide camera.
        let wideFOV = back.first { $0.deviceType == .builtInWideAngleCamera }?.activeFormat.videoFieldOfView ?? 70
        for d in back {
            let title: String
            switch d.deviceType {
            case .builtInUltraWideCamera: title = "0.5"
            case .builtInWideAngleCamera: title = "1"
            default:
                let ratio = tan(Double(wideFOV) * .pi / 360) / max(0.01, tan(Double(d.activeFormat.videoFieldOfView) * .pi / 360))
                title = String(Int(ratio.rounded()))
            }
            found.append(CameraLens(id: d.uniqueID, title: title, isFront: false))
            devices[d.uniqueID] = d
        }
        for d in front {
            found.append(CameraLens(id: d.uniqueID, title: "Front", isFront: true))
            devices[d.uniqueID] = d
        }
        guard let first = found.first(where: { $0.title == "1" && !$0.isFront }) ?? found.first, let dev = devices[first.id] else {
            publish { $0.status = .unavailable("No camera is available on this device. You can still import and develop photographs.") }
            return
        }

        session.beginConfiguration()
        session.sessionPreset = .photo
        guard let newInput = try? AVCaptureDeviceInput(device: dev), session.canAddInput(newInput) else {
            session.commitConfiguration()
            publish { $0.status = .unavailable("The camera couldn't be opened.") }
            return
        }
        session.addInput(newInput)
        input = newInput; device = dev

        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            photoOutput.maxPhotoQualityPrioritization = .quality
        }
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        session.commitConfiguration()

        deviceDidChange(lens: first)
        configured = true

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(interrupted(_:)), name: AVCaptureSession.wasInterruptedNotification, object: session)
        nc.addObserver(self, selector: #selector(interruptionEnded), name: AVCaptureSession.interruptionEndedNotification, object: session)
        nc.addObserver(self, selector: #selector(runtimeError(_:)), name: AVCaptureSession.runtimeErrorNotification, object: session)
        nc.addObserver(self, selector: #selector(subjectAreaChanged(_:)), name: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil)
        publish { $0.lenses = found }
    }

    /// Re-reads everything that depends on the active camera. Session queue.
    private func deviceDidChange(lens: CameraLens) {
        guard let device else { return }
        // A camera can come back still locked from an earlier manual setting; always start in full auto.
        if (try? device.lockForConfiguration()) != nil {
            CameraEngine.resetToAutomatic(device)
            CameraEngine.applyNightSight(level: 0, to: device)
            device.unlockForConfiguration()
        }
        if photoOutput.isAppleProRAWSupported { photoOutput.isAppleProRAWEnabled = true }
        let raw = photoOutput.availableRawPhotoPixelFormatTypes
        bayerFormat = raw.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
        proRAWFormat = raw.first { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)

        orientViewfinder(front: lens.isFront)
        let f = device.activeFormat
        let caps = CameraCapabilities(
            supportsBayerRAW: bayerFormat != nil,
            supportsProRAW: proRAWFormat != nil,
            maxBracketedFrames: bayerFormat != nil ? photoOutput.maxBracketedCapturePhotoCount : 0,
            supportsManualExposure: device.isExposureModeSupported(.custom),
            supportsManualFocus: device.isFocusModeSupported(.locked) && device.isLockingFocusWithCustomLensPositionSupported,
            supportsManualWhiteBalance: device.isWhiteBalanceModeSupported(.locked) && device.isLockingWhiteBalanceWithCustomDeviceGainsSupported,
            hasFlash: device.hasFlash && !photoOutput.supportedFlashModes.filter({ $0 != .off }).isEmpty,
            minISO: Double(f.minISO), maxISO: Double(f.maxISO),
            minShutter: max(1.0 / 16000, f.minExposureDuration.seconds), maxShutter: min(1.0, f.maxExposureDuration.seconds),
            minExposureBias: Double(device.minExposureTargetBias), maxExposureBias: Double(device.maxExposureTargetBias))
        let maxZ = min(device.activeFormat.videoMaxZoomFactor, 6)
        publish { e in
            e.capabilities = caps
            e.activeLens = lens
            e.isManualExposure = false; e.isManualFocus = false; e.isManualWhiteBalance = false; e.isExposureLocked = false
            e.zoomFactor = 1; e.maxZoom = maxZ
            e.nightLevel = 0
            if !caps.hasFlash { e.flashMode = .off }
        }
    }

    /// Upright, portrait viewfinder frames for whichever camera is active. Session queue.
    /// Mirroring goes first: on the front camera, changing it after the angle can leave the
    /// frames in the sensor's landscape orientation.
    private func orientViewfinder(front: Bool) {
        guard let c = videoOutput.connection(with: .video) else { return }
        if c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = front
        }
        if c.isVideoRotationAngleSupported(Self.portraitAngle) { c.videoRotationAngle = Self.portraitAngle }
        reorientPending = false
    }

    private static let portraitAngle: CGFloat = 90
    /// Set on the video queue when a sideways frame arrives; cleared once the session queue re-orients.
    private var reorientPending = false
    /// Sideways frames seen in a row, on the video queue; the session is asked again every 30.
    private var reorientStrikes = 0

    private func startReadout() {
        readoutTimer?.invalidate()
        readoutTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let d = self.device else { return }
            var r = ExposureReadout()
            r.iso = Double(d.iso)
            r.shutterSeconds = d.exposureDuration.seconds
            r.aperture = Double(d.lensAperture)
            r.bias = Double(d.exposureTargetBias)
            r.lensPosition = Double(d.lensPosition)
            let gains = d.deviceWhiteBalanceGains
            if gains.redGain >= 1, gains.greenGain >= 1, gains.blueGain >= 1, gains.redGain <= d.maxWhiteBalanceGain, gains.blueGain <= d.maxWhiteBalanceGain {
                r.kelvin = Double(d.temperatureAndTintValues(for: gains).temperature)
            }
            if r != self.readout { self.readout = r }
            let focusing = d.isAdjustingFocus
            if focusing != self.isFocusing { self.isFocusing = focusing }
            self.updateNightSight(d)
        }
    }

    /// In the dark, lets each viewfinder frame gather light for longer instead of leaning on a noisy ISO.
    /// Main queue. Waits between changes so auto exposure can settle on the new frame time first.
    private func updateNightSight(_ d: AVCaptureDevice) {
        guard Date().timeIntervalSince(nightChangedAt) > 1.2 else { return }
        var next = 0
        if !isManualExposure, !isExposureLocked, d.activeFormat.maxISO > 0 {
            next = NightSight.nextLevel(current: nightLevel, isoFraction: Double(d.iso / d.activeFormat.maxISO))
        }
        guard next != nightLevel else { return }
        nightLevel = next
        nightChangedAt = Date()
        withDevice { CameraEngine.applyNightSight(level: next, to: $0) }
    }

    /// Device must be locked for configuration.
    private static func applyNightSight(level: Int, to d: AVCaptureDevice) {
        if d.isLowLightBoostSupported { d.automaticallyEnablesLowLightBoostWhenAvailable = true }
        guard let seconds = NightSight.frameSeconds(level: level) else {
            d.activeVideoMaxFrameDuration = .invalid   // back to the format's default
            return
        }
        // Never ask for a frame longer than the sensor format can deliver.
        let slowest = d.activeFormat.videoSupportedFrameRateRanges.map { $0.maxFrameDuration.seconds }.max() ?? (1.0 / 30.0)
        let fastest = d.activeFormat.videoSupportedFrameRateRanges.map { $0.minFrameDuration.seconds }.min() ?? (1.0 / 30.0)
        let t = max(fastest, min(seconds, slowest))
        d.activeVideoMaxFrameDuration = CMTime(seconds: t, preferredTimescale: 600)
    }

    @objc private func interrupted(_ note: Notification) {
        var reason = "The camera is in use elsewhere."
        if let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int, let r = AVCaptureSession.InterruptionReason(rawValue: raw) {
            switch r {
            case .videoDeviceNotAvailableWithMultipleForegroundApps: reason = "The camera isn't available in Split View."
            case .videoDeviceNotAvailableDueToSystemPressure: reason = "The camera paused because the device is too warm."
            case .videoDeviceInUseByAnotherClient: reason = "Another app is using the camera."
            default: break
            }
        }
        publish { $0.status = .interrupted(reason) }
    }

    @objc private func interruptionEnded() { publish { $0.status = .running } }

    @objc private func runtimeError(_ note: Notification) {
        sessionQueue.async { [weak self] in
            guard let self, self.configured else { return }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    // MARK: Lens and zoom

    func select(_ lens: CameraLens) {
        sessionQueue.async { [weak self] in
            guard let self, let dev = self.devices[lens.id], dev.uniqueID != self.device?.uniqueID,
                  let newInput = try? AVCaptureDeviceInput(device: dev) else { return }
            self.session.beginConfiguration()
            if let old = self.input { self.session.removeInput(old) }
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.input = newInput; self.device = dev
            } else if let old = self.input, self.session.canAddInput(old) {
                self.session.addInput(old)
            }
            self.session.commitConfiguration()
            self.deviceDidChange(lens: lens)
        }
    }

    func flip() {
        let wantFront = !(activeLens?.isFront ?? false)
        if let target = lenses.first(where: { $0.isFront == wantFront && (wantFront || $0.title == "1") }) ?? lenses.first(where: { $0.isFront == wantFront }) {
            select(target)
        }
    }

    func setZoom(_ factor: CGFloat) {
        guard factor.isFinite else { return }
        let z = min(max(1, factor), maxZoom)
        zoomFactor = z
        withDevice { d in
            // `maxZoom` can be a lens behind after a switch; clamp to what this camera allows now.
            let v = Self.clampZoom(z, min: d.minAvailableVideoZoomFactor, max: min(d.maxAvailableVideoZoomFactor, d.activeFormat.videoMaxZoomFactor))
            if let e = ObjC.attempt({ d.videoZoomFactor = v }) { CameraEngine.log("zoom refused: \(e.reason ?? e.name.rawValue)") }
        }
    }

    /// A zoom factor the camera will accept: finite and inside its range.
    static func clampZoom(_ z: CGFloat, min lo: CGFloat, max hi: CGFloat) -> CGFloat {
        let lo = lo.isFinite && lo > 0 ? lo : 1
        let hi = hi.isFinite ? Swift.max(hi, lo) : lo
        guard z.isFinite else { return lo }
        return Swift.min(Swift.max(z, lo), hi)
    }

    static func log(_ message: String) {
        #if DEBUG
        print("[Camera] \(message)")
        #endif
    }

    // MARK: Exposure, focus, white balance

    private func withDevice(_ body: @escaping (AVCaptureDevice) -> Void) {
        sessionQueue.async { [weak self] in
            guard let d = self?.device, (try? d.lockForConfiguration()) != nil else { return }
            body(d)
            d.unlockForConfiguration()
        }
    }

    func setExposureBias(_ ev: Double) {
        let c = capabilities
        let v = Float(min(max(ev, c.minExposureBias), c.maxExposureBias))
        withDevice { $0.setExposureTargetBias(v, completionHandler: nil) }
    }

    /// Manual shutter and ISO. Values are clamped to what the sensor format supports.
    func setManualExposure(iso: Double, shutterSeconds: Double) {
        guard capabilities.supportsManualExposure else { return }
        isManualExposure = true; isExposureLocked = false
        withDevice { d in
            let f = d.activeFormat
            let i = min(max(Float(iso), f.minISO), f.maxISO)
            let t = min(max(shutterSeconds, f.minExposureDuration.seconds), f.maxExposureDuration.seconds)
            d.setExposureModeCustom(duration: CMTime(seconds: t, preferredTimescale: 1_000_000), iso: i, completionHandler: nil)
        }
    }

    func setAutoExposure() {
        isManualExposure = false; isExposureLocked = false
        withDevice { d in if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure } }
    }

    func toggleExposureLock() {
        let lock = !isExposureLocked
        isExposureLocked = lock; isManualExposure = false
        withDevice { d in
            if lock, d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
            else if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        }
    }

    /// 0 = nearest focus, 1 = infinity.
    func setManualFocus(lensPosition: Double) {
        guard capabilities.supportsManualFocus else { return }
        isManualFocus = true
        withDevice { $0.setFocusModeLocked(lensPosition: Float(min(max(lensPosition, 0), 1)), completionHandler: nil) }
    }

    func setAutoFocus() {
        isManualFocus = false
        withDevice { d in CameraEngine.continuousFocus(d, at: nil) }
    }

    /// Continuous autofocus on `point` (device coordinates), or on the centre of the frame when nil.
    /// Continuous mode keeps tracking after it finds focus; the one-shot mode locks wherever it lands,
    /// which leaves every later picture soft if that first attempt missed. Device must be locked for configuration.
    private static func continuousFocus(_ d: AVCaptureDevice, at point: CGPoint?) {
        if d.isAutoFocusRangeRestrictionSupported { d.autoFocusRangeRestriction = .none }
        if d.isSmoothAutoFocusSupported { d.isSmoothAutoFocusEnabled = false }   // fast stills focus, not the slow video pull
        if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = point ?? CGPoint(x: 0.5, y: 0.5) }
        if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        else if d.isFocusModeSupported(.autoFocus) { d.focusMode = .autoFocus }
    }

    /// Puts focus, exposure and white balance back in the camera's hands. Device must be locked for configuration.
    private static func resetToAutomatic(_ d: AVCaptureDevice) {
        continuousFocus(d, at: nil)
        if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5) }
        if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
        d.isSubjectAreaChangeMonitoringEnabled = false
    }

    /// Tap to focus and meter. `point` is in capture-device coordinates (0...1, landscape sensor space).
    /// The camera keeps focusing on that spot until the scene changes, then goes back to the whole frame.
    func focus(at point: CGPoint) {
        let manualFocus = isManualFocus, manualExposure = isManualExposure || isExposureLocked
        withDevice { d in
            if !manualFocus { CameraEngine.continuousFocus(d, at: point) }
            if !manualExposure, d.isExposurePointOfInterestSupported {
                d.exposurePointOfInterest = point
                if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            }
            d.isSubjectAreaChangeMonitoringEnabled = true
        }
    }

    /// The scene moved on after a tap-to-focus: return to focusing and metering on the whole frame.
    @objc private func subjectAreaChanged(_ note: Notification) {
        guard let changed = note.object as? AVCaptureDevice else { return }
        let changedID = changed.uniqueID
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let manualFocus = self.isManualFocus, manualExposure = self.isManualExposure || self.isExposureLocked
            self.withDevice { d in
                guard d.uniqueID == changedID else { return }
                if !manualFocus { CameraEngine.continuousFocus(d, at: nil) }
                if !manualExposure, d.isExposurePointOfInterestSupported {
                    d.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
                    if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                }
                d.isSubjectAreaChangeMonitoringEnabled = false
            }
        }
    }

    func setWhiteBalance(kelvin: Double, tint: Double = 0) {
        guard capabilities.supportsManualWhiteBalance else { return }
        isManualWhiteBalance = true
        withDevice { d in
            let tt = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: Float(kelvin), tint: Float(tint))
            var g = d.deviceWhiteBalanceGains(for: tt)
            let m = d.maxWhiteBalanceGain
            g.redGain = min(max(1, g.redGain), m); g.greenGain = min(max(1, g.greenGain), m); g.blueGain = min(max(1, g.blueGain), m)
            d.setWhiteBalanceModeLocked(with: g, completionHandler: nil)
        }
    }

    func setAutoWhiteBalance() {
        isManualWhiteBalance = false
        withDevice { d in if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance } }
    }

    // MARK: Capture

    /// Works out what will really be recorded for the requested mode right now.
    func plan(for mode: CaptureMode, lowLight: Bool) -> CapturePlan {
        CapturePlanner.plan(mode: mode, capabilities: capabilities, flashOn: flashMode != .off, lowLight: lowLight,
                            subjectMoving: false, thermalConstrained: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
    }

    func capture(mode: CaptureMode, lowLight: Bool, location: CLLocation?, completion: @escaping (Result<CaptureResult, Error>) -> Void) {
        guard status == .running, configured else { completion(.failure(CameraError.notReady)); return }
        guard !isCapturing else { completion(.failure(CameraError.busy)); return }
        isCapturing = true
        let plan = self.plan(for: mode, lowLight: lowLight)
        let flash = flashMode
        let manual = isManualExposure
        let lensTitle = activeLens.map { $0.isFront ? "Front" : "\($0.title)×" }
        let kelvin = readout.kelvin
        let userBias = readout.bias

        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let device = self.device else {
                DispatchQueue.main.async { self.isCapturing = false; completion(.failure(CameraError.notReady)) }
                return
            }
            // The photo output needs a live video connection, or capturePhoto raises.
            guard let photoConnection = self.photoOutput.connection(with: .video), photoConnection.isEnabled, photoConnection.isActive else {
                DispatchQueue.main.async { self.isCapturing = false; completion(.failure(CameraError.notReady)) }
                return
            }
            // What the camera supports right now. Zooming can move a multi-lens camera onto another
            // lens, and the RAW formats and bracket size read when the lens was chosen can be stale.
            let rawNow = Set(self.photoOutput.availableRawPhotoPixelFormatTypes)
            let bayer = self.bayerFormat.flatMap { rawNow.contains($0) ? $0 : nil }
            let proRAW = self.proRAWFormat.flatMap { rawNow.contains($0) ? $0 : nil }
            let bracketFits = plan.bracketBiases.count >= 2 && self.photoOutput.maxBracketedCapturePhotoCount >= plan.bracketBiases.count
            // Let autofocus finish before the exposure, for up to 0.7 s, so a press mid-hunt is still sharp.
            var waits = 0
            while device.focusMode != .locked, device.isAdjustingFocus, waits < 14 {
                Thread.sleep(forTimeInterval: 0.05)
                waits += 1
            }
            let finish: (Result<CaptureResult, Error>) -> Void = { result in
                DispatchQueue.main.async { self.isCapturing = false; completion(result) }
            }
            var format = plan.format
            var reason = plan.fallbackReason
            let settings: AVCapturePhotoSettings
            switch format {
            case .bracketedRAW where bayer != nil && bracketFits:
                let bracket: [AVCaptureBracketedStillImageSettings]
                if manual {
                    let f = device.activeFormat
                    let base = device.exposureDuration.seconds
                    bracket = plan.bracketBiases.map { b in
                        let t = min(max(base * pow(2, b), f.minExposureDuration.seconds), f.maxExposureDuration.seconds)
                        return AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                            exposureDuration: CMTime(seconds: t, preferredTimescale: 1_000_000), iso: device.iso)
                    }
                } else {
                    bracket = plan.bracketBiases.map { b in
                        let v = min(max(Float(userBias + b), device.minExposureTargetBias), device.maxExposureTargetBias)
                        return AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: v)
                    }
                }
                let s = AVCapturePhotoBracketSettings(rawPixelFormatType: bayer!, processedFormat: nil, bracketedSettings: bracket)
                s.isLensStabilizationEnabled = self.photoOutput.isLensStabilizationDuringBracketedCaptureSupported
                settings = s
            case .bayerRAW where bayer != nil, .bracketedRAW where bayer != nil:
                if format == .bracketedRAW { reason = reason ?? "This lens can't take a bracket right now, so one RAW frame was kept." }
                format = .bayerRAW
                settings = AVCapturePhotoSettings(rawPixelFormatType: bayer!)
            case .proRAW where proRAW != nil:
                settings = AVCapturePhotoSettings(rawPixelFormatType: proRAW!)
                settings.photoQualityPrioritization = self.qualityPrioritization
            default:
                if format != .processedHEIC { reason = reason ?? "RAW capture wasn't available for this shot." }
                format = .processedHEIC
                settings = self.processedSettings()
            }
            if format != .bracketedRAW, self.photoOutput.supportedFlashModes.contains(flash) { settings.flashMode = flash }
            let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
            if photoConnection.isVideoMirroringSupported {
                photoConnection.automaticallyAdjustsVideoMirroring = false
                photoConnection.isVideoMirrored = device.position == .front
            }
            if photoConnection.isVideoRotationAngleSupported(angle) { photoConnection.videoRotationAngle = angle }

            let nominal = plan.bracketBiases
            let processor = CaptureProcessor(
                willCapture: { [weak self] in DispatchQueue.main.async { self?.onShutter?() } },
                completion: { [weak self] processor in
                    self?.sessionQueue.async { self?.processors = self?.processors.filter { $0.value !== processor } ?? [:] }
                    if processor.frames.isEmpty {
                        finish(.failure(processor.error ?? CameraError.noData)); return
                    }
                    // Order bracket frames by sequence and measure their true exposure offsets from EXIF.
                    let frames = processor.frames.sorted { $0.sequence < $1.sequence }
                    let ref = frames[0]
                    var out: [CapturedFrame] = []
                    for (i, f) in frames.enumerated() {
                        var bias = i < nominal.count ? nominal[i] - nominal[0] : 0
                        if let a = f.exposureProduct, let b = ref.exposureProduct, a > 0, b > 0 { bias = log2(a / b) }
                        out.append(CapturedFrame(data: f.data, isRAW: f.isRAW, bias: i == 0 ? 0 : bias))
                    }
                    var resultFormat = format
                    if format == .bracketedRAW && out.count < 2 { resultFormat = .bayerRAW; reason = "Only one bracket frame was delivered." }
                    var result = CaptureResult(frames: out, format: resultFormat, mode: mode)
                    result.iso = ref.iso; result.shutterSeconds = ref.shutter; result.aperture = ref.aperture
                    result.focalLength = ref.focalLength; result.lensName = ref.lensModel ?? lensTitle
                    result.whiteBalanceKelvin = kelvin > 0 ? kelvin : nil
                    result.location = location
                    result.fallbackReason = reason
                    finish(.success(result))
                })
            self.processors[settings.uniqueID] = processor
            guard let refused = ObjC.attempt({ self.photoOutput.capturePhoto(with: settings, delegate: processor) }) else { return }
            // The camera refused the request. Never crash for it: take an ordinary photograph instead.
            self.processors[settings.uniqueID] = nil
            CameraEngine.log("capture refused (\(format.rawValue)): \(refused.reason ?? refused.name.rawValue)")
            guard format != .processedHEIC else { finish(.failure(CameraError.refused)); return }
            format = .processedHEIC
            reason = "RAW wasn't available for this shot, so it was taken as HEIC."
            let fallback = self.processedSettings()
            if self.photoOutput.supportedFlashModes.contains(flash) { fallback.flashMode = flash }
            self.processors[fallback.uniqueID] = processor
            if let again = ObjC.attempt({ self.photoOutput.capturePhoto(with: fallback, delegate: processor) }) {
                self.processors[fallback.uniqueID] = nil
                CameraEngine.log("fallback capture refused: \(again.reason ?? again.name.rawValue)")
                finish(.failure(CameraError.refused))
            }
        }
    }

    /// Settings for an ordinary processed photograph (HEIC where available).
    private func processedSettings() -> AVCapturePhotoSettings {
        let s = photoOutput.availablePhotoCodecTypes.contains(.hevc)
            ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            : AVCapturePhotoSettings()
        s.photoQualityPrioritization = qualityPrioritization
        return s
    }

    /// Never above what the output was configured for: asking for more raises.
    private var qualityPrioritization: AVCapturePhotoOutput.QualityPrioritization {
        photoOutput.maxPhotoQualityPrioritization.rawValue >= AVCapturePhotoOutput.QualityPrioritization.quality.rawValue
            ? .quality : photoOutput.maxPhotoQualityPrioritization
    }
}

// MARK: Video

extension CameraEngine: AVCaptureFileOutputRecordingDelegate {
    /// Starts a video: called when Capture is held. Sound is recorded when the microphone is
    /// allowed; without it the video is silent rather than not recorded at all.
    func startRecording() {
        guard configured, !isRecording else { return }
        isRecording = true
        sessionQueue.async { [weak self] in self?.stopRequested = false }
        let begin = { [weak self] (withSound: Bool) in self?.sessionQueue.async { self?.beginRecording(withSound: withSound) } }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: begin(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in begin(ok) }
        default: begin(false)
        }
    }

    /// Ends the video: called when Capture is let go.
    func stopRecording() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() } else { self.stopRequested = true }
        }
    }

    /// Session queue.
    private func beginRecording(withSound: Bool) {
        guard let device, !stopRequested else { return finishWithoutVideo(nil) }
        session.beginConfiguration()
        if withSound, audioInput == nil, let mic = AVCaptureDevice.default(for: .audio),
           let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
            session.addInput(input); audioInput = input
        }
        let attached = session.outputs.contains(movieOutput) || {
            guard session.canAddOutput(movieOutput) else { return false }
            session.addOutput(movieOutput); return true
        }()
        session.commitConfiguration()
        guard attached, let connection = movieOutput.connection(with: .video) else {
            return finishWithoutVideo("Video isn't available with this camera.")
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = device.position == .front
        }
        let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? Self.portraitAngle
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .auto }
        if stopRequested { return finishWithoutVideo(nil) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Silver-\(UUID().uuidString).mov")
        movieOutput.startRecording(to: url, recordingDelegate: self)
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        publish { $0.recordingStartedAt = Date() }
        if stopRequested { output.stopRecording() }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        // A recording that hits a limit still finishes the file; only a missing file is a failure.
        let finished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? (error == nil)
        sessionQueue.async { [weak self] in self?.detachMovieOutput() }
        guard finished, FileManager.default.fileExists(atPath: url.path) else {
            try? FileManager.default.removeItem(at: url)
            return publishVideoResult(false, "The video couldn't be recorded.")
        }
        Task { [weak self] in
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                try? FileManager.default.removeItem(at: url)
                self?.publishVideoResult(false, "Allow Silver to add to your photo library in Settings to keep videos.")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.shouldMoveFile = true
                    request.addResource(with: .video, fileURL: url, options: options)
                }
                self?.publishVideoResult(true, nil)
            } catch {
                try? FileManager.default.removeItem(at: url)
                self?.publishVideoResult(false, "The video couldn't be saved to your photo library.")
            }
        }
    }

    /// Session queue.
    private func finishWithoutVideo(_ reason: String?) {
        detachMovieOutput()
        publishVideoResult(false, reason)
    }

    private func publishVideoResult(_ saved: Bool, _ reason: String?) {
        publish { e in
            e.isRecording = false; e.recordingStartedAt = nil
            e.onVideoFinished?(saved, reason)
        }
    }

    /// Takes the movie output and microphone off again, so photographs get ProRAW and full quality
    /// back. Session queue.
    private func detachMovieOutput() {
        guard session.outputs.contains(movieOutput) || audioInput != nil else { return }
        session.beginConfiguration()
        if session.outputs.contains(movieOutput) { session.removeOutput(movieOutput) }
        if let audioInput { session.removeInput(audioInput); self.audioInput = nil }
        session.commitConfiguration()
        if photoOutput.isAppleProRAWSupported { photoOutput.isAppleProRAWEnabled = true }
        orientViewfinder(front: device?.position == .front)
    }
}

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // The screen is portrait: a landscape frame means the connection lost its rotation
        // (seen after switching to the front camera). Ask the session to fix it, and meanwhile
        // turn the frame upright ourselves so the viewfinder is never shown sideways.
        guard CVPixelBufferGetWidth(buffer) > CVPixelBufferGetHeight(buffer) else {
            reorientStrikes = 0
            onFrame?(buffer, .up); return
        }
        let camera = connection.inputPorts.lazy.compactMap { ($0.input as? AVCaptureDeviceInput)?.device }.first
        let front = camera?.position == .front
        reorientStrikes += 1
        if !reorientPending, reorientStrikes % 30 == 1, connection.isVideoRotationAngleSupported(Self.portraitAngle) {
            reorientPending = true
            sessionQueue.async { [weak self] in self?.orientViewfinder(front: front) }
        }
        onFrame?(buffer, Self.uprightOrientation(front: front, mirrored: connection.isVideoMirrored))
    }

    /// How to turn a sensor-native (landscape) frame into the portrait viewfinder: the back
    /// camera rotates a quarter turn clockwise; the front camera is also shown mirrored, like
    /// a mirror, whether or not the connection already flipped it.
    static func uprightOrientation(front: Bool, mirrored: Bool) -> CGImagePropertyOrientation {
        guard front else { return .right }
        return mirrored ? .left : .leftMirrored
    }
}

/// Collects the photos of one capture request.
private final class CaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate {
    struct Frame {
        var data: Data
        var isRAW: Bool
        var sequence: Int
        var iso: Double?
        var shutter: Double?
        var aperture: Double?
        var focalLength: Double?
        var lensModel: String?
        var exposureProduct: Double? { if let i = iso, let s = shutter { return i * s }; return nil }
    }

    private(set) var frames: [Frame] = []
    private(set) var error: Error?
    private let willCapture: () -> Void
    private let completion: (CaptureProcessor) -> Void

    init(willCapture: @escaping () -> Void, completion: @escaping (CaptureProcessor) -> Void) {
        self.willCapture = willCapture
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        willCapture()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { self.error = error; return }
        guard let data = photo.fileDataRepresentation() else { return }
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
        frames.append(Frame(data: data, isRAW: photo.isRawPhoto, sequence: photo.sequenceCount > 0 ? photo.sequenceCount : frames.count + 1,
                            iso: iso,
                            shutter: (exif[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue,
                            aperture: (exif[kCGImagePropertyExifFNumber as String] as? NSNumber)?.doubleValue,
                            focalLength: (exif[kCGImagePropertyExifFocalLength as String] as? NSNumber)?.doubleValue,
                            lensModel: exif[kCGImagePropertyExifLensModel as String] as? String))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error, frames.isEmpty { self.error = error }
        completion(self)
    }
}
