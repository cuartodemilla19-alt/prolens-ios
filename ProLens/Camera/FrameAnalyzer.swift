import AVFoundation
import CoreImage
import UIKit

struct Histogram {
    var luma = [Float](repeating: 0, count: 64)
    var red = [Float](repeating: 0, count: 64)
    var green = [Float](repeating: 0, count: 64)
    var blue = [Float](repeating: 0, count: 64)
    var clippedHighlights: Float = 0
    var clippedShadows: Float = 0
}

/// Analiza los fotogramas del visor ~10 veces por segundo:
/// histograma RGB/luma, focus peaking, cebra de altas luces y capturas para Claude.
final class FrameAnalyzer: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "prolens.analyzer", qos: .userInitiated)
    let longExposure = LongExposureEngine()

    @Published var histogram = Histogram()
    @Published var overlay: CGImage?

    private let lock = NSLock()
    private var _histogramOn = true, _peakingOn = false, _zebraOn = false
    private var pendingSnapshot: ((UIImage?) -> Void)?
    private var lastTime = CFAbsoluteTimeGetCurrent()
    private let context = CIContext(options: [.useSoftwareRenderer: false])
    private let workWidth = 240

    func setOptions(histogram: Bool, peaking: Bool, zebra: Bool) {
        lock.lock(); _histogramOn = histogram; _peakingOn = peaking; _zebraOn = zebra; lock.unlock()
        if !peaking && !zebra { DispatchQueue.main.async { self.overlay = nil } }
    }

    /// Devuelve el siguiente fotograma del visor (máx. 1568 px) para enviarlo a Claude.
    func snapshot() async -> UIImage? {
        await withCheckedContinuation { cont in
            lock.lock()
            pendingSnapshot = { cont.resume(returning: $0) }
            lock.unlock()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)

        // Visor con estilo de película en vivo.
        if PreviewSink.shared.look != .none { PreviewSink.shared.push(image) }
        // Larga exposición en curso.
        if longExposure.isRunning { longExposure.add(image) }

        lock.lock()
        let snap = pendingSnapshot
        pendingSnapshot = nil
        let (histOn, peakOn, zebraOn) = (_histogramOn, _peakingOn, _zebraOn)
        lock.unlock()

        if let snap {
            let scale = min(1, 1568 / max(image.extent.width, image.extent.height))
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            snap(context.createCGImage(scaled, from: scaled.extent).map { UIImage(cgImage: $0) })
        }

        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastTime > 0.1, histOn || peakOn || zebraOn else { return }
        lastTime = now

        let scale = CGFloat(workWidth) / image.extent.width
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let w = workWidth
        let h = Int(small.extent.height.rounded())
        guard h > 2 else { return }
        guard let cg = context.createCGImage(small, from: small.extent) else { return }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        // Dibujar en un CGBitmapContext deja la fila superior de la imagen primero en memoria.
        pixels.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }

        var hist = Histogram()
        var luma = [Float](repeating: 0, count: w * h)
        var clipHi = 0, clipLo = 0
        for i in 0..<(w * h) {
            let r = pixels[i * 4], g = pixels[i * 4 + 1], b = pixels[i * 4 + 2]
            let y = 0.2126 * Float(r) + 0.7152 * Float(g) + 0.0722 * Float(b)
            luma[i] = y
            if histOn {
                hist.red[Int(r) >> 2] += 1
                hist.green[Int(g) >> 2] += 1
                hist.blue[Int(b) >> 2] += 1
                hist.luma[min(63, Int(y) >> 2)] += 1
            }
            if y > 250 { clipHi += 1 } else if y < 4 { clipLo += 1 }
        }
        if histOn {
            let maxV = max(hist.luma.max() ?? 1, hist.red.max() ?? 1, hist.green.max() ?? 1, hist.blue.max() ?? 1, 1)
            hist.luma = hist.luma.map { $0 / maxV }
            hist.red = hist.red.map { $0 / maxV }
            hist.green = hist.green.map { $0 / maxV }
            hist.blue = hist.blue.map { $0 / maxV }
            hist.clippedHighlights = Float(clipHi) / Float(w * h)
            hist.clippedShadows = Float(clipLo) / Float(w * h)
        }

        var overlayImage: CGImage?
        if peakOn || zebraOn {
            var out = [UInt8](repeating: 0, count: w * h * 4)
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    let i = y * w + x
                    let o = i * 4
                    if zebraOn && luma[i] > 245 && ((x + y) / 4) % 2 == 0 {
                        out[o] = 255; out[o + 1] = 255; out[o + 2] = 255; out[o + 3] = 200
                        continue
                    }
                    if peakOn {
                        let gx = -luma[i - w - 1] - 2 * luma[i - 1] - luma[i + w - 1]
                                 + luma[i - w + 1] + 2 * luma[i + 1] + luma[i + w + 1]
                        let gy = -luma[i - w - 1] - 2 * luma[i - w] - luma[i - w + 1]
                                 + luma[i + w - 1] + 2 * luma[i + w] + luma[i + w + 1]
                        if gx * gx + gy * gy > 140 * 140 {
                            out[o] = 255; out[o + 1] = 40; out[o + 2] = 60; out[o + 3] = 255
                        }
                    }
                }
            }
            let provider = CGDataProvider(data: Data(out) as CFData)!
            overlayImage = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }

        DispatchQueue.main.async {
            if histOn { self.histogram = hist }
            self.overlay = overlayImage
        }
    }
}
