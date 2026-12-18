import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Doble cámara: trasera y frontal grabando a la vez (AVCaptureMultiCamSession).
/// La cámara secundaria va en un recuadro con esquinas redondeadas que se puede mover.
/// Requiere iPhone XS / XR o posterior.
final class DualCameraService: NSObject, ObservableObject,
                               AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {

    static var isSupported: Bool { AVCaptureMultiCamSession.isMultiCamSupported }

    @Published var isRecording = false
    @Published var recordingSeconds = 0
    @Published var frontIsMain = false
    @Published var message: String?

    /// Centro del recuadro en coordenadas normalizadas (origen arriba-izquierda).
    var pipCenter = CGPoint(x: 0.78, y: 0.2)

    private let session = AVCaptureMultiCamSession()
    private let queue = DispatchQueue(label: "prolens.dual", qos: .userInitiated)
    private let backOutput = AVCaptureVideoDataOutput()
    private let frontOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var configured = false
    private var latestFront: CIImage?
    private var latestBack: CIImage?
    private let ciContext = CIContext(options: [.cacheIntermediates: false])

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var wantsRecording = false
    private var sessionStarted = false
    private var outputURL: URL?
    private var timer: Timer?
    private var pendingPhoto: ((UIImage?) -> Void)?

    // MARK: Ciclo de vida

    func start() {
        queue.async {
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async {
            if self.wantsRecording { self.finishRecording() }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    /// Detiene la sesión y espera (para poder encender la cámara normal justo después).
    func stopAndWait() {
        queue.sync {
            if self.wantsRecording { self.finishRecording() }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configure() {
        guard Self.isSupported else {
            DispatchQueue.main.async { self.message = "Tu iPhone no permite usar las dos cámaras a la vez" }
            return
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard connect(position: .back, output: backOutput),
              connect(position: .front, output: frontOutput) else {
            DispatchQueue.main.async { self.message = "No se pudo activar la doble cámara" }
            return
        }

        if let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micInput) {
            session.addInputWithNoConnections(micInput)
            if session.canAddOutput(audioOutput) {
                session.addOutputWithNoConnections(audioOutput)
                audioOutput.setSampleBufferDelegate(self, queue: queue)
                if let port = micInput.ports(for: .audio, sourceDeviceType: mic.deviceType, sourceDevicePosition: .back).first
                    ?? micInput.ports.first(where: { $0.mediaType == .audio }) {
                    let conn = AVCaptureConnection(inputPorts: [port], output: audioOutput)
                    if session.canAddConnection(conn) { session.addConnection(conn) }
                }
            }
        }
        configured = true
    }

    private func connect(position: AVCaptureDevice.Position, output: AVCaptureVideoDataOutput) -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.addInputWithNoConnections(input)

        // Formato compatible con multicámara, 1080p o menos para no exceder el límite de hardware.
        if let fmt = device.formats.filter({ f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return f.isMultiCamSupported && d.width <= 1920 && d.height <= 1440
        }).max(by: {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
        }), (try? device.lockForConfiguration()) != nil {
            device.activeFormat = fmt
            device.unlockForConfiguration()
        }

        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return false }
        session.addOutputWithNoConnections(output)

        guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: position).first else { return false }
        let conn = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(conn) else { return false }
        session.addConnection(conn)
        if conn.isVideoRotationAngleSupported(90) { conn.videoRotationAngle = 90 }
        if position == .front, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }
        return true
    }

    // MARK: Composición

    private func compose(main: CIImage, pip: CIImage?) -> CIImage {
        let ext = main.extent
        guard let pip else { return main }
        let w = ext.width * 0.32
        let s = w / pip.extent.width
        let h = pip.extent.height * s
        let cx = ext.minX + min(max(pipCenter.x, 0.18), 0.82) * ext.width
        let cy = ext.maxY - min(max(pipCenter.y, 0.12), 0.88) * ext.height
        let rect = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)

        let scaled = pip.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let placed = scaled.transformed(by: CGAffineTransform(translationX: rect.minX - scaled.extent.minX,
                                                              y: rect.minY - scaled.extent.minY))
        let radius = Float(w * 0.12)
        let border = CIFilter.roundedRectangleGenerator()
        border.extent = rect.insetBy(dx: -6, dy: -6); border.radius = radius + 6; border.color = CIColor.white
        let maskGen = CIFilter.roundedRectangleGenerator()
        maskGen.extent = rect; maskGen.radius = radius; maskGen.color = CIColor.white

        var out = main
        if let b = border.outputImage { out = b.composited(over: out) }
        if let m = maskGen.outputImage {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = placed; blend.backgroundImage = out; blend.maskImage = m
            out = blend.outputImage ?? out
        }
        return out.cropped(to: ext)
    }

    // MARK: Fotogramas

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            if sessionStarted, let a = audioInput, a.isReadyForMoreMediaData { a.append(sampleBuffer) }
            return
        }
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pb)
        let isFront = output === frontOutput
        if isFront { latestFront = image } else { latestBack = image }

        // El ritmo lo marca la cámara principal.
        let mainIsFront = frontIsMainSnapshot
        guard isFront == mainIsFront else { return }
        let pip = mainIsFront ? latestBack : latestFront
        let frame = compose(main: image, pip: pip)

        PreviewSink.shared.push(frame)

        if let done = pendingPhoto {
            pendingPhoto = nil
            let styled = PreviewSink.shared.look.apply(frame)
            done(ciContext.createCGImage(styled, from: styled.extent).map { UIImage(cgImage: $0) })
        }

        if wantsRecording {
            appendVideo(frame, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        }
    }

    private var frontIsMainSnapshot = false
    func setFrontIsMain(_ v: Bool) {
        frontIsMain = v
        queue.async { self.frontIsMainSnapshot = v }
    }

    // MARK: Foto

    func takePhoto(completion: @escaping (UIImage?) -> Void) {
        queue.async { self.pendingPhoto = completion }
    }

    // MARK: Video

    func toggleRecording() {
        queue.async {
            if self.wantsRecording { self.finishRecording() } else { self.wantsRecording = true }
        }
    }

    private func appendVideo(_ frame: CIImage, time: CMTime) {
        if writer == nil { startWriter(size: frame.extent.size) }
        guard let writer, let videoInput, let adaptor else { return }
        if !sessionStarted {
            writer.startWriting()
            writer.startSession(atSourceTime: time)
            sessionStarted = true
            DispatchQueue.main.async {
                self.isRecording = true
                self.recordingSeconds = 0
                self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in self.recordingSeconds += 1 }
            }
        }
        guard videoInput.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return }
        let styled = PreviewSink.shared.look.apply(frame)
        let placed = styled.transformed(by: CGAffineTransform(translationX: -styled.extent.minX, y: -styled.extent.minY))
        ciContext.render(placed, to: out)
        adaptor.append(out, withPresentationTime: time)
    }

    private func startWriter(size: CGSize) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        let width = Int(size.width) / 2 * 2, height = Int(size.height) / 2 * 2
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        vIn.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        if w.canAdd(vIn) { w.add(vIn) }
        let settings = audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        aIn.expectsMediaDataInRealTime = true
        if settings != nil, w.canAdd(aIn) { w.add(aIn); audioInput = aIn }
        writer = w; videoInput = vIn; self.adaptor = adaptor; outputURL = url
    }

    private func finishRecording() {
        wantsRecording = false
        guard let writer, sessionStarted else { resetWriter(); return }
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        let url = outputURL
        writer.finishWriting {
            if let url {
                PhotoLibrary.saveVideo(at: url) { ok in
                    DispatchQueue.main.async { self.message = ok ? "Video doble guardado" : "No se pudo guardar el video" }
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        resetWriter()
        DispatchQueue.main.async {
            self.isRecording = false
            self.timer?.invalidate()
        }
    }

    private func resetWriter() {
        writer = nil; videoInput = nil; audioInput = nil; adaptor = nil; sessionStarted = false; outputURL = nil
    }
}
