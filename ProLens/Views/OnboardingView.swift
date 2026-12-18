import SwiftUI

/// Bienvenida: presenta la app la primera vez.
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
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("Lo que puedes hacer").font(.title.bold()).frame(maxWidth: .infinity)
            row("camera.filters", "Estilos de película", "Mira el resultado en vivo antes de disparar")
            row("water.waves", "Larga exposición", "Agua sedosa, estelas de luces o quitar gente")
            row("rectangle.inset.topright.filled", "Doble cámara", "Trasera y frontal a la vez")
            row("doc.viewfinder", "Escáner", "Documentos y objetos, listos como escaneados")
            row("slider.horizontal.3", "Editor completo", "Luz, color, recorte, borrar objetos y retrato")
            row("lock.shield", "Datos confidenciales", "Tapa números y caras de tus documentos antes de enviarlos")
            Spacer()
            Button("Empezar") { settings.onboarded = true }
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
