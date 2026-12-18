import CoreImage
import UIKit

/// Relleno de zonas borradas 100% en el iPhone (sin enviar la foto a ningún servidor).
///
/// Algoritmo "push-pull" multiescala: se construye una pirámide promediando solo píxeles válidos
/// y luego se reconstruye el hueco desde las escalas gruesas hacia las finas. Funciona muy bien
/// para objetos pequeños/medianos sobre fondos suaves (cielo, pared, arena, pasto, agua).
/// Para objetos grandes sobre texturas complejas, esta función es el punto donde conectar
/// un modelo generativo (p. ej. LaMa en Core ML) manteniendo la misma firma.
enum Inpainter {

    static func inpaint(image: UIImage, mask: CGImage, workEdge: Int = 1600) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let W = cg.width, H = cg.height
        let s = min(1, Double(workEdge) / Double(max(W, H)))
        let w = max(1, Int(Double(W) * s)), h = max(1, Int(Double(H) * s))

        // 1. Imagen y máscara a tamaño de trabajo.
        guard var rgba = bitmap(cg, w, h, gray: false), var m = bitmap(mask, w, h, gray: true) else { return nil }
        dilate(&m, w, h, radius: max(2, w / 300))

        // 2. Nivel 0 de la pirámide.
        var color = [Float](repeating: 0, count: w * h * 3)
        var weight = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let valid: Float = m[i] > 127 ? 0 : 1
            weight[i] = valid
            color[i * 3] = Float(rgba[i * 4]) * valid
            color[i * 3 + 1] = Float(rgba[i * 4 + 1]) * valid
            color[i * 3 + 2] = Float(rgba[i * 4 + 2]) * valid
        }

        // 3. Push: bajar resolución promediando solo lo válido.
        var levels: [(c: [Float], wt: [Float], w: Int, h: Int)] = [(color, weight, w, h)]
        while true {
            let (pc, pw, lw, lh) = levels.last!
            if lw <= 1 && lh <= 1 { break }
            if pw.allSatisfy({ $0 >= 0.999 }) { break }
            let nw = max(1, (lw + 1) / 2), nh = max(1, (lh + 1) / 2)
            var nc = [Float](repeating: 0, count: nw * nh * 3)
            var nwt = [Float](repeating: 0, count: nw * nh)
            for y in 0..<nh {
                for x in 0..<nw {
                    var sw: Float = 0, r: Float = 0, g: Float = 0, b: Float = 0
                    for dy in 0..<2 {
                        for dx in 0..<2 {
                            let fx = x * 2 + dx, fy = y * 2 + dy
                            guard fx < lw, fy < lh else { continue }
                            let fi = fy * lw + fx
                            let wv = pw[fi]
                            sw += wv
                            r += pc[fi * 3] * wv; g += pc[fi * 3 + 1] * wv; b += pc[fi * 3 + 2] * wv
                        }
                    }
                    let ni = y * nw + x
                    if sw > 0 { nc[ni * 3] = r / sw; nc[ni * 3 + 1] = g / sw; nc[ni * 3 + 2] = b / sw }
                    nwt[ni] = min(1, sw)
                }
            }
            levels.append((nc, nwt, nw, nh))
        }
        // Nivel 0 guardado como premultiplicado; lo pasamos a color "real".
        for i in 0..<(w * h) where levels[0].wt[i] > 0 {
            levels[0].c[i * 3] /= levels[0].wt[i]
            levels[0].c[i * 3 + 1] /= levels[0].wt[i]
            levels[0].c[i * 3 + 2] /= levels[0].wt[i]
        }

        // 4. Pull: rellenar desde lo grueso hacia lo fino con interpolación bilineal.
        if levels.count > 1 {
            for li in stride(from: levels.count - 2, through: 0, by: -1) {
                let coarse = levels[li + 1]
                var fine = levels[li]
                for y in 0..<fine.h {
                    for x in 0..<fine.w {
                        let i = y * fine.w + x
                        let a = fine.wt[i]
                        if a >= 0.999 { continue }
                        let cx = (Float(x) + 0.5) / 2 - 0.5, cy = (Float(y) + 0.5) / 2 - 0.5
                        let (r, g, b) = sample(coarse.c, coarse.w, coarse.h, cx, cy)
                        fine.c[i * 3] = a * fine.c[i * 3] + (1 - a) * r
                        fine.c[i * 3 + 1] = a * fine.c[i * 3 + 1] + (1 - a) * g
                        fine.c[i * 3 + 2] = a * fine.c[i * 3 + 2] + (1 - a) * b
                        fine.wt[i] = 1
                    }
                }
                levels[li] = fine
            }
        }

        // 5. Escribir el relleno + un grano sutil para que no se vea "plástico".
        let filled = levels[0].c
        for i in 0..<(w * h) where m[i] > 127 {
            let n = Float.random(in: -3...3)
            rgba[i * 4] = UInt8(clamping: Int(filled[i * 3] + n))
            rgba[i * 4 + 1] = UInt8(clamping: Int(filled[i * 3 + 1] + n))
            rgba[i * 4 + 2] = UInt8(clamping: Int(filled[i * 3 + 2] + n))
            rgba[i * 4 + 3] = 255
        }
        guard let filledCG = makeImage(rgba, w, h), let dilatedMask = makeGray(m, w, h) else { return nil }

        // 6. Componer el relleno (escalado) sobre la original con una máscara suavizada:
        //    fuera del hueco se conserva la resolución completa original.
        let original = CIImage(cgImage: cg)
        let up = CGAffineTransform(scaleX: CGFloat(W) / CGFloat(w), y: CGFloat(H) / CGFloat(h))
        let fill = CIImage(cgImage: filledCG).transformed(by: up)
        let softMask = CIImage(cgImage: dilatedMask).transformed(by: up)
            .clampedToExtent().applyingGaussianBlur(sigma: Double(W) / 800).cropped(to: original.extent)
        let out = fill.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: original, kCIInputMaskImageKey: softMask
        ])
        return ImageEngine.render(out.cropped(to: original.extent), extent: original.extent)
    }

    // MARK: Utilidades

    private static func sample(_ c: [Float], _ w: Int, _ h: Int, _ x: Float, _ y: Float) -> (Float, Float, Float) {
        let x0 = min(max(Int(floor(x)), 0), w - 1), y0 = min(max(Int(floor(y)), 0), h - 1)
        let x1 = min(x0 + 1, w - 1), y1 = min(y0 + 1, h - 1)
        let fx = min(max(x - Float(x0), 0), 1), fy = min(max(y - Float(y0), 0), 1)
        func px(_ xx: Int, _ yy: Int, _ k: Int) -> Float { c[(yy * w + xx) * 3 + k] }
        var out: [Float] = [0, 0, 0]
        for k in 0..<3 {
            let top = px(x0, y0, k) * (1 - fx) + px(x1, y0, k) * fx
            let bot = px(x0, y1, k) * (1 - fx) + px(x1, y1, k) * fx
            out[k] = top * (1 - fy) + bot * fy
        }
        return (out[0], out[1], out[2])
    }

    private static func bitmap(_ image: CGImage, _ w: Int, _ h: Int, gray: Bool) -> [UInt8]? {
        let bpp = gray ? 1 : 4
        var data = [UInt8](repeating: 0, count: w * h * bpp)
        let ok: Bool = data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(
                data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * bpp,
                space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? data : nil
    }

    /// Dilatación binaria separable (cuadrada) para cubrir bordes y sombras del objeto.
    private static func dilate(_ m: inout [UInt8], _ w: Int, _ h: Int, radius r: Int) {
        var tmp = m
        for y in 0..<h {
            for x in 0..<w where m[y * w + x] > 127 {
                for xx in max(0, x - r)...min(w - 1, x + r) { tmp[y * w + xx] = 255 }
            }
        }
        var out = tmp
        for y in 0..<h {
            for x in 0..<w where tmp[y * w + x] > 127 {
                for yy in max(0, y - r)...min(h - 1, y + r) { out[yy * w + x] = 255 }
            }
        }
        m = out
    }

    private static func makeImage(_ rgba: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func makeGray(_ g: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(g) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
