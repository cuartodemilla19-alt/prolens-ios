import Foundation
import UIKit

enum ClaudeError: LocalizedError {
    case api(String)
    case refusal(String?)
    case truncated
    case badResponse

    var errorDescription: String? {
        switch self {
        case .api(let m): return "Claude: \(m)"
        case .refusal(let m): return "Claude rechazó la solicitud" + (m.map { ": \($0)" } ?? "")
        case .truncated: return "La respuesta de Claude quedó incompleta"
        case .badResponse: return "Respuesta inesperada de Claude"
        }
    }
}

/// Imagen preparada para Claude: redimensionada al tamaño exacto que procesa el modelo,
/// para que las coordenadas en píxeles que devuelve se puedan mapear a la foto original.
struct PreparedImage {
    let base64: String
    let size: CGSize          // tamaño enviado (coordenadas de Claude)
    let originalSize: CGSize

    /// Convierte un rectángulo en píxeles de la imagen enviada a píxeles de la original.
    func toOriginal(_ r: CGRect) -> CGRect {
        let sx = originalSize.width / size.width, sy = originalSize.height / size.height
        let c = r.intersection(CGRect(origin: .zero, size: size))
        return CGRect(x: c.minX * sx, y: c.minY * sy, width: c.width * sx, height: c.height * sy)
    }

    /// Límites de visión de Claude 4.7 y posteriores: 2576 px de lado largo, 4784 tokens visuales.
    static func resizedSize(width: Int, height: Int, maxEdge: Int = 2576, maxTokens: Int = 4784) -> (Int, Int) {
        func fits(_ w: Int, _ h: Int) -> Bool {
            let tw = (w + 27) / 28, th = (h + 27) / 28
            return tw * 28 <= maxEdge && th * 28 <= maxEdge && tw * th <= maxTokens
        }
        if fits(width, height) { return (width, height) }
        if height > width {
            let (h, w) = resizedSize(width: height, height: width, maxEdge: maxEdge, maxTokens: maxTokens)
            return (w, h)
        }
        let aspect = Double(width) / Double(height)
        var lo = 1, hi = width
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if fits(mid, max(Int((Double(mid) / aspect).rounded(.toNearestOrEven)), 1)) { lo = mid } else { hi = mid }
        }
        return (lo, max(Int((Double(lo) / aspect).rounded(.toNearestOrEven)), 1))
    }

    init?(_ image: UIImage) {
        let px = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let (w, h) = Self.resizedSize(width: Int(px.width), height: Int(px.height))
        let target = CGSize(width: w, height: h)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = resized.jpegData(compressionQuality: 0.85) else { return nil }
        base64 = data.base64EncodedString()
        size = target
        originalSize = px
    }
}

/// Cliente HTTP mínimo para la Messages API de Anthropic (Swift no tiene SDK oficial).
struct ClaudeClient {
    let apiKey: String
    let model: String

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    /// Comprueba que la clave funciona (listar modelos no consume tokens).
    static func verify(apiKey: String) async -> Result<Void, ClaudeError> {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=1")!)
        request.timeoutInterval = 20
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 { return .success(()) }
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let msg = (json?["error"] as? [String: Any])?["message"] as? String
            return .failure(.api(status == 401 ? "la clave no es válida" : (msg ?? "error \(status)")))
        } catch {
            return .failure(.api("sin conexión a internet"))
        }
    }

    /// Envía una imagen + instrucción y devuelve JSON validado contra `schema` (structured outputs).
    func structured<T: Decodable>(_ type: T.Type,
                                  system: String,
                                  prompt: String,
                                  image: PreparedImage?,
                                  schema: [String: Any],
                                  effort: String = "medium") async throws -> T {
        var content: [[String: Any]] = []
        if let image {
            let source: [String: Any] = ["type": "base64", "media_type": "image/jpeg", "data": image.base64]
            content.append(["type": "image", "source": source])
        }
        content.append(["type": "text", "text": prompt])

        let message: [String: Any] = ["role": "user", "content": content]
        let format: [String: Any] = ["type": "json_schema", "schema": schema]
        let outputConfig: [String: Any] = ["effort": effort, "format": format]
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": system,
            "messages": [message],
            "output_config": outputConfig
        ]

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")

        // Si un clasificador de seguridad rechaza la petición, la API la reintenta
        // en otro modelo dentro de la misma llamada (Haiku no tiene esta opción).
        if !model.contains("haiku") {
            body["fallbacks"] = "default"
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeError.badResponse }

        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            let message = (json["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(http.statusCode)"
            throw ClaudeError.api(message)
        }

        let stopReason = json["stop_reason"] as? String
        if stopReason == "refusal" {
            let details = json["stop_details"] as? [String: Any]
            throw ClaudeError.refusal(details?["explanation"] as? String)
        }
        if stopReason == "max_tokens" { throw ClaudeError.truncated }

        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard let jsonData = text.data(using: .utf8) else { throw ClaudeError.badResponse }
        do {
            return try JSONDecoder().decode(T.self, from: jsonData)
        } catch {
            throw ClaudeError.badResponse
        }
    }
}
