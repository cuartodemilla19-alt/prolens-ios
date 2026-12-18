import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var camera: CameraService
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        ConnectClaudeView()
                            .background(LinearGradient(colors: [Color(red: 0.3, green: 0.16, blue: 0.55), .black],
                                                       startPoint: .top, endPoint: .bottom).ignoresSafeArea())
                            .foregroundStyle(.white)
                    } label: {
                        HStack {
                            Label("Inteligencia artificial", systemImage: "sparkles")
                            Spacer()
                            Text(settings.apiKey.isEmpty ? "Sin conectar" : "Conectada")
                                .foregroundStyle(settings.apiKey.isEmpty ? .orange : .green)
                        }
                    }
                    Picker("Calidad de la IA", selection: $settings.claudeModel) {
                        ForEach(AppSettings.models, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    if !settings.apiKey.isEmpty {
                        Button("Desconectar la IA", role: .destructive) { settings.apiKey = "" }
                    }
                } header: { Text("IA") }

                Section {
                    Toggle("Modo Pro (controles manuales)", isOn: $settings.proMode)
                    Picker("Guías en pantalla", selection: $settings.grid) {
                        ForEach(GridStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Nivel para fotos rectas", isOn: $settings.showLevel)
                } header: { Text("Cámara") }

                if settings.proMode {
                    Section {
                        if camera.supportsMaxResolution {
                            Toggle("Máxima resolución (48 MP)", isOn: $camera.useMaxResolution)
                        }
                        Toggle("Histograma (gráfico de luces y sombras)", isOn: $settings.showHistogram)
                        Toggle("Resaltar zonas enfocadas", isOn: $settings.focusPeaking)
                        Toggle("Avisar zonas demasiado claras", isOn: $settings.zebra)
                    } header: { Text("Herramientas Pro") } footer: {
                        Text("Formato de archivo (HEIF, RAW, ProRAW) y varias exposiciones se eligen desde el botón de formato arriba en la cámara.")
                    }

                    Section("Video") {
                        Picker("Resolución", selection: Binding(get: { camera.videoResolution }, set: { camera.updateVideoFormat(resolution: $0) })) {
                            ForEach(VideoResolution.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Picker("Fluidez", selection: Binding(get: { camera.videoFPS }, set: { camera.updateVideoFormat(fps: $0) })) {
                            Text("Cine (24 fps)").tag(24)
                            Text("Normal (30 fps)").tag(30)
                            Text("Fluido (60 fps)").tag(60)
                            Text("Cámara lenta (120 fps)").tag(120)
                        }
                        Toggle("Apple Log (para editar color después)", isOn: Binding(get: { camera.appleLog }, set: { camera.updateVideoFormat(log: $0) }))
                    }
                }

                Section {
                    Button("Ver la bienvenida otra vez") { settings.onboarded = false; dismiss() }
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
