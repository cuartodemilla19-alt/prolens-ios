import PhotosUI
import SwiftUI
import VisionKit

private struct ScanPages: Identifiable {
    let id = UUID()
    let images: [UIImage]
}

/// Pantalla del escáner: documentos (bordes automáticos) u objetos (recorte sobre fondo limpio).
struct ScannerHub: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showDocCamera = false
    @State private var showObjectCamera = false
    @State private var pendingPages: [UIImage] = []
    @State private var pendingObject: UIImage?
    @State private var docResult: ScanPages?
    @State private var objectInput: EditorInput?
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 18, weight: .bold)) }
                Spacer()
            }
            .padding(.horizontal, 4)
            Text("Escáner").font(.largeTitle.bold()).frame(maxWidth: .infinity, alignment: .leading)

            card(icon: "doc.viewfinder", title: "Documento",
                 text: "Detecta los bordes, endereza la hoja y la deja limpia. Ideal para hojas, recibos, tarjetas e identificaciones. Puedes escanear varias páginas y crear un PDF.") {
                Button { showDocCamera = true } label: {
                    Label("Escanear documento", systemImage: "camera.viewfinder").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
                .disabled(!VNDocumentCameraViewController.isSupported)
            }

            card(icon: "cube.transparent", title: "Objeto",
                 text: "Detecta el objeto, lo recorta y lo coloca sobre un fondo limpio con sombra suave, como si lo hubieras escaneado.") {
                HStack {
                    Button { showObjectCamera = true } label: {
                        Label("Tomar foto", systemImage: "camera").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("De Fotos", systemImage: "photo").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(.white)
                }
            }
            Spacer()
        }
        .padding(20)
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .controlSize(.large)
        .fullScreenCover(isPresented: $showDocCamera, onDismiss: {
            if !pendingPages.isEmpty { docResult = ScanPages(images: pendingPages); pendingPages = [] }
        }) {
            DocumentCamera { pages in
                pendingPages = pages
                showDocCamera = false
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showObjectCamera, onDismiss: {
            if let img = pendingObject { objectInput = EditorInput(image: img); pendingObject = nil }
        }) {
            CameraPicker { img in
                pendingObject = img
                showObjectCamera = false
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $docResult) { DocumentResultView(pages: $0.images) }
        .fullScreenCover(item: $objectInput) { ObjectScanView(original: $0.image) }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    objectInput = EditorInput(image: img)
                }
                pickerItem = nil
            }
        }
    }

    private func card<Content: View>(icon: String, title: String, text: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 30)).foregroundStyle(.yellow)
                Text(title).font(.title2.bold())
            }
            Text(text).font(.subheadline).foregroundStyle(.white.opacity(0.75))
            content()
        }
        .padding(18)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - Resultado de documento

