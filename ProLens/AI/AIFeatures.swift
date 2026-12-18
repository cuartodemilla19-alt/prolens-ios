import UIKit

// MARK: - Modelos de respuesta (structured outputs)

struct SceneAdvice: Decodable {
    let scene_type: String
    let summary: String
    let iso: Double
    let shutter_seconds: Double
    let exposure_bias: Double
    let white_balance_kelvin: Double
    let recommended_format: String
    let composition_tip: String
    let tips: [String]
}

struct EditAdjustments: Decodable, Equatable {
    var exposure: Double        // EV, -2…2
    var contrast: Double        // 0.5…1.5 (1 = sin cambio)
    var saturation: Double      // 0…2 (1 = sin cambio)
    var vibrance: Double        // -1…1
    var temperature: Double     // -100 (frío) … 100 (cálido)
    var tint: Double            // -100 (verde) … 100 (magenta)
    var highlights: Double      // -1…0 (recuperar altas luces)
    var shadows: Double         // 0…1 (levantar sombras)
    var vignette: Double        // 0…2
    var sharpness: Double       // 0…1
    var grain: Double           // 0…1

    static let neutral = EditAdjustments(exposure: 0, contrast: 1, saturation: 1, vibrance: 0, temperature: 0, tint: 0,
                                         highlights: 0, shadows: 0, vignette: 0, sharpness: 0, grain: 0)
}

struct BackgroundPlan: Decodable {
    let mode: String            // keep | remove | blur | color | gradient
    let colors: [String]        // hex #RRGGBB
    let blur_radius: Double
}

struct ObjectBox: Decodable {
    let label: String
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

struct EditPlan: Decodable {
    let explanation: String
    let adjustments: EditAdjustments
    let background: BackgroundPlan
    let remove_objects: [ObjectBox]
}

struct Critique: Decodable {
    let score: Int
    let headline: String
    let strengths: [String]
    let improvements: [String]
    let suggested_edit: String
}

struct DetectedObjects: Decodable {
    let objects: [ObjectBox]
}

struct CameraContext {
    let iso: Float
    let isoRange: ClosedRange<Float>
    let shutter: Double
    let shutterRange: ClosedRange<Double>
    let temperature: Float
    let lens: String
    let supportsProRAW: Bool
}

// MARK: - Esquemas JSON

private func obj(_ props: [String: Any]) -> [String: Any] {
    ["type": "object", "properties": props, "required": Array(props.keys), "additionalProperties": false]
}
private func arrayOf(_ items: [String: Any]) -> [String: Any] { ["type": "array", "items": items] }
private func enumOf(_ values: [String]) -> [String: Any] { ["type": "string", "enum": values] }
private let num: [String: Any] = ["type": "number"]
private let int: [String: Any] = ["type": "integer"]
private let str: [String: Any] = ["type": "string"]
private let strArray: [String: Any] = arrayOf(str)
private let boxSchema = obj(["label": str, "x": num, "y": num, "width": num, "height": num])

// MARK: - Funciones de IA

enum AIFeatures {

    /// Analiza el visor y recomienda exposición, balance de blancos y formato.
    static func sceneAdvice(client: ClaudeClient, frame: UIImage, context: CameraContext) async throws -> SceneAdvice {
        guard let img = PreparedImage(frame) else { throw ClaudeError.badResponse }
        let schema = obj([
            "scene_type": str, "summary": str, "iso": num, "shutter_seconds": num, "exposure_bias": num,
            "white_balance_kelvin": num,
            "recommended_format": enumOf(["HEIF", "RAW", "ProRAW"]),
            "composition_tip": str, "tips": strArray
        ])
        let prompt = """
        Esta es la vista previa actual de la cámara de un iPhone (lente \(context.lens)).
        Ajustes actuales: ISO \(Int(context.iso)), obturador \(ShutterScale.label(context.shutter)), balance \(Int(context.temperature))K.
        Rango permitido: ISO \(Int(context.isoRange.lowerBound))–\(Int(context.isoRange.upperBound)), obturador \(ShutterScale.label(context.shutterRange.lowerBound))–\(ShutterScale.label(context.shutterRange.upperBound)) s, EV −3 a +3, balance 2500–10000 K.
        ProRAW disponible: \(context.supportsProRAW ? "sí" : "no").
        Identifica la escena y recomienda ajustes MANUALES concretos dentro de esos rangos para la mejor foto posible:
        prioriza un obturador suficientemente rápido para evitar trepidación a pulso (y para congelar movimiento si lo hay),
        el ISO más bajo que lo permita, y un balance de blancos fiel a la luz. Recomienda RAW/ProRAW si hay alto rango dinámico o poca luz.
        Da un consejo de composición específico para lo que se ve y hasta 3 consejos breves. Responde en español.
        """
        return try await client.structured(SceneAdvice.self,
            system: "Eres un director de fotografía experto en fotografía móvil y en la cámara del iPhone.",
            prompt: prompt, image: img, schema: schema, effort: "low")
    }

