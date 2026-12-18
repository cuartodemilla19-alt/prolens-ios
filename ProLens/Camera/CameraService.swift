import AVFoundation
import Photos
import UIKit

/// Motor de cámara: AVCaptureSession con control manual total
/// (ISO, obturador, EV, balance de blancos en Kelvin, enfoque manual, zoom,
/// RAW / ProRAW / HEIF, bracketing de exposición, 48 MP y video con Apple Log).
final class CameraService: NSObject, ObservableObject {

    // MARK: Sesión
    let session = AVCaptureSession()
    let analyzer = FrameAnalyzer()
    let dual = DualCameraService()
    private let sessionQueue = DispatchQueue(label: "prolens.session")
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let videoDataOutput = AVCaptureVideoDataOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var device: AVCaptureDevice? { videoInput?.device }
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var processors: [Int64: PhotoCaptureProcessor] = [:]
    private var kvo: [NSKeyValueObservation] = []
    private var lensMultiplier: [LensKind: CGFloat] = [.ultraWide: 0.5, .wide: 1, .tele: 3, .front: 1]
    private var configured = false

    // MARK: Estado publicado
    @Published var authorized = true
    @Published var mode: CaptureMode = .photo
    @Published var lens: LensKind = .wide
    @Published var availableLenses: [LensKind] = []

    @Published var autoExposure = true
    @Published var iso: Float = 100
    @Published var isoRange: ClosedRange<Float> = 25...3200
    @Published var shutter: Double = 1.0 / 60
    @Published var shutterRange: ClosedRange<Double> = (1.0 / 8000)...1.0
    @Published var bias: Float = 0
    @Published var biasRange: ClosedRange<Float> = -8...8
    @Published var meterOffset: Float = 0          // fotómetro: desvío respecto a exposición "correcta"

    @Published var autoWB = true
    @Published var temperature: Float = 5500
    @Published var tint: Float = 0

    @Published var autoFocus = true
    @Published var lensPosition: Float = 0.5

    @Published var zoom: CGFloat = 1               // factor del dispositivo físico
    @Published var zoomRange: ClosedRange<CGFloat> = 1...10

    @Published var torch = false
    @Published var flash: FlashOption = .off
    @Published var format: CaptureFormat = .heif { didSet { if oldValue != format { applyFormat() } } }
    @Published var supportsRAW = false
    @Published var supportsProRAW = false
    @Published var supportsMaxResolution = false
    @Published var useMaxResolution = false { didSet { if oldValue != useMaxResolution { applyPhotoDimensions() } } }
    @Published var bracketing = false
    @Published var timer: TimerOption = .off
    @Published var countdown = 0

    @Published var videoResolution: VideoResolution = .uhd
    @Published var videoFPS = 30
    @Published var appleLog = false
    @Published var supportsAppleLog = false
    @Published var isRecording = false
    @Published var recordingSeconds = 0

    // Estilo de película (visor y foto)
    @Published var look: FilmLook = .none { didSet { PreviewSink.shared.look = look } }

    // Larga exposición
    @Published var longStyle: LongExposureStyle = .silk
    @Published var longDuration: Double = 3
    @Published var longProgress: Double?

    // Doble cámara: foto o video
    @Published var dualVideo = true

    @Published var isCapturing = false
    @Published var flashScreen = false
    @Published var lastThumbnail: UIImage?
    @Published var lastPhotoData: Data?
    @Published var message: String?

    /// Zoom mostrado al usuario (0.5x, 1x, 3x… relativo al gran angular).
    var displayZoom: CGFloat { zoom * (lensMultiplier[lens] ?? 1) }

