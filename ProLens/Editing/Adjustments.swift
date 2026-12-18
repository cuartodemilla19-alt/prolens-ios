import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Ajustes no destructivos del editor (todos en 0 = foto original).
struct PhotoAdjustments: Equatable {
    var exposure = 0.0     // -1…1  (±1,5 pasos de luz)
    var contrast = 0.0     // -1…1
    var highlights = 0.0   // -1…1
    var shadows = 0.0      // -1…1
    var saturation = 0.0   // -1…1
    var vibrance = 0.0     // -1…1
    var warmth = 0.0       // -1…1
    var tint = 0.0         // -1…1
    var clarity = 0.0      // 0…1
    var sharpness = 0.0    // 0…1
    var fade = 0.0         // 0…1
    var vignette = 0.0     // 0…1
    var grain = 0.0        // 0…1
    var look: FilmLook = .none
    var lookAmount = 1.0   // 0…1

    var isNeutral: Bool { self == PhotoAdjustments() }
}

enum AdjustKind: String, CaseIterable, Identifiable {
    case exposure = "Luz", contrast = "Contraste", highlights = "Luces", shadows = "Sombras",
         saturation = "Saturación", vibrance = "Intensidad", warmth = "Calidez", tint = "Matiz",
         clarity = "Claridad", sharpness = "Nitidez", fade = "Desvanecer", vignette = "Viñeta", grain = "Grano"

    var id: String { rawValue }

    var key: WritableKeyPath<PhotoAdjustments, Double> {
        switch self {
        case .exposure: return \.exposure
        case .contrast: return \.contrast
        case .highlights: return \.highlights
        case .shadows: return \.shadows
        case .saturation: return \.saturation
        case .vibrance: return \.vibrance
        case .warmth: return \.warmth
        case .tint: return \.tint
        case .clarity: return \.clarity
        case .sharpness: return \.sharpness
        case .fade: return \.fade
        case .vignette: return \.vignette
        case .grain: return \.grain
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .clarity, .sharpness, .fade, .vignette, .grain: return 0...1
        default: return -1...1
        }
    }

    var icon: String {
        switch self {
        case .exposure: return "sun.max"
        case .contrast: return "circle.lefthalf.filled"
        case .highlights: return "sun.horizon"
        case .shadows: return "moon"
        case .saturation: return "drop"
        case .vibrance: return "drop.halffull"
        case .warmth: return "thermometer.medium"
        case .tint: return "paintpalette"
        case .clarity: return "triangle"
        case .sharpness: return "diamond"
        case .fade: return "cloud.fog"
        case .vignette: return "smallcircle.filled.circle"
        case .grain: return "circle.dotted"
        }
    }
}

/// Recorte / giro / enderezado (se aplica de forma definitiva al pulsar "Aplicar").
struct CropGeometry: Equatable {
    var turns = 0          // giros de 90° en sentido horario
    var flip = false
    var angle = 0.0        // grados, -15…15
    var rect = CGRect(x: 0, y: 0, width: 1, height: 1)   // normalizado, origen arriba-izq.
}

enum CropAspect: String, CaseIterable, Identifiable {
    case free = "Libre", original = "Original", square = "1:1", fourFive = "4:5", threeFour = "3:4",
         nineSixteen = "9:16", sixteenNine = "16:9"
    var id: String { rawValue }
    /// Ancho / alto en píxeles; nil = libre.
    func ratio(original: CGSize) -> CGFloat? {
        switch self {
        case .free: return nil
        case .original: return original.width / max(original.height, 1)
        case .square: return 1
        case .fourFive: return 4.0 / 5.0
        case .threeFour: return 3.0 / 4.0
        case .nineSixteen: return 9.0 / 16.0
        case .sixteenNine: return 16.0 / 9.0
        }
    }
}

/// Rectángulo que ocupa una imagen mostrada con "aspect fit".
func aspectFitRect(_ size: CGSize, in container: CGSize) -> CGRect {
    guard size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: container) }
    let s = min(container.width / size.width, container.height / size.height)
    let w = size.width * s, h = size.height * s
    return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
}

extension ImageEngine {

    // MARK: Ajustes de color y tono

