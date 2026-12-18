import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

enum DocFilter: String, CaseIterable, Identifiable {
    case enhanced = "Mejorado", gray = "Gris", bw = "B/N", original = "Original"
    var id: String { rawValue }
}

enum ObjectBackground: String, CaseIterable, Identifiable {
    case white = "Blanco", light = "Gris", black = "Negro", clear = "Sin fondo"
    var id: String { rawValue }
    var color: UIColor? {
        switch self {
        case .white: return .white
        case .light: return UIColor(white: 0.92, alpha: 1)
        case .black: return .black
        case .clear: return nil
        }
    }
}

extension ImageEngine {

    // MARK: Documentos

    /// Limpia una página escaneada: blanquea el papel, refuerza el texto.
    static func documentFilter(_ image: UIImage, _ filter: DocFilter) -> UIImage {
        guard filter != .original, let cg = image.cgImage else { return image }
        let input = CIImage(cgImage: cg)
        var img = input
        if let f = CIFilter(name: "CIDocumentEnhancer") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(1.0, forKey: "inputAmount")
            img = f.outputImage ?? img
        } else {
            let f = CIFilter.highlightShadowAdjust(); f.inputImage = img; f.shadowAmount = 0.6; f.highlightAmount = 1
            img = f.outputImage ?? img
        }
        switch filter {
        case .gray:
            let f = CIFilter.colorControls(); f.inputImage = img; f.saturation = 0; f.contrast = 1.15; f.brightness = 0.02
            img = f.outputImage ?? img
        case .bw:
            let f = CIFilter.colorControls(); f.inputImage = img; f.saturation = 0; f.contrast = 2.2; f.brightness = 0.12
            img = f.outputImage ?? img
            let s = CIFilter.sharpenLuminance(); s.inputImage = img; s.sharpness = 0.6
            img = s.outputImage ?? img
        default:
            break
        }
        guard let out = context.createCGImage(img.cropped(to: input.extent), from: input.extent) else { return image }
        return UIImage(cgImage: out)
    }

    /// PDF con una página por imagen (ancho tamaño carta).
    static func makePDF(_ pages: [UIImage]) -> URL? {
        guard !pages.isEmpty else { return nil }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH.mm"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Escaneo \(df.string(from: Date())).pdf")
        let first = pages[0].size
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 612 * first.height / max(first.width, 1))
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        do {
            try renderer.writePDF(to: url) { ctx in
                for p in pages {
                    let r = CGRect(x: 0, y: 0, width: 612, height: 612 * p.size.height / max(p.size.width, 1))
                    ctx.beginPage(withBounds: r, pageInfo: [:])
                    p.draw(in: r)
                }
            }
            return url
        } catch {
            return nil
        }
    }

    // MARK: Objetos

    /// Recorta los objetos detectados y los coloca sobre un fondo limpio con sombra suave, como un escaneo.
    static func objectScan(_ image: UIImage, subjects s: Subjects, background: ObjectBackground, shadow: Bool) -> UIImage? {
        guard let cg = image.cgImage, let mask = mask(for: s.observation.allInstances, in: s) else { return nil }
        let input = CIImage(cgImage: cg)
        let W = input.extent.width, H = input.extent.height

        // Caja que abarca todos los objetos (las cajas de Vision vienen con origen arriba-izq.).
        var box = CGRect.null
        for r in s.labelBoxes.values { box = box.union(r) }
        if box.isNull { box = CGRect(x: 0, y: 0, width: 1, height: 1) }
        let objRect = CGRect(x: box.minX * W, y: (1 - box.maxY) * H, width: box.width * W, height: box.height * H)
        let margin = max(objRect.width, objRect.height) * 0.1
        let canvas = objRect.insetBy(dx: -margin, dy: -margin).integral

        let blend = CIFilter.blendWithMask()
        blend.inputImage = input
        blend.backgroundImage = CIImage(color: .clear).cropped(to: input.extent)
        blend.maskImage = mask
        guard var cutout = blend.outputImage?.cropped(to: input.extent) else { return nil }
        let sharpen = CIFilter.sharpenLuminance(); sharpen.inputImage = cutout; sharpen.sharpness = 0.3
        cutout = sharpen.outputImage?.cropped(to: input.extent) ?? cutout

        var result = background.color.map { CIImage(color: CIColor(color: $0)).cropped(to: canvas) }
            ?? CIImage(color: .clear).cropped(to: canvas)
        if shadow && background != .clear {
            let size = max(objRect.width, objRect.height)
            let shadowImg = cutout
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: background == .black ? 0 : 0.35),
                    "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                .applyingGaussianBlur(sigma: size * 0.02)
                .transformed(by: CGAffineTransform(translationX: 0, y: -size * 0.015))
            result = shadowImg.composited(over: result)
        }
        result = cutout.composited(over: result).cropped(to: canvas)
        guard let out = context.createCGImage(result, from: canvas, format: .RGBA8,
                                              colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        return UIImage(cgImage: out)
    }
}