    // MARK: Ciclo de vida

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { self.authorized = ok }
                if ok { self.configureAndRun() }
            }
        default:
            DispatchQueue.main.async { self.authorized = false }
        }
    }

    func stop() {
        dual.stop()
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    /// Vuelve todo a automático (al salir del modo Pro).
    func resetToAuto() {
        setAutoExposure()
        setBias(0)
        setAutoWhiteBalance()
        setAutoFocus()
        bracketing = false
        if format != .heif { format = .heif }
    }

    func attach(previewLayer: AVCaptureVideoPreviewLayer) {
        self.previewLayer = previewLayer
        sessionQueue.async { self.makeRotationCoordinator() }
    }

    private func configureAndRun() {
        if mode == .dual { dual.start(); return }
        sessionQueue.async {
            if !self.configured { self.configureSession() }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo

        discoverLenses()
        if let dev = findDevice(.wide), let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) {
            session.addInput(input)
            videoInput = input
        }

        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            photoOutput.maxPhotoQualityPrioritization = .quality
        }

        videoDataOutput.alwaysDiscardsLateVideoFrames = true
        videoDataOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoDataOutput.setSampleBufferDelegate(analyzer, queue: analyzer.queue)
        if session.canAddOutput(videoDataOutput) { session.addOutput(videoDataOutput) }
        session.commitConfiguration()

        configured = true
        afterDeviceChange()
    }

    // MARK: Lentes

    private func discoverLenses() {
        let back = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            mediaType: .video, position: .back).devices
        var lenses: [LensKind] = []
        let wide = back.first { $0.deviceType == .builtInWideAngleCamera }
        func multiplier(_ d: AVCaptureDevice) -> CGFloat {
            guard let wide else { return 1 }
            let a = tan(Double(wide.activeFormat.videoFieldOfView) * .pi / 360)
            let b = tan(Double(d.activeFormat.videoFieldOfView) * .pi / 360)
            return CGFloat((a / b * 10).rounded() / 10)
        }
        if let d = back.first(where: { $0.deviceType == .builtInUltraWideCamera }) { lenses.append(.ultraWide); lensMultiplier[.ultraWide] = multiplier(d) }
        if wide != nil { lenses.append(.wide) }
        if let d = back.first(where: { $0.deviceType == .builtInTelephotoCamera }) { lenses.append(.tele); lensMultiplier[.tele] = multiplier(d) }
        if AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil { lenses.append(.front) }
        DispatchQueue.main.async { self.availableLenses = lenses }
    }

    private func findDevice(_ lens: LensKind) -> AVCaptureDevice? {
        AVCaptureDevice.default(lens.deviceType, for: .video, position: lens.position)
    }

    func lensLabel(_ lens: LensKind) -> String {
        if lens == .front { return "Selfie" }
        let m = lensMultiplier[lens] ?? 1
        return m < 1 ? String(format: ".%.0f", m * 10) : String(format: "%.0f", m)
    }

    func select(lens newLens: LensKind) {
        guard !isRecording else { return }
        sessionQueue.async {
            guard let dev = self.findDevice(newLens), let input = try? AVCaptureDeviceInput(device: dev) else { return }
            self.session.beginConfiguration()
            if let old = self.videoInput { self.session.removeInput(old) }
            if self.session.canAddInput(input) {
                self.session.addInput(input)
                self.videoInput = input
            } else if let old = self.videoInput {
                self.session.addInput(old)
            }
            self.session.commitConfiguration()
            DispatchQueue.main.async { self.lens = newLens }
            self.afterDeviceChange()
            if self.mode == .video { self.applyVideoFormat() }
        }
    }

    /// Se llama en sessionQueue cada vez que cambia el dispositivo.
    private func afterDeviceChange() {
        guard let dev = device else { return }
        makeRotationCoordinator()
        observe(dev)
        applyFormat()
        applyPhotoDimensions()
        updateConnections()

        let f = dev.activeFormat
        let isoR = f.minISO...f.maxISO
        let minS = max(CMTimeGetSeconds(f.minExposureDuration), 1.0 / 8000)
        let maxS = max(minS, min(CMTimeGetSeconds(f.maxExposureDuration), 1.0))
        let zr = dev.minAvailableVideoZoomFactor...min(dev.maxAvailableVideoZoomFactor, 20)
        let br = dev.minExposureTargetBias...dev.maxExposureTargetBias
        let dims = f.supportedMaxPhotoDimensions.map { Int($0.width) * Int($0.height) }
        let supportsMax = (dims.max() ?? 0) > 20_000_000
        let log = f.supportedColorSpaces.contains(.appleLog)

        try? dev.lockForConfiguration()
        dev.exposureMode = .continuousAutoExposure
        if dev.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { dev.whiteBalanceMode = .continuousAutoWhiteBalance }
        if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
        dev.setExposureTargetBias(0, completionHandler: nil)
        dev.videoZoomFactor = 1
        dev.unlockForConfiguration()

        DispatchQueue.main.async {
            self.isoRange = isoR
            self.shutterRange = minS...maxS
            self.zoomRange = zr
            self.biasRange = br
            self.supportsMaxResolution = supportsMax
            self.supportsAppleLog = log
            self.autoExposure = true
            self.autoWB = true
            self.autoFocus = true
            self.bias = 0
            self.zoom = 1
            self.torch = false
        }
    }

    private func makeRotationCoordinator() {
        guard let dev = device else { return }
        DispatchQueue.main.async {
            self.rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: dev, previewLayer: self.previewLayer)
            if let conn = self.previewLayer?.connection, conn.isVideoRotationAngleSupported(90) {
                conn.videoRotationAngle = 90
            }
        }
    }

    private func updateConnections() {
        if let conn = videoDataOutput.connection(with: .video) {
            if conn.isVideoRotationAngleSupported(90) { conn.videoRotationAngle = 90 }
            if conn.isVideoMirroringSupported { conn.isVideoMirrored = lens == .front }
        }
    }

    /// Observa los valores reales del sensor para mostrarlos en vivo en modo automático.
    private func observe(_ dev: AVCaptureDevice) {
        kvo.removeAll()
        kvo.append(dev.observe(\.iso, options: [.new]) { [weak self] d, _ in
            let v = d.iso
            DispatchQueue.main.async { if self?.autoExposure == true { self?.iso = v } }
        })
        kvo.append(dev.observe(\.exposureDuration, options: [.new]) { [weak self] d, _ in
            let v = CMTimeGetSeconds(d.exposureDuration)
            DispatchQueue.main.async { if self?.autoExposure == true { self?.shutter = v } }
        })
        kvo.append(dev.observe(\.exposureTargetOffset, options: [.new]) { [weak self] d, _ in
            let v = d.exposureTargetOffset
            DispatchQueue.main.async { self?.meterOffset = v }
        })
        kvo.append(dev.observe(\.lensPosition, options: [.new]) { [weak self] d, _ in
            let v = d.lensPosition
            DispatchQueue.main.async { if self?.autoFocus == true { self?.lensPosition = v } }
        })
        kvo.append(dev.observe(\.deviceWhiteBalanceGains, options: [.new]) { [weak self] d, _ in
            let tt = d.temperatureAndTintValues(for: d.deviceWhiteBalanceGains)
            DispatchQueue.main.async {
                if self?.autoWB == true { self?.temperature = tt.temperature; self?.tint = tt.tint }
            }
        })
    }

    // MARK: Controles manuales

    private func configure(_ block: @escaping (AVCaptureDevice) -> Void) {
        sessionQueue.async {
            guard let dev = self.device else { return }
            do {
                try dev.lockForConfiguration()
                block(dev)
                dev.unlockForConfiguration()
            } catch {
                DispatchQueue.main.async { self.message = "No se pudo configurar la cámara" }
            }
        }
    }

    /// ISO + obturador manuales (modo M).
    func setManualExposure(iso newISO: Float? = nil, shutter newShutter: Double? = nil) {
        let isoV = min(max(newISO ?? iso, isoRange.lowerBound), isoRange.upperBound)
        let sV = min(max(newShutter ?? shutter, shutterRange.lowerBound), shutterRange.upperBound)
        autoExposure = false
        iso = isoV
        shutter = sV
        configure { dev in
            guard dev.isExposureModeSupported(.custom) else { return }
            let duration = CMTime(seconds: sV, preferredTimescale: 1_000_000)
            dev.setExposureModeCustom(duration: duration, iso: isoV, completionHandler: nil)
        }
    }

    func setAutoExposure() {
        autoExposure = true
        configure { dev in
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
        }
    }

    func setBias(_ value: Float) {
        let v = min(max(value, biasRange.lowerBound), biasRange.upperBound)
        bias = v
        configure { $0.setExposureTargetBias(v, completionHandler: nil) }
    }

    func setWhiteBalance(temperature t: Float, tint ti: Float? = nil) {
        autoWB = false
        temperature = t
        let tintV = ti ?? tint
        tint = tintV
        configure { dev in
            guard dev.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            let values = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: t, tint: tintV)
            var g = dev.deviceWhiteBalanceGains(for: values)
            let maxG = dev.maxWhiteBalanceGain
            g.redGain = min(max(g.redGain, 1), maxG)
            g.greenGain = min(max(g.greenGain, 1), maxG)
            g.blueGain = min(max(g.blueGain, 1), maxG)
            dev.setWhiteBalanceModeLocked(with: g, completionHandler: nil)
        }
    }

    func setAutoWhiteBalance() {
        autoWB = true
        configure { dev in
            if dev.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { dev.whiteBalanceMode = .continuousAutoWhiteBalance }
        }
    }

    func setManualFocus(_ position: Float) {
        let p = min(max(position, 0), 1)
        autoFocus = false
        lensPosition = p
        configure { dev in
            guard dev.isLockingFocusWithCustomLensPositionSupported else { return }
            dev.setFocusModeLocked(lensPosition: p, completionHandler: nil)
        }
    }

    func setAutoFocus() {
        autoFocus = true
        configure { dev in
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
        }
    }

    /// Toque para enfocar/medir en un punto (coordenadas de dispositivo 0…1).
    func focusAndMeter(at devicePoint: CGPoint) {
        let manualExposure = !autoExposure
        let manualFocus = !autoFocus
        configure { dev in
            if !manualFocus, dev.isFocusPointOfInterestSupported {
                dev.focusPointOfInterest = devicePoint
                dev.focusMode = .autoFocus
            }
            if !manualExposure, dev.isExposurePointOfInterestSupported {
                dev.exposurePointOfInterest = devicePoint
                dev.exposureMode = .continuousAutoExposure
            }
            dev.isSubjectAreaChangeMonitoringEnabled = true
        }
    }

    func setZoom(_ factor: CGFloat, animated: Bool = false) {
        let z = min(max(factor, zoomRange.lowerBound), zoomRange.upperBound)
        zoom = z
        configure { dev in
            if animated { dev.ramp(toVideoZoomFactor: z, withRate: 8) } else { dev.videoZoomFactor = z }
        }
    }

    func toggleTorch() {
        torch.toggle()
        let on = torch
        configure { dev in
            guard dev.hasTorch, dev.isTorchAvailable else { return }
            dev.torchMode = on ? .on : .off
        }
    }

    // MARK: Formato de foto

    private func applyFormat() {
        let fmt = format
        sessionQueue.async {
            let proSupported = self.photoOutput.isAppleProRAWSupported
            self.session.beginConfiguration()
            if proSupported { self.photoOutput.isAppleProRAWEnabled = (fmt == .proRAW) }
            self.session.commitConfiguration()
            let raws = self.photoOutput.availableRawPhotoPixelFormatTypes
            let bayer = raws.contains { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
            DispatchQueue.main.async {
                self.supportsProRAW = proSupported
                // Los formatos Bayer solo se listan con ProRAW desactivado.
                if fmt != .proRAW { self.supportsRAW = bayer }
            }
        }
    }

    private func applyPhotoDimensions() {
        let useMax = useMaxResolution
        sessionQueue.async {
            guard let dev = self.device else { return }
            let all = dev.activeFormat.supportedMaxPhotoDimensions
            guard !all.isEmpty else { return }
            let area: (CMVideoDimensions) -> Int = { Int($0.width) * Int($0.height) }
            let target: CMVideoDimensions
            if useMax {
                target = all.max { area($0) < area($1) }!
            } else {
                target = all.min { abs(area($0) - 12_000_000) < abs(area($1) - 12_000_000) }!
            }
            self.photoOutput.maxPhotoDimensions = target
        }
    }

    // MARK: Captura de foto

    func shutterPressed() {
        switch mode {
        case .video: toggleRecording(); return
        case .dual: dualVideo ? dual.toggleRecording() : takeDualPhoto(); return
        case .longExposure: captureLongExposure(); return
        case .photo: break
        }
        guard !isCapturing, countdown == 0 else { return }
        if timer == .off { capturePhoto(); return }
        countdown = timer.rawValue
        tick()
    }

    private func tick() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard self.countdown > 0 else { return }
            self.countdown -= 1
            if self.countdown == 0 { self.capturePhoto() } else { self.tick() }
        }
    }

    func capturePhoto() {
        isCapturing = true
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        let fmt = format
        let flashMode = flash.avMode
        let bracket = bracketing
        let manual = !autoExposure
        let iso = self.iso
        let shutter = self.shutter
        let mirrored = lens == .front
        let look = self.look

        sessionQueue.async {
            if let conn = self.photoOutput.connection(with: .video) {
                if conn.isVideoRotationAngleSupported(angle) { conn.videoRotationAngle = angle }
                if conn.isVideoMirroringSupported { conn.isVideoMirrored = mirrored }
            }
            guard let settings = self.makeSettings(format: fmt, flash: flashMode, bracket: bracket,
                                                   manual: manual, iso: iso, shutter: shutter) else {
                DispatchQueue.main.async {
                    self.isCapturing = false
                    self.message = "Formato \(fmt.rawValue) no disponible en este lente"
                }
                return
            }
            let processor = PhotoCaptureProcessor(look: look,
                willCapture: { [weak self] in
                    DispatchQueue.main.async {
                        self?.flashScreen = true
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self?.flashScreen = false }
                    }
                },
                completion: { [weak self] result in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.isCapturing = false
                        switch result {
                        case .success(let output):
                            self.lastThumbnail = output.thumbnail ?? self.lastThumbnail
                            self.lastPhotoData = output.editableData ?? self.lastPhotoData
                            self.message = output.savedCount > 1 ? "\(output.savedCount) fotos guardadas" : nil
                        case .failure(let error):
                            self.message = error.localizedDescription
                        }
                    }
                    self?.sessionQueue.async { self?.processors[settings.uniqueID] = nil }
                })
            self.processors[settings.uniqueID] = processor
            self.photoOutput.capturePhoto(with: settings, delegate: processor)
        }
    }

    private func processedFormat() -> [String: Any] {
        let codec: AVVideoCodecType = photoOutput.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
        return [AVVideoCodecKey: codec]
    }

    private func makeSettings(format: CaptureFormat, flash: AVCaptureDevice.FlashMode, bracket: Bool,
                              manual: Bool, iso: Float, shutter: Double) -> AVCapturePhotoSettings? {
        let raws = photoOutput.availableRawPhotoPixelFormatTypes
        let settings: AVCapturePhotoSettings

        switch format {
        case .heif, .jpeg:
            let processed: [String: Any] = format == .jpeg ? [AVVideoCodecKey: AVVideoCodecType.jpeg] : processedFormat()
            let maxBracket = photoOutput.maxBracketedCapturePhotoCount
            if bracket && maxBracket >= 3 {
                let brackets: [AVCaptureBracketedStillImageSettings]
                if manual {
                    brackets = [0.25, 1, 4].map { f in
                        AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                            exposureDuration: CMTime(seconds: shutter * f, preferredTimescale: 1_000_000), iso: iso)
                    }
                } else {
                    brackets = [-2, 0, 2].map {
                        AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: $0)
                    }
                }
                settings = AVCapturePhotoBracketSettings(rawPixelFormatType: 0, processedFormat: processed,
                                                         bracketedSettings: brackets)
            } else {
                settings = AVCapturePhotoSettings(format: processed)
                settings.photoQualityPrioritization = .quality
                if photoOutput.supportedFlashModes.contains(flash) { settings.flashMode = flash }
            }
        case .raw, .rawHeif:
            guard let raw = raws.first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) else { return nil }
            settings = format == .raw
                ? AVCapturePhotoSettings(rawPixelFormatType: raw)
                : AVCapturePhotoSettings(rawPixelFormatType: raw, processedFormat: processedFormat())
            if photoOutput.supportedFlashModes.contains(flash) { settings.flashMode = flash }
        case .proRAW:
            guard let raw = raws.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) else { return nil }
            settings = AVCapturePhotoSettings(rawPixelFormatType: raw, processedFormat: processedFormat())
            if photoOutput.supportedFlashModes.contains(flash) { settings.flashMode = flash }
        }

        settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        if let previewType = settings.availablePreviewPhotoPixelFormatTypes.first {
            settings.previewPhotoFormat = [
                kCVPixelBufferPixelFormatTypeKey as String: previewType,
                kCVPixelBufferWidthKey as String: 320,
                kCVPixelBufferHeightKey as String: 320
            ]
        }
        return settings
    }

    // MARK: Video

    // MARK: Larga exposición

    func captureLongExposure() {
        guard longProgress == nil else { return }
        longProgress = 0
        let style = longStyle, duration = longDuration, look = self.look
        analyzer.queue.async {
            self.analyzer.longExposure.start(style: style, duration: duration, progress: { p in
                DispatchQueue.main.async { self.longProgress = p }
            }, completion: { image in
                DispatchQueue.main.async { self.longProgress = 1 }   // "procesando"
                guard let image else {
                    DispatchQueue.main.async { self.longProgress = nil; self.message = "No se pudo crear la larga exposición" }
                    return
                }
                let final = Self.styled(image, look: look)
                self.saveComposite(final, okMessage: "Larga exposición guardada") {
                    self.longProgress = nil
                }
            })
        }
    }

    // MARK: Doble cámara

    private func takeDualPhoto() {
        guard !isCapturing else { return }
        isCapturing = true
        flashScreen = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.flashScreen = false }
        dual.takePhoto { image in
            guard let image else {
                DispatchQueue.main.async { self.isCapturing = false; self.message = "No se pudo tomar la foto" }
                return
            }
            self.saveComposite(image, okMessage: nil) { self.isCapturing = false }
        }
    }

    private static func styled(_ image: UIImage, look: FilmLook) -> UIImage {
        guard look != .none, let cg = image.cgImage else { return image }
        let out = look.apply(CIImage(cgImage: cg))
        return ImageEngine.render(out, extent: out.extent) ?? image
    }

    private func saveComposite(_ image: UIImage, okMessage: String?, done: @escaping () -> Void) {
        PhotoLibrary.save(image: image, png: false) { ok in
            DispatchQueue.main.async {
                done()
                self.lastThumbnail = image
                self.lastPhotoData = image.jpegData(compressionQuality: 0.95)
                self.message = ok ? okMessage : "No se pudo guardar (revisa el permiso de Fotos)"
            }
        }
    }

    // MARK: Modos

    func setMode(_ newMode: CaptureMode) {
        guard newMode != mode, !isRecording, !dual.isRecording, longProgress == nil else { return }
        let old = mode
        mode = newMode
        if newMode == .dual {
            sessionQueue.async {
                if self.session.isRunning { self.session.stopRunning() }
                self.dual.start()
            }
            return
        }
        sessionQueue.async {
            if old == .dual { self.dual.stopAndWait() }
            self.session.beginConfiguration()
            if newMode == .video {
                if self.session.canAddOutput(self.movieOutput) { self.session.addOutput(self.movieOutput) }
                if self.audioInput == nil, AVCaptureDevice.authorizationStatus(for: .audio) != .denied,
                   let mic = AVCaptureDevice.default(for: .audio),
                   let input = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.audioInput = input
                }
            } else {
                if self.session.outputs.contains(self.movieOutput) { self.session.removeOutput(self.movieOutput) }
                if let a = self.audioInput { self.session.removeInput(a); self.audioInput = nil }
                if self.session.sessionPreset != .photo { self.session.sessionPreset = .photo }
            }
            self.session.commitConfiguration()
            if !self.session.isRunning { self.session.startRunning() }
            if newMode == .video { self.applyVideoFormat() } else if old == .video || old == .dual { self.afterDeviceChange() }
        }
    }

    func updateVideoFormat(resolution: VideoResolution? = nil, fps: Int? = nil, log: Bool? = nil) {
        if let resolution { videoResolution = resolution }
        if let fps { videoFPS = fps }
        if let log { appleLog = log }
        if mode == .video { sessionQueue.async { self.applyVideoFormat() } }
    }

    /// Elige el formato del sensor que cumple resolución + fps (+ Apple Log).
    private func applyVideoFormat() {
        guard let dev = device else { return }
        let width = videoResolution.width
        let fps = Double(videoFPS)
        let wantLog = appleLog
        let candidates = dev.formats.filter { f in
            let dims = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return dims.width == width
                && f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= fps && $0.minFrameRate <= fps }
                && (!wantLog || f.supportedColorSpaces.contains(.appleLog))
        }
        guard let chosen = candidates.first(where: { $0.isVideoHDRSupported == false || wantLog }) ?? candidates.first else {
            DispatchQueue.main.async { self.message = "\(self.videoResolution.rawValue) a \(self.videoFPS) fps no disponible" }
            return
        }
        do {
            try dev.lockForConfiguration()
            dev.activeFormat = chosen
            let frame = CMTime(value: 1, timescale: CMTimeScale(fps))
            dev.activeVideoMinFrameDuration = frame
            dev.activeVideoMaxFrameDuration = frame
            if wantLog, chosen.supportedColorSpaces.contains(.appleLog) {
                dev.activeColorSpace = .appleLog
            } else if chosen.supportedColorSpaces.contains(.sRGB) {
                dev.activeColorSpace = .sRGB
            }
            dev.unlockForConfiguration()
        } catch {
            DispatchQueue.main.async { self.message = "No se pudo aplicar el formato de video" }
        }
        if let conn = movieOutput.connection(with: .video), conn.isVideoStabilizationSupported {
            conn.preferredVideoStabilizationMode = .cinematicExtended
        }
        updateConnections()
    }

    private var recordTimer: Timer?

    func toggleRecording() {
        if isRecording {
            sessionQueue.async { self.movieOutput.stopRecording() }
            return
        }
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        sessionQueue.async {
            if let conn = self.movieOutput.connection(with: .video), conn.isVideoRotationAngleSupported(angle) {
                conn.videoRotationAngle = angle
            }
            if self.movieOutput.availableVideoCodecTypes.contains(.hevc),
               let conn = self.movieOutput.connection(with: .video) {
                self.movieOutput.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: conn)
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
        }
    }

    // MARK: Asistente IA

    /// Aplica una recomendación de Claude a los controles reales.
    func apply(advice: SceneAdvice) {
        setManualExposure(iso: Float(advice.iso), shutter: advice.shutter_seconds)
        setBias(Float(advice.exposure_bias))
        setWhiteBalance(temperature: Float(advice.white_balance_kelvin), tint: 0)
        if let f = CaptureFormat(rawValue: advice.recommended_format),
           f != .proRAW || supportsProRAW { format = f }
    }
}

// MARK: - Grabación

extension CameraService: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.isRecording = true
            self.recordingSeconds = 0
            self.recordTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in self.recordingSeconds += 1 }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.isRecording = false
            self.recordTimer?.invalidate()
        }
        PhotoLibrary.saveVideo(at: outputFileURL) { ok in
            DispatchQueue.main.async { self.message = ok ? "Video guardado" : "No se pudo guardar el video" }
            try? FileManager.default.removeItem(at: outputFileURL)
        }
    }
}