    static func apply(_ a: PhotoAdjustments, to input: CIImage) -> CIImage {
        let extent = input.extent
        let unit = max(extent.width, extent.height) / 1000   // para que el efecto no dependa de la resolución
        var img = input

        if a.exposure != 0 {
            let f = CIFilter.exposureAdjust(); f.inputImage = img; f.ev = Float(a.exposure * 1.5)
            img = f.outputImage ?? img
        }
        if a.highlights < 0 || a.shadows != 0 {
            let f = CIFilter.highlightShadowAdjust(); f.inputImage = img
            f.highlightAmount = Float(1 + min(a.highlights, 0))
            f.shadowAmount = Float(a.shadows)
            f.radius = Float(10 * unit)
            img = f.outputImage ?? img
        }
        if a.highlights > 0 || a.fade > 0 {
            let f = CIFilter.toneCurve(); f.inputImage = img
            let h = CGFloat(max(a.highlights, 0)), fd = CGFloat(a.fade)
            f.point0 = CGPoint(x: 0, y: fd * 0.18)
            f.point1 = CGPoint(x: 0.25, y: 0.25 + fd * 0.08)
            f.point2 = CGPoint(x: 0.5, y: 0.5 + h * 0.04)
            f.point3 = CGPoint(x: 0.75, y: min(0.75 + h * 0.12 - fd * 0.03, 1))
            f.point4 = CGPoint(x: 1, y: 1 - fd * 0.06)
            img = f.outputImage ?? img
        }
        if a.warmth != 0 || a.tint != 0 {
            let f = CIFilter.temperatureAndTint(); f.inputImage = img
            f.neutral = CIVector(x: 6500 + CGFloat(a.warmth) * 2500, y: CGFloat(a.tint) * 60)
            f.targetNeutral = CIVector(x: 6500, y: 0)
            img = f.outputImage ?? img
        }
        if a.contrast != 0 || a.saturation != 0 {
            let f = CIFilter.colorControls(); f.inputImage = img
            f.contrast = Float(1 + a.contrast * 0.4)
            f.saturation = Float(1 + a.saturation)
            f.brightness = 0
            img = f.outputImage ?? img
        }
        if a.vibrance != 0 {
            let f = CIFilter.vibrance(); f.inputImage = img; f.amount = Float(a.vibrance)
            img = f.outputImage ?? img
        }
        if a.clarity > 0 {
            let f = CIFilter.unsharpMask(); f.inputImage = img
            f.radius = Float(18 * unit); f.intensity = Float(a.clarity * 0.7)
            img = f.outputImage ?? img
        }
        if a.sharpness > 0 {
            let f = CIFilter.sharpenLuminance(); f.inputImage = img
            f.sharpness = Float(a.sharpness); f.radius = Float(max(1.5, 1.2 * unit))
            img = f.outputImage ?? img
        }
        if a.look != .none {
            let filtered = a.look.apply(img)
            if a.lookAmount >= 0.99 {
                img = filtered
            } else {
                let f = CIFilter.dissolveTransition()
                f.inputImage = img; f.targetImage = filtered; f.time = Float(a.lookAmount)
                img = f.outputImage ?? img
            }
        }
        if a.vignette > 0 {
            let f = CIFilter.vignette(); f.inputImage = img
            f.intensity = Float(a.vignette * 1.6); f.radius = 1.6
            img = f.outputImage ?? img
        }
        if a.grain > 0, let random = CIFilter.randomGenerator().outputImage {
            let noise = random
                .transformed(by: CGAffineTransform(scaleX: max(1, unit * 0.9), y: max(1, unit * 0.9)))
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a.grain) * 0.14),
                    "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                .cropped(to: extent)
            img = noise.composited(over: img)
        }
        return img.cropped(to: extent)
    }

    static func render(_ a: PhotoAdjustments, image: UIImage) -> UIImage {
        guard !a.isNeutral, let cg = image.cgImage else { return image }
        let input = CIImage(cgImage: cg)
        let out = apply(a, to: input)
        guard let rendered = context.createCGImage(out, from: input.extent) else { return image }
        return UIImage(cgImage: rendered)
    }

    /// Mejora automática sencilla: corrige la luz media y da un poco de vida a sombras y color.
    static func autoAdjustments(for image: UIImage) -> PhotoAdjustments {
        var a = PhotoAdjustments()
        guard let cg = image.cgImage else { return a }
        let input = CIImage(cgImage: cg)
        let f = CIFilter.areaAverage(); f.inputImage = input; f.extent = input.extent
        guard let avg = f.outputImage else { return a }
        var px = [UInt8](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let lum = max(0.02, (0.299 * Double(px[0]) + 0.587 * Double(px[1]) + 0.114 * Double(px[2])) / 255)
        let ev = min(max(log2(0.46 / lum), -1), 1)
        a.exposure = abs(ev) < 0.12 ? 0 : ev / 1.5
        a.shadows = lum < 0.35 ? 0.35 : 0.15
        a.highlights = lum > 0.55 ? -0.4 : -0.15
        a.contrast = 0.12
        a.vibrance = 0.25
        a.clarity = 0.15
        return a
    }

    // MARK: Geometría

    private static func atOrigin(_ img: CIImage) -> CIImage {
        img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
    }

    /// Gira, voltea y endereza (sin recortar todavía). Al enderezar amplía lo justo para no dejar esquinas vacías.
    static func oriented(_ input: CIImage, turns: Int, flip: Bool, angle: Double) -> CIImage {
        var img = input
        if flip { img = img.oriented(.upMirrored) }
        switch ((turns % 4) + 4) % 4 {
        case 1: img = img.oriented(.right)
        case 2: img = img.oriented(.down)
        case 3: img = img.oriented(.left)
        default: break
        }
        img = atOrigin(img)
        if angle != 0 {
            let w = img.extent.width, h = img.extent.height
            let t = CGFloat(abs(angle)) * .pi / 180
            let s = max((w * cos(t) + h * sin(t)) / w, (w * sin(t) + h * cos(t)) / h)
            let tr = CGAffineTransform(translationX: w / 2, y: h / 2)
                .rotated(by: -CGFloat(angle) * .pi / 180)
                .scaledBy(x: s, y: s)
                .translatedBy(x: -w / 2, y: -h / 2)
            img = img.clampedToExtent().transformed(by: tr).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return img
    }

    static func orientedImage(_ image: UIImage, turns: Int, flip: Bool, angle: Double) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let out = oriented(CIImage(cgImage: cg), turns: turns, flip: flip, angle: angle)
        guard let r = context.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: r)
    }

    static func applyGeometry(_ g: CropGeometry, to image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let img = oriented(CIImage(cgImage: cg), turns: g.turns, flip: g.flip, angle: g.angle)
        let e = img.extent
        let r = g.rect
        let crop = CGRect(x: r.minX * e.width, y: (1 - r.maxY) * e.height,
                          width: r.width * e.width, height: r.height * e.height).integral.intersection(e)
        guard crop.width >= 1, crop.height >= 1,
              let out = context.createCGImage(img.cropped(to: crop), from: crop) else { return nil }
        return UIImage(cgImage: out)
    }
}