    /// Convierte una instrucción en lenguaje natural ("quita a la persona del fondo y hazla más cálida")
    /// en un plan de edición que se ejecuta en el iPhone.
    static func editPlan(client: ClaudeClient, image: UIImage, instruction: String) async throws -> (EditPlan, PreparedImage) {
        guard let img = PreparedImage(image) else { throw ClaudeError.badResponse }
        let schema = obj([
            "explanation": str,
            "adjustments": obj(["exposure": num, "contrast": num, "saturation": num, "vibrance": num, "temperature": num,
                                "tint": num, "highlights": num, "shadows": num, "vignette": num, "sharpness": num, "grain": num]),
            "background": obj([
                "mode": enumOf(["keep", "remove", "blur", "color", "gradient"]),
                "colors": strArray, "blur_radius": num
            ]),
            "remove_objects": arrayOf(boxSchema)
        ])
        let prompt = """
        Imagen de \(Int(img.size.width))×\(Int(img.size.height)) píxeles. Instrucción del usuario: «\(instruction)»

        Devuelve un plan de edición que un motor en el iPhone ejecutará:
        • adjustments — rangos: exposure −2…2 (EV), contrast 0.5…1.5 (1 = igual), saturation 0…2 (1 = igual), vibrance −1…1,
          temperature −100 (frío)…100 (cálido), tint −100 (verde)…100 (magenta), highlights −1…0, shadows 0…1, vignette 0…2,
          sharpness 0…1, grain 0…1. Usa los valores neutros (0, o 1 para contrast/saturation) en lo que no pida cambiar.
        • background.mode — keep (no tocar), remove (fondo transparente), blur (desenfoque tipo retrato, blur_radius 5…60),
          color (colors = [un hex]), gradient (colors = 2–3 hex que encajen con lo pedido, p. ej. «atardecer en la playa»).
          El sujeto principal se separa automáticamente con Vision.
        • remove_objects — por cada objeto a borrar, su caja en PÍXELES ABSOLUTOS de esta imagen (x, y = esquina superior izquierda),
          ajustada al objeto completo incluida su sombra. Lista vacía si no hay que borrar nada.
        • explanation — una frase en español de lo que harás.
        Si la instrucción pide algo imposible con estas herramientas, acércate lo más posible y explícalo.
        """
        let plan = try await client.structured(EditPlan.self,
            system: "Eres un retocador fotográfico profesional. Traduces peticiones en lenguaje natural a parámetros de edición precisos.",
            prompt: prompt, image: img, schema: schema, effort: "medium")
        return (plan, img)
    }

    /// Localiza objetos descritos por el usuario ("los cables", "la persona de la izquierda").
    static func locate(client: ClaudeClient, image: UIImage, description: String) async throws -> ([CGRect]) {
        guard let img = PreparedImage(image) else { throw ClaudeError.badResponse }
        let schema = obj(["objects": arrayOf(boxSchema)])
        let prompt = """
        Imagen de \(Int(img.size.width))×\(Int(img.size.height)) píxeles.
        Localiza: «\(description)». Devuelve una caja por cada instancia, en PÍXELES ABSOLUTOS de esta imagen
        (x, y = esquina superior izquierda), que cubra el objeto completo incluida su sombra. Lista vacía si no aparece.
        """
        let result = try await client.structured(DetectedObjects.self,
            system: "Eres un sistema preciso de detección de objetos.", prompt: prompt, image: img, schema: schema, effort: "low")
        return result.objects.map { img.toOriginal(CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)) }
    }

    /// Crítica fotográfica con puntuación y sugerencias.
    static func critique(client: ClaudeClient, image: UIImage) async throws -> Critique {
        guard let img = PreparedImage(image) else { throw ClaudeError.badResponse }
        let schema = obj([
            "score": int, "headline": str, "strengths": strArray, "improvements": strArray, "suggested_edit": str
        ])
        return try await client.structured(Critique.self,
            system: "Eres un fotógrafo y editor fotográfico exigente pero constructivo.",
            prompt: """
            Evalúa esta fotografía del 1 al 10 (composición, luz, exposición, color, enfoque, impacto).
            Da hasta 3 fortalezas, hasta 3 mejoras concretas para la próxima toma, y en suggested_edit una instrucción
            de edición breve en lenguaje natural que la mejoraría (se usará como orden para el editor IA). En español.
            """,
            image: img, schema: schema, effort: "low")
    }
}
