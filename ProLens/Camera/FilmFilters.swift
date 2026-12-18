import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Estilos de película (inspirados en VSCO): se ven en vivo en el visor y se aplican a la foto.
enum FilmLook: String, CaseIterable, Identifiable {
    case none = "Natural"
    case gold = "Dorado"        // cálido, tipo película de consumo clásica
    case chrome = "Cromo"       // colores intensos y contraste, tipo diapositiva
    case fresh = "Fresco"       // verdes limpios y tonos fríos
    case cinema = "Cine"        // sombras azul-verdosas, pieles cálidas
    case vintage = "Vintage"    // descolorido, negros levantados
    case mono = "B/N"           // blanco y negro con contraste
    case noir = "Noir"          // blanco y negro dramático

    var id: String { rawValue }

    /// Color de muestra para el botón.
    var swatch: [UIColor] {
        switch self {
        case .none: return [.systemGray4, .systemGray2]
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
