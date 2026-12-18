import Accelerate
import CoreImage
import UIKit
import Vision

enum LongExposureStyle: String, CaseIterable, Identifiable {
    case silk = "Agua sedosa"
    case trails = "Estelas de luz"
    case crowd = "Quitar gente"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .silk: return "water.waves"
        case .trails: return "car.rear.waves.up"
        case .crowd: return "person.2.slash"
        }
    }
    var hint: String {
        switch self {
        case .silk: return "Cascadas, ríos y mar con aspecto de seda"
        case .trails: return "Luces de autos y ciudad de noche"
        case .crowd: return "Borra a la gente que pasa por delante"
        }
    }
}

/// Larga exposición computacional (como Spectre): combina muchos fotogramas del visor.
/// Cada fotograma se alinea con el primero (Vision) para compensar el pulso.
final class LongExposureEngine {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var style: LongExposureStyle = .silk
    private var duration: Double = 3
    private var startTime: CFAbsoluteTime = 0
    private var accum: [Float] = []
    private var stored: [[UInt8]] = []
    private var frames = 0
    private var w = 0, h = 0
    private var reference: CGImage?
    private var referenceExtent: CGRect = .zero
    private var busy = false
    private var lastStoreTime: CFAbsoluteTime = 0
    private var progress: ((Double) -> Void)?
    private var completion: ((UIImage?) -> Void)?
    private(set) var isRunning = false

    func start(style: LongExposureStyle, duration: Double,
               progress: @escaping (Double) -> Void, completion: @escaping (UIImage?) -> Void) {
        self.style = style
        self.duration = duration
        self.progress = progress
        self.completion = completion
        accum = []; stored = []; frames = 0; reference = nil
        startTime = CFAbsoluteTimeGetCurrent()
        isRunning = true
    }

    /// Se llama desde la cola del analizador con cada fotograma.
    func add(_ frame: CIImage) {
        guard isRunning, !busy else { return }
        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        if elapsed >= duration {
            isRunning = false
            finish()
            return
        }
        busy = true
        defer { busy = false }
        progress?(elapsed / duration)

        // Tamaño de trabajo: máx. 2048 px.
        let scale = min(1, 2048 / max(frame.extent.width, frame.extent.height))
        var img = frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))

        if reference == nil {
            referenceExtent = img.extent
            w = Int(img.extent.width); h = Int(img.extent.height)
            reference = small(img)
            accum = [Float](repeating: 0, count: w * h * 4)
        } else if let ref = reference, let cur = small(img) {
            // Alinear con el primer fotograma (traslación).
            let req = VNTranslationalImageRegistrationRequest(targetedCGImage: cur)
            try? VNImageRequestHandler(cgImage: ref).perform([req])
            if let t = (req.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform {
                let k = referenceExtent.width / CGFloat(ref.width)
                img = img.clampedToExtent()
                    .transformed(by: CGAffineTransform(translationX: t.tx * k, y: t.ty * k))
                    .cropped(to: referenceExtent)
            }
        }

        guard let pixels = bytes(img) else { return }
        frames += 1

        switch style {
        case .silk, .trails:
            var f = [Float](repeating: 0, count: pixels.count)
            vDSP.convertElements(of: pixels, to: &f)
            if style == .silk {
                vDSP.add(accum, f, result: &accum)
            } else {
                // Estelas: mezcla 70% "aclarar" (máximo) + 30% promedio para que no se vea ruidoso.
                if frames == 1 { accum = f } else { vDSP.maximum(accum, f, result: &accum) }
                if avg.isEmpty { avg = [Float](repeating: 0, count: f.count) }
                vDSP.add(avg, f, result: &avg)
            }
        case .crowd:
            let now = CFAbsoluteTimeGetCurrent()
            if stored.count < 11, now - lastStoreTime > duration / 11 {
                stored.append(pixels); lastStoreTime = now
            }
        }
    }
    private var avg: [Float] = []

    private func finish() {
        let style = self.style, frames = max(self.frames, 1), w = self.w, h = self.h
        var accum = self.accum, avg = self.avg, stored = self.stored
        let completion = self.completion
        self.accum = []; self.avg = []; self.stored = []
        DispatchQueue.global(qos: .userInitiated).async {
            var out = [UInt8](repeating: 255, count: w * h * 4)
            switch style {
            case .silk:
                vDSP.divide(accum, Float(frames), result: &accum)
                vDSP.convertElements(of: vDSP.clip(accum, to: 0...255), to: &out, rounding: .towardNearestInteger)
            case .trails:
                vDSP.divide(avg, Float(frames), result: &avg)
                let mixed = vDSP.add(multiplication: (accum, 0.7), multiplication: (avg, 0.3))
                vDSP.convertElements(of: vDSP.clip(mixed, to: 0...255), to: &out, rounding: .towardNearestInteger)
            case .crowd:
                if stored.isEmpty { completion?(nil); return }
                let n = stored.count
                var vals = [UInt8](repeating: 0, count: n)
                for i in 0..<(w * h * 4) where i % 4 != 3 {
                    for k in 0..<n { vals[k] = stored[k][i] }
                    vals.sort()
                    out[i] = vals[n / 2]
                }
            }
            for i in stride(from: 3, to: out.count, by: 4) { out[i] = 255 }
            completion?(Self.image(out, w, h))
        }
    }

    private func small(_ img: CIImage) -> CGImage? {
        let s = 480 / max(img.extent.width, img.extent.height)
        let sm = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        return context.createCGImage(sm, from: sm.extent)
    }

    private func bytes(_ img: CIImage) -> [UInt8]? {
        guard let cg = context.createCGImage(img, from: referenceExtent) else { return nil }
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? data : nil
    }

    private static func image(_ rgba: [UInt8], _ w: Int, _ h: Int) -> UIImage? {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}
