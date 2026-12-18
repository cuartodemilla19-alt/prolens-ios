import Foundation

/// Preferencias de la app (persisten en UserDefaults; la API key va en el Llavero).
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var grid: GridStyle { didSet { d.set(grid.rawValue, forKey: "grid") } }
    @Published var showHistogram: Bool { didSet { d.set(showHistogram, forKey: "histogram") } }
    @Published var focusPeaking: Bool { didSet { d.set(focusPeaking, forKey: "peaking") } }
    @Published var zebra: Bool { didSet { d.set(zebra, forKey: "zebra") } }
    @Published var showLevel: Bool { didSet { d.set(showLevel, forKey: "level") } }
    @Published var claudeModel: String { didSet { d.set(claudeModel, forKey: "claudeModel") } }

    static let models: [(id: String, name: String)] = [
        ("claude-opus-5-5", "Claude Opus 5.5 (mejor calidad)"),
        ("claude-sonnet-5-5", "Claude Sonnet 5.5 (equilibrado)"),
        ("claude-haiku-5-5", "Claude Haiku 5.5 (más rápido y barato)")
    ]

    init() {
        grid = GridStyle(rawValue: d.string(forKey: "grid") ?? "") ?? .thirds
        showHistogram = d.object(forKey: "histogram") as? Bool ?? true
        focusPeaking = d.object(forKey: "peaking") as? Bool ?? false
        zebra = d.object(forKey: "zebra") as? Bool ?? false
        showLevel = d.object(forKey: "level") as? Bool ?? true
        claudeModel = d.string(forKey: "claudeModel") ?? "claude-opus-5-5"
    }

    var apiKey: String {
        get { Keychain.read("anthropic_api_key") ?? "" }
        set {
            objectWillChange.send()
            if newValue.isEmpty { Keychain.delete("anthropic_api_key") }
            else { Keychain.save(newValue, for: "anthropic_api_key") }
        }
    }

    var claude: ClaudeClient? {
        let key = apiKey
        return key.isEmpty ? nil : ClaudeClient(apiKey: key, model: claudeModel)
    }
}
