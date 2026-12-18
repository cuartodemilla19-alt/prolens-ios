import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Zona que puede contener datos personales (coordenadas normalizadas, origen arriba-izq.).
struct SensitiveRegion: Identifiable, Equatable {
    enum Kind: Equatable {
        case text(String)
        case face
        case code
        case manual
    }
    let id = UUID()
    var rect: CGRect
    var kind: Kind
    var hidden: Bool

    var isNumber: Bool {
        guard case .text(let s) = kind else { return false }
        return s.filter(\.isNumber).count >= 3 || s.contains("<<")
    }
    var isText: Bool { if case .text = kind { return true } else { return false } }
    var isFace: Bool { kind == .face }
    /// Códigos de barras/QR y la zona legible por máquina de pasaportes (líneas con «<<»).
    var isCode: Bool {
        if kind == .code { return true }
        if case .text(let s) = kind { return s.contains("<<") }
        return false
    }
}

enum RedactStyle: String, CaseIterable, Identifiable {
    case black = "Tapar", pixel = "Pixelar", blur = "Difuminar"
    var id: String { rawValue }
}

extension ImageEngine {

    /// Busca texto, caras y códigos con Vision, sin conexión.
    static func detectSensitive(in image: UIImage) -> [SensitiveRegion] {
        guard let cg = image.cgImage else { return [] }
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.recognitionLanguages = ["es-ES", "en-US"]
        text.usesLanguageCorrection = false
        let faces = VNDetectFaceRectanglesRequest()
        let codes = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([text, faces, codes])

        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height) }
        var out: [SensitiveRegion] = []
        for o in text.results ?? [] {
            let s = o.topCandidates(1).first?.string ?? ""
            out.append(SensitiveRegion(rect: flip(o.boundingBox), kind: .text(s), hidden: false))
        }
        for f in faces.results ?? [] {
            let r = flip(f.boundingBox)
            out.append(SensitiveRegion(rect: r.insetBy(dx: -r.width * 0.15, dy: -r.height * 0.2), kind: .face, hidden: false))
        }
        for c in codes.results ?? [] {
            out.append(SensitiveRegion(rect: flip(c.boundingBox), kind: .code, hidden: false))
        }
        return out
    }

    /// Dibuja una copia nueva (sin metadatos de ubicación ni de cámara) con las zonas ocultas y marca de agua.
    static func redact(_ image: UIImage, regions: [CGRect], style: RedactStyle,
                       watermark: String?, watermarkOpacity: Double) -> UIImage {
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let full = CGRect(origin: .zero, size: size)
        let longEdge = max(size.width, size.height)

        var processed: UIImage?
        if style != .black, !regions.isEmpty, let cg = image.cgImage {
            let input = CIImage(cgImage: cg)
            let out: CIImage
            if style == .pixel {
                let f = CIFilter.pixellate(); f.inputImage = input.clampedToExtent()
                f.scale = Float(longEdge / 45); f.center = .zero
                out = (f.outputImage ?? input).cropped(to: input.extent)
            } else {
                out = input.clampedToExtent().applyingGaussianBlur(sigma: longEdge / 50).cropped(to: input.extent)
            }
            if let r = context.createCGImage(out, from: input.extent) { processed = UIImage(cgImage: r) }
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            image.draw(in: full)
            let pad = longEdge * 0.004
            for r in regions {
                let px = CGRect(x: r.minX * size.width, y: r.minY * size.height,
                                width: r.width * size.width, height: r.height * size.height).insetBy(dx: -pad, dy: -pad)
                if let processed {
                    ctx.cgContext.saveGState()
                    UIBezierPath(roundedRect: px, cornerRadius: min(px.width, px.height) * 0.12).addClip()
                    processed.draw(in: full)
                    ctx.cgContext.restoreGState()
                } else {
                    UIColor.black.setFill()
                    UIBezierPath(roundedRect: px, cornerRadius: min(px.width, px.height) * 0.12).fill()
                }
            }
            if let watermark, !watermark.trimmingCharacters(in: .whitespaces).isEmpty {
                drawWatermark(watermark, in: ctx.cgContext, size: size, opacity: watermarkOpacity)
            }
        }
    }

    private static func drawWatermark(_ text: String, in c: CGContext, size: CGSize, opacity: Double) {
        let fs = max(size.width, size.height) / 24
        let op = CGFloat(opacity)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fs, weight: .heavy),
            .foregroundColor: UIColor.white.withAlphaComponent(op),
            .strokeColor: UIColor.black.withAlphaComponent(op * 0.7),
            .strokeWidth: -2.5
        ]
        let str = NSString(string: text.uppercased())
        let ts = str.size(withAttributes: attrs)
        let diag = hypot(size.width, size.height)
        c.saveGState()
        c.translateBy(x: size.width / 2, y: size.height / 2)
        c.rotate(by: -.pi / 6)
        var y = -diag / 2
        var row = 0
        while y < diag / 2 {
            var x = -diag / 2 - (row % 2 == 0 ? 0 : ts.width / 2)
            while x < diag / 2 {
                str.draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
                x += ts.width + fs * 1.5
            }
            y += ts.height * 2.8
            row += 1
        }
        c.restoreGState()
    }
}
