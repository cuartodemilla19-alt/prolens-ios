import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Filtros: "Mejorar" (presets que realzan color, contraste y detalle) y estilos de película.
/// Se ven en vivo en el visor y se aplican a la foto.
enum FilmLook: String, CaseIterable, Identifiable {
    case none = "Natural"
    // Mejorar
    case vivid = "Vívido"         // color y contraste con más vida, sin exagerar la piel
    case vividWarm = "Vívido cálido"
    case dramatic = "Dramático"   // mucho detalle y contraste, cielos con carácter
    case hdr = "HDR"              // recupera luces y sombras, detalle en todo
    case portrait = "Retrato"     // piel cálida y suave, color natural
    case landscape = "Paisaje"    // verdes y azules intensos, quita la neblina
    case food = "Comida"          // cálido, saturado y nítido
    case bright = "Luminoso"      // claro y aireado
    case night = "Noche"          // levanta sombras, limpia ruido
    // Película
    case gold = "Dorado"        // cálido, tipo película de consumo clásica
    case chrome = "Cromo"       // colores intensos y contraste, tipo diapositiva
    case fresh = "Fresco"       // verdes limpios y tonos fríos
    case cinema = "Cine"        // sombras azul-verdosas, pieles cálidas
    case vintage = "Vintage"    // descolorido, negros levantados
    case mono = "B/N"           // blanco y negro con contraste
    case noir = "Noir"          // blanco y negro dramático

    var id: String { rawValue }

    /// true = filtro de mejora; false = estilo de película.
    var isEnhance: Bool {
        switch self {
        case .vivid, .vividWarm, .dramatic, .hdr, .portrait, .landscape, .food, .bright, .night: return true
        default: return false
        }
    }
    static var enhancements: [FilmLook] { allCases.filter(\.isEnhance) }
    static var films: [FilmLook] { allCases.filter { $0 != .none && !$0.isEnhance } }

    /// Color de muestra para el botón.
    var swatch: [UIColor] {
        switch self {
        case .none: return [.systemGray4, .systemGray2]
        case .vivid: return [.systemPink, .systemYellow]
        case .vividWarm: return [.systemOrange, .systemRed]
        case .dramatic: return [.darkGray, .systemIndigo]
        case .hdr: return [.systemBlue, .systemOrange]
        case .portrait: return [UIColor(red: 0.96, green: 0.76, blue: 0.64, alpha: 1), .systemPink]
        case .landscape: return [.systemGreen, .systemBlue]
        case .food: return [.systemOrange, .systemYellow]
        case .bright: return [.white, .systemTeal]
        case .night: return [.systemIndigo, .black]
        case .gold: return [.systemYellow, .systemOrange]
        case .chrome: return [.systemRed, .systemBlue]
        case .fresh: return [.systemGreen, .systemTeal]
        case .cinema: return [.systemTeal, .systemOrange]
        case .vintage: return [.systemBrown, .systemPink]
        case .mono: return [.white, .darkGray]
        case .noir: return [.lightGray, .black]
        }
    }

