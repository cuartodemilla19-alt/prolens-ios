import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var camera: CameraService
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var keyDraft = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Foto") {
                    Picker("Formato", selection: $camera.format) {
                        ForEach(CaptureFormat.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    if camera.supportsMaxResolution {
                        Toggle("Resolución máxima (48 MP)", isOn: $camera.useMaxResolution)
                    }
                    Toggle("Bracketing de exposición (3 fotos)", isOn: $camera.bracketing)
                    Text("ProRAW requiere iPhone 12 Pro o posterior. Bayer RAW (DNG) funciona en lentes individuales. El bracketing aplica a HEIF/JPEG.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Video") {
                    Picker("Resolución", selection: Binding(get: { camera.videoResolution }, set: { camera.updateVideoFormat(resolution: $0) })) {
                        ForEach(VideoResolution.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Cuadros por segundo", selection: Binding(get: { camera.videoFPS }, set: { camera.updateVideoFormat(fps: $0) })) {
                        ForEach([24, 25, 30, 60, 120], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    Toggle("Apple Log (gradación profesional)", isOn: Binding(get: { camera.appleLog }, set: { camera.updateVideoFormat(log: $0) }))
                        .disabled(!camera.supportsAppleLog && camera.mode == .video)
                    Text("Apple Log está disponible en iPhone 15 Pro y posteriores.").font(.caption).foregroundStyle(.secondary)
                }

                Section("Asistencias del visor") {
                    Picker("Cuadrícula", selection: $settings.grid) {
                        ForEach(GridStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Histograma RGB", isOn: $settings.showHistogram)
                    Toggle("Focus peaking", isOn: $settings.focusPeaking)
                    Toggle("Cebra (altas luces quemadas)", isOn: $settings.zebra)
                    Toggle("Nivel de horizonte", isOn: $settings.showLevel)
                }

                Section {
                    SecureField("sk-ant-…", text: $keyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Button("Guardar clave") { settings.apiKey = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .disabled(keyDraft.isEmpty)
                        Spacer()
                        if !settings.apiKey.isEmpty {
                            Label("Guardada en el Llavero", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.green)
                        }
                    }
                    if !settings.apiKey.isEmpty {
                        Button("Borrar clave", role: .destructive) { settings.apiKey = ""; keyDraft = "" }
                    }
                    Picker("Modelo", selection: $settings.claudeModel) {
                        ForEach(AppSettings.models, id: \.id) { Text($0.name).tag($0.id) }
                    }
                } header: {
                    Text("IA · Claude")
                } footer: {
                    Text("Crea tu clave en console.anthropic.com → API Keys. Se guarda cifrada en el Llavero del iPhone y solo se envía a api.anthropic.com. El uso de la API se factura en tu cuenta de la Consola de Anthropic.")
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
