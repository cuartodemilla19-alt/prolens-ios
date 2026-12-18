import Foundation
import Security

/// Preferencias de la app (persisten en UserDefaults).
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var grid: GridStyle { didSet { d.set(grid.rawValue, forKey: "grid") } }
    @Published var showHistogram: Bool { didSet { d.set(showHistogram, forKey: "histogram") } }
    @Published var focusPeaking: Bool { didSet { d.set(focusPeaking, forKey: "peaking") } }
    @Published var zebra: Bool { didSet { d.set(zebra, forKey: "zebra") } }
    @Published var showLevel: Bool { didSet { d.set(showLevel, forKey: "level") } }
    @Published var proMode: Bool { didSet { d.set(proMode, forKey: "proMode") } }
    @Published var onboarded: Bool { didSet { d.set(onboarded, forKey: "onboarded") } }

    init() {
        grid = GridStyle(rawValue: d.string(forKey: "grid") ?? "") ?? .thirds
        showHistogram = d.object(forKey: "histogram") as? Bool ?? true
        focusPeaking = d.object(forKey: "peaking") as? Bool ?? false
        zebra = d.object(forKey: "zebra") as? Bool ?? false
        showLevel = d.object(forKey: "level") as? Bool ?? true
        proMode = d.bool(forKey: "proMode")
        onboarded = d.bool(forKey: "onboarded")
        // Versiones anteriores guardaban una clave de Anthropic en el Llavero: se borra.
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "com.prolens.camera"]
        SecItemDelete(query as CFDictionary)
        d.removeObject(forKey: "claudeModel")
    }
}