    func apply(_ input: CIImage) -> CIImage {
        var img = input
        func controls(contrast: Float = 1, saturation: Float = 1, brightness: Float = 0) {
            let f = CIFilter.colorControls(); f.inputImage = img
            f.contrast = contrast; f.saturation = saturation; f.brightness = brightness
            img = f.outputImage ?? img
        }
        func warmth(_ t: CGFloat, tint: CGFloat = 0) {
            let f = CIFilter.temperatureAndTint(); f.inputImage = img
            f.neutral = CIVector(x: 6500 + t, y: tint); f.targetNeutral = CIVector(x: 6500, y: 0)
            img = f.outputImage ?? img
        }
        /// Levanta los negros (efecto "fade") y baja ligeramente las altas luces.
        func fade(_ amount: CGFloat) {
            let f = CIFilter.toneCurve(); f.inputImage = img
            f.point0 = CGPoint(x: 0, y: amount)
            f.point1 = CGPoint(x: 0.25, y: 0.25 + amount * 0.5)
            f.point2 = CGPoint(x: 0.5, y: 0.5)
            f.point3 = CGPoint(x: 0.75, y: 0.75)
            f.point4 = CGPoint(x: 1, y: 1 - amount * 0.4)
            img = f.outputImage ?? img
        }
        let unit = max(input.extent.width, input.extent.height) / 1000
        /// Curva en S: más contraste en medios tonos sin quemar luces ni empastar sombras.
        func sCurve(_ s: CGFloat) {
            let f = CIFilter.toneCurve(); f.inputImage = img
            f.point0 = CGPoint(x: 0, y: 0)
            f.point1 = CGPoint(x: 0.25, y: 0.25 - 0.05 * s)
            f.point2 = CGPoint(x: 0.5, y: 0.5)
            f.point3 = CGPoint(x: 0.75, y: 0.75 + 0.05 * s)
            f.point4 = CGPoint(x: 1, y: 1)
            img = f.outputImage ?? img
        }
        /// Contraste local (claridad): resalta texturas y bordes grandes.
        func clarity(_ amount: Float) {
            let f = CIFilter.unsharpMask(); f.inputImage = img
            f.radius = Float(16 * unit); f.intensity = amount
            img = f.outputImage ?? img
        }
        func vibrance(_ amount: Float) {
            let f = CIFilter.vibrance(); f.inputImage = img; f.amount = amount
            img = f.outputImage ?? img
        }
        /// Recupera altas luces (<1) y levanta sombras (>0).
        func tones(highlights: Float, shadows: Float) {
            let f = CIFilter.highlightShadowAdjust(); f.inputImage = img
            f.highlightAmount = highlights; f.shadowAmount = shadows; f.radius = Float(8 * unit)
            img = f.outputImage ?? img
        }
        func exposure(_ ev: Float) {
            let f = CIFilter.exposureAdjust(); f.inputImage = img; f.ev = ev
            img = f.outputImage ?? img
        }
        func sharpen(_ s: Float) {
            let f = CIFilter.sharpenLuminance(); f.inputImage = img; f.sharpness = s
            img = f.outputImage ?? img
        }
        /// Tinte en sombras y en luces (split toning).
        func split(shadow: CIColor, highlight: CIColor, strength: CGFloat) {
            let lum = CIFilter.colorControls(); lum.inputImage = img; lum.saturation = 0
            let mask = lum.outputImage ?? img
            let sh = CIImage(color: shadow).cropped(to: img.extent)
            let hi = CIImage(color: highlight).cropped(to: img.extent)
            let tone = CIFilter.blendWithMask(); tone.inputImage = hi; tone.backgroundImage = sh; tone.maskImage = mask
            guard let toned = tone.outputImage else { return }
            let soft = CIFilter.softLightBlendMode(); soft.inputImage = toned; soft.backgroundImage = img
            guard let blended = soft.outputImage else { return }
            let mix = CIFilter.dissolveTransition(); mix.inputImage = img; mix.targetImage = blended; mix.time = Float(strength)
            img = mix.outputImage ?? img
        }

        switch self {
        case .none:
            return input
        case .vivid:
            tones(highlights: 0.9, shadows: 0.15); sCurve(0.8); vibrance(0.45); controls(contrast: 1.04, saturation: 1.08); clarity(0.25)
        case .vividWarm:
            tones(highlights: 0.9, shadows: 0.15); warmth(650, tint: 4); sCurve(0.8); vibrance(0.4); controls(contrast: 1.04, saturation: 1.1); clarity(0.25)
        case .dramatic:
            tones(highlights: 0.6, shadows: 0.35); clarity(0.7); sCurve(1.4); controls(contrast: 1.08, saturation: 0.92); vibrance(0.15)
            let v = CIFilter.vignette(); v.inputImage = img; v.intensity = 0.6; v.radius = 1.6; img = v.outputImage ?? img
        case .hdr:
            tones(highlights: 0.5, shadows: 0.6); clarity(0.55); vibrance(0.35); sCurve(0.5); sharpen(0.3)
        case .portrait:
            tones(highlights: 0.85, shadows: 0.2); warmth(350, tint: 5); exposure(0.1); vibrance(0.2); controls(contrast: 1.03, saturation: 0.98); sCurve(0.4)
        case .landscape:
            tones(highlights: 0.7, shadows: 0.25); clarity(0.45); vibrance(0.6); sCurve(1.0); controls(contrast: 1.05, saturation: 1.12); sharpen(0.25)
        case .food:
            warmth(450, tint: 3); exposure(0.12); vibrance(0.35); controls(contrast: 1.06, saturation: 1.18); clarity(0.3); sharpen(0.35)
        case .bright:
            exposure(0.3); tones(highlights: 0.85, shadows: 0.3); fade(0.03); controls(contrast: 0.96, saturation: 1.04); vibrance(0.2)
        case .night:
            let nr = CIFilter.noiseReduction(); nr.inputImage = img; nr.noiseLevel = 0.03; nr.sharpness = 0.4; img = nr.outputImage ?? img
            tones(highlights: 0.6, shadows: 0.7); warmth(-250); sCurve(0.6); vibrance(0.25)
        case .gold:
            warmth(900, tint: 6); fade(0.04); controls(contrast: 1.06, saturation: 1.12)
        case .chrome:
            controls(contrast: 1.18, saturation: 1.3); fade(0.02)
            let v = CIFilter.vibrance(); v.inputImage = img; v.amount = 0.4; img = v.outputImage ?? img
        case .fresh:
            warmth(-500, tint: -8); controls(contrast: 1.04, saturation: 1.05); fade(0.05)
        case .cinema:
            split(shadow: CIColor(red: 0.0, green: 0.35, blue: 0.45), highlight: CIColor(red: 1, green: 0.62, blue: 0.35), strength: 0.55)
            controls(contrast: 1.1, saturation: 0.95); fade(0.03)
        case .vintage:
            warmth(500, tint: 12); fade(0.12); controls(contrast: 0.92, saturation: 0.8)
        case .mono:
            let f = CIFilter.photoEffectMono(); f.inputImage = img; img = f.outputImage ?? img
            controls(contrast: 1.12)
        case .noir:
            let f = CIFilter.photoEffectNoir(); f.inputImage = img; img = f.outputImage ?? img
            controls(contrast: 1.2)
        }
        return img.cropped(to: input.extent)
    }

    /// Aplica el estilo a una foto ya codificada (HEIF/JPEG) conservando sus metadatos.
    func apply(toPhotoData data: Data) -> Data? {
        guard self != .none, let src = CIImage(data: data, options: [.applyOrientationProperty: false]) else { return nil }
        let out = apply(src)
        let space = src.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = ImageEngine.context
        let opts: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92
        ]
        let withProps = out.settingProperties(src.properties)
        return ctx.heifRepresentation(of: withProps, format: .RGBA8, colorSpace: space, options: opts)
            ?? ctx.jpegRepresentation(of: withProps, colorSpace: space, options: opts)
    }
}