struct DocumentResultView: View {
    @Environment(\.dismiss) private var dismiss
    let pages: [UIImage]
    @State private var filter: DocFilter = .enhanced
    @State private var processed: [UIImage] = []
    @State private var index = 0
    @State private var busy: String?
    @State private var message: String?
    @State private var share: ShareItem?
    @State private var privacyInput: EditorInput?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 18)) }
                Spacer()
                Text(pages.count == 1 ? "1 página" : "\(index + 1) de \(pages.count) páginas").font(.headline)
                Spacer()
                Color.clear.frame(width: 20)
            }
            .padding(.horizontal, 16).frame(height: 48)

            TabView(selection: $index) {
                ForEach(pages.indices, id: \.self) { i in
                    Image(uiImage: processed.indices.contains(i) ? processed[i] : pages[i])
                        .resizable().scaledToFit()
                        .padding(14)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: pages.count > 1 ? .always : .never))
            .overlay {
                if let busy {
                    VStack { ProgressView().tint(.white); Text(busy).font(.subheadline) }
                        .padding(16).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .overlay(alignment: .bottom) {
                if let message { Banner(text: message, color: .black) { self.message = nil }.padding(8) }
            }

            Picker("Filtro", selection: $filter) {
                ForEach(DocFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 10)

            HStack {
                IconLabelButton(title: "Guardar", icon: "square.and.arrow.down") { Task { await saveAll() } }
                IconLabelButton(title: "PDF", icon: "doc.richtext") { makePDF() }
                IconLabelButton(title: "Compartir", icon: "square.and.arrow.up") { share = ShareItem(items: output) }
                IconLabelButton(title: "Confidencial", icon: "lock.shield") {
                    privacyInput = EditorInput(image: output[min(index, output.count - 1)])
                }
            }
            .padding(.vertical, 12)
            .disabled(busy != nil)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task { await process() }
        .onChange(of: filter) { _, _ in Task { await process() } }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
        .fullScreenCover(item: $privacyInput) { PrivacyEditorView(original: $0.image) }
    }

    private var output: [UIImage] { processed.count == pages.count ? processed : pages }

    private func process() async {
        busy = "Limpiando páginas…"
        let f = filter, src = pages
        processed = await Task.detached { src.map { ImageEngine.documentFilter($0, f) } }.value
        busy = nil
    }

    private func saveAll() async {
        busy = "Guardando…"
        var ok = true
        for p in output {
            if !(await PhotoLibrary.save(image: p, png: false)) { ok = false }
        }
        busy = nil
        message = ok ? (output.count == 1 ? "Página guardada en Fotos" : "\(output.count) páginas guardadas en Fotos")
                     : "No se pudo guardar. Revisa el permiso de Fotos."
    }

    private func makePDF() {
        if let url = ImageEngine.makePDF(output) { share = ShareItem(items: [url]) }
        else { message = "No se pudo crear el PDF" }
    }
}

// MARK: - Resultado de objeto

struct ObjectScanView: View {
    @Environment(\.dismiss) private var dismiss
    private let source: UIImage
    @State private var subjects: ImageEngine.Subjects?
    @State private var background: ObjectBackground = .white
    @State private var shadow = true
    @State private var result: UIImage?
    @State private var busy: String? = "Detectando el objeto…"
    @State private var message: String?
    @State private var share: ShareItem?
    @State private var failed = false

    init(original: UIImage) {
        source = ImageEngine.normalize(original, maxEdge: 3000)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 18)) }
                Spacer()
                Text("Objeto escaneado").font(.headline)
                Spacer()
                Color.clear.frame(width: 20)
            }
            .padding(.horizontal, 16).frame(height: 48)

            ZStack {
                if background == .clear {
                    CheckerBoard().opacity(0.25)
                }
                if let result {
                    Image(uiImage: result).resizable().scaledToFit()
                } else if failed {
                    VStack(spacing: 10) {
                        Image(systemName: "questionmark.square.dashed").font(.largeTitle)
                        Text("No encontré un objeto claro. Prueba con el objeto centrado y sobre un fondo liso.")
                            .multilineTextAlignment(.center).padding(.horizontal, 30)
                    }
                }
                if let busy {
                    VStack { ProgressView().tint(.white); Text(busy).font(.subheadline) }
                        .padding(16).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(16)
            .overlay(alignment: .bottom) {
                if let message { Banner(text: message, color: .black) { self.message = nil }.padding(8) }
            }

            VStack(spacing: 12) {
                Picker("Fondo", selection: $background) {
                    ForEach(ObjectBackground.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Sombra suave", isOn: $shadow).disabled(background == .clear)
                HStack(spacing: 12) {
                    Button { Task { await save() } } label: {
                        Label("Guardar", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
                    Button {
                        if let result {
                            let item: Any = background == .clear ? (result.pngData() as Any? ?? result) : result
                            share = ShareItem(items: [item])
                        }
                    } label: {
                        Label("Compartir", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(.white)
                }
                .controlSize(.large)
            }
            .padding(16)
            .disabled(result == nil || busy != nil)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task { await detect() }
        .onChange(of: background) { _, _ in Task { await compose() } }
        .onChange(of: shadow) { _, _ in Task { await compose() } }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
    }

    private func detect() async {
        let src = source
        subjects = await Task.detached { try? ImageEngine.subjects(in: src) }.value
        if subjects == nil { busy = nil; failed = true; return }
        await compose()
    }

    private func compose() async {
        guard let s = subjects else { return }
        busy = "Escaneando…"
        let src = source, bg = background, sh = shadow
        let out = await Task.detached { ImageEngine.objectScan(src, subjects: s, background: bg, shadow: sh) }.value
        busy = nil
        if let out { result = out } else { failed = true }
    }

    private func save() async {
        guard let result else { return }
        let ok = await PhotoLibrary.save(image: result, png: background == .clear)
        message = ok ? "Guardado en Fotos" : "No se pudo guardar. Revisa el permiso de Fotos."
    }
}

/// Fondo de cuadros para ver la transparencia.
private struct CheckerBoard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 14
            for y in stride(from: 0, to: size.height, by: s) {
                for x in stride(from: 0, to: size.width, by: s) where (Int(x / s) + Int(y / s)) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(.white))
                }
            }
        }
    }
}
