import SwiftUI

/// Bienvenida: presenta la app y conecta la IA de Claude la primera vez.
struct OnboardingView: View {
    @EnvironmentObject var settings: AppSettings
    @State private var page = 0

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.3, green: 0.16, blue: 0.55), .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            TabView(selection: $page) {
                intro.tag(0)
                features.tag(1)
                ConnectClaudeView(onDone: { settings.onboarded = true }).tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private var intro: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "camera.aperture").font(.system(size: 80)).foregroundStyle(.yellow)
            Text("Bienvenido a ProLens").font(.largeTitle.bold())
            Text("Fotos de nivel profesional, sin complicaciones.\nUsa el modo **Auto** y deja que la cámara haga el trabajo, o cambia a **Pro** cuando quieras controlarlo todo.")
                .multilineTextAlignment(.center).padding(.horizontal, 30)
            Spacer()
            Button("Siguiente") { withAnimation { page = 1 } }.buttonStyle(.borderedProminent).tint(.purple)
            Spacer().frame(height: 60)
        }
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text("Lo que puedes hacer").font(.title.bold()).frame(maxWidth: .infinity)
            row("camera.filters", "Estilos de película", "Mira el resultado en vivo antes de disparar")
            row("water.waves", "Larga exposición", "Agua sedosa, estelas de luces o quitar gente")
            row("rectangle.inset.topright.filled", "Doble cámara", "Graba con la cámara trasera y la frontal a la vez")
            row("wand.and.stars", "Editor con IA", "Pide cambios con tus palabras: «quita a esa persona»")
            row("person.crop.rectangle", "Retrato", "Desenfoca el fondo después de tomar la foto")
            Spacer()
            Button("Siguiente") { withAnimation { page = 2 } }
                .buttonStyle(.borderedProminent).tint(.purple).frame(maxWidth: .infinity)
            Spacer().frame(height: 60)
        }
        .padding(.horizontal, 28)
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(.yellow).frame(width: 36)
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

/// Pegar y comprobar la clave de Anthropic (se usa en la bienvenida y en Ajustes).
struct ConnectClaudeView: View {
    @EnvironmentObject var settings: AppSettings
    var onDone: (() -> Void)?
    @State private var key = ""
    @State private var checking = false
    @State private var result: String?
    @State private var ok = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "sparkles").font(.system(size: 60)).foregroundStyle(.purple)
            Text("Conecta la inteligencia artificial").font(.title2.bold()).multilineTextAlignment(.center)
            Text("Las funciones de IA usan Claude. Necesitas una clave personal: entra en **console.anthropic.com**, ve a *API Keys* y crea una. Pégala aquí una sola vez y quedará guardada de forma segura en este iPhone.")
                .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.85))
            SecureField("Pega tu clave (empieza por sk-ant-)", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            Button {
                Task { await check() }
            } label: {
                HStack {
                    if checking { ProgressView() }
                    Text(checking ? "Comprobando…" : "Conectar")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.purple).controlSize(.large)
            .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || checking)

            if let result {
                Label(result, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? .green : .orange).font(.subheadline)
            }
            Spacer()
            if let onDone {
                Button(ok ? "Empezar" : "Ahora no, lo haré después") { onDone() }
                    .font(ok ? .headline : .subheadline)
                    .foregroundStyle(ok ? .yellow : .white.opacity(0.7))
            }
            Text("El uso de la IA se cobra en tu cuenta de Anthropic (unos céntimos por foto analizada).")
                .font(.caption2).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
            Spacer().frame(height: 50)
        }
        .padding(.horizontal, 28)
        .onAppear { ok = !settings.apiKey.isEmpty; if ok { result = "IA conectada" } }
    }

    private func check() async {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        checking = true
        defer { checking = false }
        switch await ClaudeClient.verify(apiKey: k) {
        case .success:
            settings.apiKey = k
            ok = true
            result = "¡Listo! La IA quedó conectada"
            key = ""
        case .failure(let e):
            ok = false
            result = "No se pudo conectar: \(e.localizedDescription.replacingOccurrences(of: "Claude: ", with: ""))"
        }
    }
}
