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
    @Published var proMode: Bool { didSet { d.set(proMode, forKey: "proMode") } }
    @Published var onboarded: Bool { didSet { d.set(onboarded, forKey: "onboarded") } }

    static let models: [(id: String, name: String)] = [
        ("claude-opus-5-5", "Máxima calidad (Opus)"),
        ("claude-sonnet-5-5", "Equilibrado (Sonnet)"),
        ("claude-haiku-5-5", "Rápido y económico (Haiku)")
    ]

    init() {
        grid = GridStyle(rawValue: d.string(forKey: "grid") ?? "") ?? .thirds
        showHistogram = d.object(forKey: "histogram") as? Bool ?? true
        focusPeaking = d.object(forKey: "peaking") as? Bool ?? false
        zebra = d.object(forKey: "zebra") as? Bool ?? false
        showLevel = d.object(forKey: "level") as? Bool ?? true
        claudeModel = d.string(forKey: "claudeModel") ?? "claude-opus-5-5"
        proMode = d.bool(forKey: "proMode")
        onboarded = d.bool(forKey: "onboarded")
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
