import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Motor de edición en el dispositivo: Core Image (ajustes), Vision (segmentar sujetos)
/// e Inpainter (rellenar zonas borradas). Claude decide QUÉ hacer; esto lo ejecuta.
enum ImageEngine {
    static let context = CIContext(options: [.cacheIntermediates: false])

    /// Redibuja la imagen con orientación .up y tamaño máximo, para trabajar en píxeles sin sorpresas.
    static func normalize(_ image: UIImage, maxEdge: CGFloat = 4032) -> UIImage {
        let px = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let s = min(1, maxEdge / max(px.width, px.height))
        let size = CGSize(width: (px.width * s).rounded(), height: (px.height * s).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func render(_ ci: CIImage, extent: CGRect) -> UIImage? {
        guard let cg = context.createCGImage(ci, from: extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: Ajustes de color/tono

    static func apply(_ a: EditAdjustments, to image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let input = CIImage(cgImage: cg)
        var img = input

        if a.exposure != 0 {
            let f = CIFilter.exposureAdjust(); f.inputImage = img; f.ev = Float(a.exposure); img = f.outputImage ?? img
        }
        if a.highlights != 0 || a.shadows != 0 {
            let f = CIFilter.highlightShadowAdjust(); f.inputImage = img
            f.highlightAmount = Float(1 + a.highlights)     // 1 = sin cambio, menor = recupera
            f.shadowAmount = Float(a.shadows)
            img = f.outputImage ?? img
        }
        if a.temperature != 0 || a.tint != 0 {
            let f = CIFilter.temperatureAndTint(); f.inputImage = img
            // Subir el neutral de origen "calienta" la imagen; el tinte desplaza verde ↔ magenta.
            f.neutral = CIVector(x: 6500 + a.temperature * 25, y: a.tint)
            f.targetNeutral = CIVector(x: 6500, y: 0)
            img = f.outputImage ?? img
        }
        if a.contrast != 1 || a.saturation != 1 {
            let f = CIFilter.colorControls(); f.inputImage = img
            f.contrast = Float(a.contrast); f.saturation = Float(a.saturation); f.brightness = 0
            img = f.outputImage ?? img
        }
        if a.vibrance != 0 {
            let f = CIFilter.vibrance(); f.inputImage = img; f.amount = Float(a.vibrance); img = f.outputImage ?? img
        }
        if a.sharpness > 0 {
            let f = CIFilter.sharpenLuminance(); f.inputImage = img; f.sharpness = Float(a.sharpness); f.radius = 1.5
            img = f.outputImage ?? img
        }
        if a.vignette > 0 {
            let f = CIFilter.vignette(); f.inputImage = img; f.intensity = Float(a.vignette)
            f.radius = 1.4
            img = f.outputImage ?? img
        }
        if a.grain > 0 {
            let noise = CIFilter.randomGenerator().outputImage!
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a.grain) * 0.12),
                    "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                .cropped(to: input.extent)
            img = noise.composited(over: img)
        }
        return render(img.cropped(to: input.extent), extent: input.extent) ?? image
    }

    // MARK: Segmentación con Vision

    struct Subjects {
        let observation: VNInstanceMaskObservation
        let handler: VNImageRequestHandler
        let labelBoxes: [Int: CGRect]          // cajas por instancia en coordenadas normalizadas (origen arriba-izq.)
    }

    static func subjects(in image: UIImage) throws -> Subjects? {
        guard let cg = image.cgImage else { return nil }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let obs = request.results?.first else { return nil }
        return Subjects(observation: obs, handler: handler, labelBoxes: boxes(of: obs.instanceMask))
    }

    /// Recorre la máscara de etiquetas (baja resolución) para obtener la caja de cada instancia.
    private static func boxes(of mask: CVPixelBuffer) -> [Int: CGRect] {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return [:] }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
        let row = CVPixelBufferGetBytesPerRow(mask)
        var minX = [Int: Int](), minY = [Int: Int](), maxX = [Int: Int](), maxY = [Int: Int]()
        for y in 0..<h {
            let p = base.advanced(by: y * row).assumingMemoryBound(to: UInt8.self)
            for x in 0..<w {
                let l = Int(p[x]); if l == 0 { continue }
                minX[l] = min(minX[l] ?? x, x); maxX[l] = max(maxX[l] ?? x, x)
                minY[l] = min(minY[l] ?? y, y); maxY[l] = max(maxY[l] ?? y, y)
            }
        }
        var out: [Int: CGRect] = [:]
        for (l, x0) in minX {
            out[l] = CGRect(x: CGFloat(x0) / CGFloat(w), y: CGFloat(minY[l]!) / CGFloat(h),
                            width: CGFloat(maxX[l]! - x0 + 1) / CGFloat(w), height: CGFloat(maxY[l]! - minY[l]! + 1) / CGFloat(h))
        }
        return out
    }

    /// Etiqueta de la instancia bajo un punto normalizado (origen arriba-izq.); 0 = fondo.
    static func label(at p: CGPoint, in s: Subjects) -> Int {
        let mask = s.observation.instanceMask
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return 0 }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
        let x = min(max(Int(p.x * CGFloat(w)), 0), w - 1), y = min(max(Int(p.y * CGFloat(h)), 0), h - 1)
        return Int(base.advanced(by: y * CVPixelBufferGetBytesPerRow(mask)).assumingMemoryBound(to: UInt8.self)[x])
    }

    /// Máscara a resolución completa (blanco = instancias seleccionadas).
    static func mask(for labels: IndexSet, in s: Subjects) -> CIImage? {
        guard let buf = try? s.observation.generateScaledMaskForImage(forInstances: labels, from: s.handler) else { return nil }
        return CIImage(cvPixelBuffer: buf)
    }

    // MARK: Fondo

    enum Background {
        case transparent
        case blur(Double)
        case color(UIColor)
        case gradient([UIColor])
        case image(UIImage)
    }

    static func replaceBackground(of image: UIImage, with bg: Background, subjects s: Subjects) -> UIImage? {
        guard let cg = image.cgImage, let mask = mask(for: s.observation.allInstances, in: s) else { return nil }
        let input = CIImage(cgImage: cg)
        let extent = input.extent
        let background: CIImage
        switch bg {
        case .transparent:
            background = CIImage(color: .clear).cropped(to: extent)
        case .blur(let r):
            background = input.clampedToExtent().applyingGaussianBlur(sigma: r * extent.width / 1500).cropped(to: extent)
        case .color(let c):
            background = CIImage(color: CIColor(color: c)).cropped(to: extent)
        case .gradient(let colors):
            let f = CIFilter.smoothLinearGradient()
            f.point0 = CGPoint(x: extent.midX, y: extent.maxY)
            f.point1 = CGPoint(x: extent.midX, y: extent.minY)
            f.color0 = CIColor(color: colors.first ?? .systemBlue)
            f.color1 = CIColor(color: colors.last ?? .systemPurple)
            var g = f.outputImage!.cropped(to: extent)
            if colors.count >= 3 {
                let r = CIFilter.radialGradient()
                r.center = CGPoint(x: extent.midX, y: extent.midY)
                r.radius0 = 0; r.radius1 = Float(max(extent.width, extent.height) * 0.6)
                r.color0 = CIColor(color: colors[1].withAlphaComponent(0.7)); r.color1 = CIColor(color: .clear)
                g = r.outputImage!.cropped(to: extent).composited(over: g)
            }
            background = g
        case .image(let other):
            guard let ocg = normalize(other).cgImage else { return nil }
            let o = CIImage(cgImage: ocg)
            let scale = max(extent.width / o.extent.width, extent.height / o.extent.height)
            let scaled = o.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let dx = (extent.width - scaled.extent.width) / 2, dy = (extent.height - scaled.extent.height) / 2
            background = scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: extent)
        }
        let f = CIFilter.blendWithMask()
        f.inputImage = input
        f.backgroundImage = background
        f.maskImage = mask
        guard let out = f.outputImage, let rendered = context.createCGImage(out, from: extent, format: .RGBA8,
                                                                            colorSpace: CGColorSpaceCreateDeviceRGB()) else { return nil }
        return UIImage(cgImage: rendered)
    }

    // MARK: Máscaras para borrar

    /// Convierte cajas (píxeles, origen arriba-izq.) en una máscara; si una caja coincide con un sujeto
    /// detectado por Vision usa su silueta exacta en vez del rectángulo.
    static func removalMask(boxes: [CGRect], imageSize: CGSize, subjects s: Subjects?) -> CGImage? {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        var exactLabels = IndexSet()
        var rectBoxes: [CGRect] = []
        for box in boxes {
            let norm = CGRect(x: box.minX / imageSize.width, y: box.minY / imageSize.height,
                              width: box.width / imageSize.width, height: box.height / imageSize.height)
            let match = s?.labelBoxes.first { _, r in iou(r, norm) > 0.45 }
            if let match { exactLabels.insert(match.key) } else { rectBoxes.append(box) }
        }
        var exact: CGImage?
        if let s, !exactLabels.isEmpty, let m = mask(for: exactLabels, in: s) {
            exact = context.createCGImage(m, from: m.extent)
        }
        let img = UIGraphicsImageRenderer(size: imageSize, format: format).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: imageSize))
            if let exact {
                // Las máscaras de Vision son escala de grises; las pintamos en blanco sobre negro.
                ctx.cgContext.saveGState()
                ctx.cgContext.translateBy(x: 0, y: imageSize.height); ctx.cgContext.scaleBy(x: 1, y: -1)
                ctx.cgContext.setBlendMode(.lighten)
                ctx.cgContext.draw(exact, in: CGRect(origin: .zero, size: imageSize))
                ctx.cgContext.restoreGState()
            }
            UIColor.white.setFill()
            for b in rectBoxes {
                UIBezierPath(roundedRect: b.insetBy(dx: -b.width * 0.06, dy: -b.height * 0.06),
                             cornerRadius: min(b.width, b.height) * 0.2).fill()
            }
        }
        return img.cgImage
    }

    /// Trazos del pincel (normalizados 0…1) a máscara.
    static func brushMask(strokes: [[CGPoint]], width: CGFloat, imageSize: CGSize) -> CGImage? {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: imageSize, format: format).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: imageSize))
            let c = ctx.cgContext
            c.setStrokeColor(UIColor.white.cgColor)
            c.setLineWidth(width * imageSize.width)
            c.setLineCap(.round); c.setLineJoin(.round)
            for s in strokes where !s.isEmpty {
                c.beginPath()
                c.move(to: CGPoint(x: s[0].x * imageSize.width, y: s[0].y * imageSize.height))
                for p in s.dropFirst() { c.addLine(to: CGPoint(x: p.x * imageSize.width, y: p.y * imageSize.height)) }
                if s.count == 1 { c.addLine(to: CGPoint(x: s[0].x * imageSize.width + 0.1, y: s[0].y * imageSize.height)) }
                c.strokePath()
            }
        }.cgImage
    }

    private static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull else { return 0 }
        let inter = i.width * i.height
        return inter / (a.width * a.height + b.width * b.height - inter)
    }
}

extension UIColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt64(s, radix: 16) else { return nil }
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
