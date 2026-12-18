import PhotosUI
import SwiftUI

/// Editor con IA: órdenes en lenguaje natural, borrar objetos, cambiar fondo y crítica fotográfica.
struct AIEditorView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    let original: UIImage

    enum Tool: String, CaseIterable, Identifiable {
        case magic = "Magia", portrait = "Retrato", erase = "Borrar", background = "Fondo", critique = "Opinión"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .magic: return "wand.and.stars"
            case .erase: return "eraser.fill"
            case .background: return "person.crop.rectangle.stack.fill"
            case .critique: return "star.bubble.fill"
            case .portrait: return "person.crop.rectangle"
            }
        }
    }
    enum EraseMode: String, CaseIterable { case brush = "Pincel", tap = "Tocar sujeto", describe = "Describir" }

    @State private var base: UIImage?
    @State private var current: UIImage?
    @State private var history: [UIImage] = []
    @State private var tool: Tool = .magic
    @State private var busy: String?
    @State private var info: String?
    @State private var error: String?
    @State private var showOriginal = false

    @State private var prompt = ""
    @State private var critique: Critique?

    @State private var eraseMode: EraseMode = .brush
    @State private var brushSize: CGFloat = 0.05
    @State private var strokes: [[CGPoint]] = []
    @State private var selectedLabels = IndexSet()
    @State private var pendingMask: CGImage?
    @State private var subjects: ImageEngine.Subjects?
    @State private var subjectsFor: UIImage?

    @State private var bgColor = Color.white
    @State private var bgItem: PhotosPickerItem?
    @State private var transparentResult = false

    @State private var portraitSource: UIImage?
    @State private var portraitSubjects: ImageEngine.Subjects?
    @State private var portraitBlur: Double = 0

    private let quickPrompts = [
        "Hazla más cinematográfica", "Atardecer cálido", "Blanco y negro dramático",
        "Quita a las personas del fondo", "Fondo de estudio gris", "Recupera cielo y sombras"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                canvas
                toolPanel
                    .padding(12)
                    .background(.ultraThinMaterial)
                HStack {
                    ForEach(Tool.allCases) { t in
                        Button { tool = t } label: {
                            VStack(spacing: 4) {
                                Image(systemName: t.icon).font(.system(size: 20))
                                Text(t.rawValue).font(.system(size: 11, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(tool == t ? .yellow : .white.opacity(0.7))
                        }
                    }
                }
                .padding(.vertical, 10)
            }
            .background(Color.black.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(history.isEmpty)
                    if let current { ShareLink(item: Image(uiImage: current), preview: SharePreview("Foto ProLens", image: Image(uiImage: current))) }
                    Button("Guardar") { save() }.bold().disabled(current == nil || busy != nil)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .task {
            let img = await Task.detached { ImageEngine.normalize(original) }.value
            base = img
            current = img
        }
        .onChange(of: tool) { _, _ in clearSelection(); portraitSource = nil; portraitBlur = 0 }
        .onChange(of: bgItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    await replaceBackground(.image(img))
                }
                bgItem = nil
            }
        }
    }

    // MARK: Lienzo

    private var canvas: some View {
        GeometryReader { geo in
            if let shown = showOriginal ? base : current {
                let rect = fitRect(shown.size, in: geo.size)
                ZStack(alignment: .topLeading) {
                    checkerboard.frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                    Image(uiImage: shown).resizable()
                        .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)

                    if let pendingMask {
                        Color.red.opacity(0.5)
                            .mask(Image(decorative: pendingMask, scale: 1).resizable().luminanceToAlpha())
                            .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                            .allowsHitTesting(false)
                    }
                    if tool == .erase && eraseMode == .brush {
                        Path { p in
                            for s in strokes where !s.isEmpty {
                                p.move(to: CGPoint(x: rect.minX + s[0].x * rect.width, y: rect.minY + s[0].y * rect.height))
                                for pt in s.dropFirst() { p.addLine(to: CGPoint(x: rect.minX + pt.x * rect.width, y: rect.minY + pt.y * rect.height)) }
                            }
                        }
                        .stroke(Color.red.opacity(0.55), style: StrokeStyle(lineWidth: brushSize * rect.width, lineCap: .round, lineJoin: .round))
                        .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .gesture(canvasGesture(rect: rect))
                .overlay(alignment: .top) { statusOverlay }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "rectangle.split.2x1")
                .padding(10).background(.black.opacity(0.5), in: Circle()).padding(10)
                .onLongPressGesture(minimumDuration: 0, maximumDistance: 50, perform: {}, onPressingChanged: { showOriginal = $0 })
        }
    }

    private func canvasGesture(rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard tool == .erase, busy == nil else { return }
                let p = CGPoint(x: (g.location.x - rect.minX) / rect.width, y: (g.location.y - rect.minY) / rect.height)
                if eraseMode == .brush {
                    if g.translation == .zero || strokes.isEmpty { strokes.append([p]) } else { strokes[strokes.count - 1].append(p) }
                }
            }
            .onEnded { g in
                guard tool == .erase, busy == nil else { return }
                let p = CGPoint(x: (g.location.x - rect.minX) / rect.width, y: (g.location.y - rect.minY) / rect.height)
                if eraseMode == .tap { Task { await toggleSubject(at: p) } }
            }
    }

    @ViewBuilder private var statusOverlay: some View {
        VStack(spacing: 6) {
            if let busy {
                HStack { ProgressView(); Text(busy).font(.footnote) }
                    .padding(10).background(.black.opacity(0.7), in: Capsule())
            }
            if let info { note(info, .purple) { self.info = nil } }
            if let error { note(error, .red) { self.error = nil } }
        }
        .padding(8)
    }

    private func note(_ t: String, _ c: Color, close: @escaping () -> Void) -> some View {
        Text(t).font(.footnote).padding(10).frame(maxWidth: .infinity)
            .background(c.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
            .onTapGesture(perform: close)
    }

    private var checkerboard: some View {
        Canvas { ctx, size in
            let s: CGFloat = 12
            for y in 0..<Int(size.height / s) + 1 {
                for x in 0..<Int(size.width / s) + 1 where (x + y) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: CGFloat(x) * s, y: CGFloat(y) * s, width: s, height: s)), with: .color(.gray.opacity(0.35)))
                }
            }
        }
    }

    // MARK: Paneles

    @ViewBuilder private var toolPanel: some View {
        switch tool {
        case .magic:
            VStack(alignment: .leading, spacing: 8) {
                Text("Dile a Claude qué hacer con la foto").font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("Ej.: quita el bote y haz el cielo más dramático", text: $prompt, axis: .vertical)
                        .lineLimit(1...3)
                        .textFieldStyle(.roundedBorder)
                    Button { Task { await runMagic(prompt) } } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        .disabled(prompt.isEmpty || busy != nil)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(quickPrompts, id: \.self) { q in
                            Button(q) { prompt = q; Task { await runMagic(q) } }
                                .font(.caption).buttonStyle(.bordered).tint(.purple)
                        }
                    }
                }
            }
        case .erase:
            VStack(spacing: 8) {
                Picker("Modo", selection: $eraseMode) {
                    ForEach(EraseMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                switch eraseMode {
                case .brush:
                    HStack {
                        Image(systemName: "paintbrush.pointed.fill")
                        Slider(value: $brushSize, in: 0.01...0.15)
                        Button("Limpiar") { strokes.removeAll() }.disabled(strokes.isEmpty)
                    }
                case .tap:
                    Text("Toca personas, animales u objetos para seleccionarlos (detección con Vision en el iPhone).")
                        .font(.caption).foregroundStyle(.secondary)
                case .describe:
                    HStack {
                        TextField("Ej.: los cables, la persona de la izquierda", text: $prompt).textFieldStyle(.roundedBorder)
                        Button("Buscar") { Task { await describeToErase(prompt) } }.disabled(prompt.isEmpty || busy != nil)
                    }
                }
                Button {
                    Task { await eraseSelection() }
                } label: {
                    Label("Borrar selección", systemImage: "eraser").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.red)
                .disabled(busy != nil || (strokes.isEmpty && pendingMask == nil))
            }
        case .background:
            VStack(spacing: 10) {
                HStack {
                    bgButton("Quitar", "scissors") { await replaceBackground(.transparent) }
                    bgButton("Desenfocar", "camera.aperture") { await replaceBackground(.blur(25)) }
                    PhotosPicker(selection: $bgItem, matching: .images) {
                        VStack { Image(systemName: "photo"); Text("Foto").font(.caption2) }.frame(maxWidth: .infinity)
                    }
                }
                HStack {
                    ColorPicker("Color sólido", selection: $bgColor, supportsOpacity: false).font(.caption)
                    Button("Aplicar") { Task { await replaceBackground(.color(UIColor(bgColor))) } }.buttonStyle(.bordered)
                }
                HStack {
                    TextField("Describe el fondo: «atardecer en la playa»", text: $prompt).textFieldStyle(.roundedBorder)
                    Button { Task { await runMagic("Cambia el fondo por: \(prompt). Usa modo gradient con colores que lo evoquen.") } } label: {
                        Image(systemName: "sparkles")
                    }
                    .disabled(prompt.isEmpty || busy != nil)
                }
            }
        case .portrait:
            VStack(alignment: .leading, spacing: 8) {
                Text("Desenfoca el fondo como una cámara réflex. Mueve la barra y suelta para ver el resultado.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Image(systemName: "circle")
                    Slider(value: $portraitBlur, in: 0...40) { editing in
                        if !editing { Task { await applyPortrait() } }
                    }
                    Image(systemName: "circle.dotted")
                }
                .disabled(busy != nil)
            }
        case .critique:
            VStack(alignment: .leading, spacing: 6) {
                if let c = critique {
                    HStack {
                        Text("\(c.score)/10").font(.title.bold()).foregroundStyle(.yellow)
                        Text(c.headline).font(.subheadline)
                    }
                    ForEach(c.strengths, id: \.self) { Text("✓ " + $0).font(.caption) }
                    ForEach(c.improvements, id: \.self) { Text("→ " + $0).font(.caption).foregroundStyle(.orange) }
                    Button("Aplicar edición sugerida: \(c.suggested_edit)") { Task { await runMagic(c.suggested_edit) } }
                        .font(.caption).buttonStyle(.borderedProminent).tint(.purple)
                } else {
                    Button { Task { await runCritique() } } label: {
                        Label("Analizar foto con Claude", systemImage: "star.bubble").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.purple).disabled(busy != nil)
                }
            }
        }
    }

    private func bgButton(_ title: String, _ icon: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            VStack { Image(systemName: icon); Text(title).font(.caption2) }.frame(maxWidth: .infinity)
        }
        .disabled(busy != nil)
    }

    // MARK: Acciones

    private func push(_ img: UIImage, transparent: Bool = false) {
        if let current { history.append(current) }
        if history.count > 15 { history.removeFirst() }
        current = img
        transparentResult = transparent || transparentResult
        clearSelection()
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        current = last
        clearSelection()
    }

    private func clearSelection() {
        strokes.removeAll(); selectedLabels = IndexSet(); pendingMask = nil
    }

    private func ensureSubjects() async -> ImageEngine.Subjects? {
        guard let img = current else { return nil }
        if let subjects, subjectsFor === img { return subjects }
        let s = await Task.detached { try? ImageEngine.subjects(in: img) }.value
        subjects = s; subjectsFor = img
        return s
    }

    private func client() -> ClaudeClient? {
        if let c = settings.claude { return c }
        error = "Conecta la IA en ⚙️ Ajustes → Inteligencia artificial"
        return nil
    }

    /// Orden en lenguaje natural → plan de Claude → ejecución local.
    private func runMagic(_ instruction: String) async {
        guard let img = current, let client = client() else { return }
        busy = "Claude está planificando la edición…"
        defer { busy = nil }
        do {
            let (plan, prepared) = try await AIFeatures.editPlan(client: client, image: img, instruction: instruction)
            var result = img
            var transparent = false

            if !plan.remove_objects.isEmpty {
                busy = "Borrando \(plan.remove_objects.map(\.label).joined(separator: ", "))…"
                let boxes = plan.remove_objects.map { prepared.toOriginal(CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)) }
                let s = await ensureSubjects()
                let r = result
                result = await Task.detached {
                    guard let mask = ImageEngine.removalMask(boxes: boxes, imageSize: r.size, subjects: s) else { return r }
                    return Inpainter.inpaint(image: r, mask: mask) ?? r
                }.value
            }

            if plan.background.mode != "keep" {
                busy = "Cambiando el fondo…"
                let colors = plan.background.colors.compactMap { UIColor(hex: $0) }
                let bg: ImageEngine.Background
                switch plan.background.mode {
                case "remove": bg = .transparent; transparent = true
                case "blur": bg = .blur(max(5, plan.background.blur_radius))
                case "color": bg = .color(colors.first ?? .white)
                default: bg = .gradient(colors.isEmpty ? [.systemOrange, .systemPink, .systemPurple] : colors)
                }
                let r = result
                result = await Task.detached { () -> UIImage in
                    guard let s = try? ImageEngine.subjects(in: r) else { return r }
                    return ImageEngine.replaceBackground(of: r, with: bg, subjects: s) ?? r
                }.value
            }

            if plan.adjustments != .neutral {
                busy = "Aplicando ajustes de color…"
                let r = result, a = plan.adjustments
                result = await Task.detached { ImageEngine.apply(a, to: r) }.value
            }

            push(result, transparent: transparent)
            info = plan.explanation
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func toggleSubject(at p: CGPoint) async {
        busy = "Detectando sujetos…"
        defer { busy = nil }
        guard let s = await ensureSubjects() else { error = "No se detectaron sujetos"; return }
        let label = ImageEngine.label(at: p, in: s)
        guard label != 0 else { info = "Ahí no hay un sujeto separable; usa el pincel"; return }
        if selectedLabels.contains(label) { selectedLabels.remove(label) } else { selectedLabels.insert(label) }
        pendingMask = selectedLabels.isEmpty ? nil : ImageEngine.mask(for: selectedLabels, in: s)
            .flatMap { ImageEngine.context.createCGImage($0, from: $0.extent) }
    }

    private func describeToErase(_ description: String) async {
        guard let img = current, let client = client() else { return }
        busy = "Claude está buscando «\(description)»…"
        defer { busy = nil }
        do {
            let boxes = try await AIFeatures.locate(client: client, image: img, description: description)
            guard !boxes.isEmpty else { info = "Claude no encontró «\(description)»"; return }
            let s = await ensureSubjects()
            pendingMask = ImageEngine.removalMask(boxes: boxes, imageSize: img.size, subjects: s)
            info = "\(boxes.count) zona(s) marcada(s). Revisa y pulsa Borrar selección."
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func eraseSelection() async {
        guard let img = current else { return }
        busy = "Rellenando la zona…"
        defer { busy = nil }
        let mask: CGImage?
        if !strokes.isEmpty {
            mask = ImageEngine.brushMask(strokes: strokes, width: brushSize, imageSize: img.size)
        } else {
            mask = pendingMask
        }
        guard let mask else { return }
        let result = await Task.detached { Inpainter.inpaint(image: img, mask: mask) }.value
        if let result { push(result) } else { error = "No se pudo borrar" }
    }

    private func replaceBackground(_ bg: ImageEngine.Background) async {
        guard let img = current else { return }
        busy = "Separando sujeto del fondo…"
        defer { busy = nil }
        let s = await ensureSubjects()
        guard let s else { error = "No se encontró un sujeto principal"; return }
        let result = await Task.detached { ImageEngine.replaceBackground(of: img, with: bg, subjects: s) }.value
        if let result {
            if case .transparent = bg { push(result, transparent: true) } else { push(result) }
        } else {
            error = "No se pudo cambiar el fondo"
        }
    }

    /// Retrato ajustable: siempre parte de la foto original de esta sesión de retrato.
    private func applyPortrait() async {
        guard let img = current else { return }
        let first = portraitSource == nil
        if first { portraitSource = img }
        guard let source = portraitSource else { return }
        busy = "Aplicando desenfoque…"
        defer { busy = nil }
        if portraitSubjects == nil || first {
            portraitSubjects = await Task.detached { try? ImageEngine.subjects(in: source) }.value
        }
        guard let s = portraitSubjects else { error = "No encontré un sujeto principal en la foto"; return }
        let amount = portraitBlur
        let result: UIImage? = amount < 1 ? source
            : await Task.detached { ImageEngine.replaceBackground(of: source, with: .blur(amount), subjects: s) }.value
        guard let result else { error = "No se pudo aplicar el retrato"; return }
        if first {
            if let current { history.append(current) }
        }
        current = result
    }

    private func runCritique() async {
        guard let img = current, let client = client() else { return }
        busy = "Claude está analizando la foto…"
        defer { busy = nil }
        do { critique = try await AIFeatures.critique(client: client, image: img) }
        catch { self.error = error.localizedDescription }
    }

    private func save() {
        guard let current else { return }
        busy = "Guardando…"
        PhotoLibrary.save(image: current, png: transparentResult) { ok in
            DispatchQueue.main.async {
                busy = nil
                info = ok ? "Guardada en Fotos" : "No se pudo guardar (revisa permisos)"
            }
        }
    }

    private func fitRect(_ image: CGSize, in container: CGSize) -> CGRect {
        let s = min(container.width / image.width, container.height / image.height)
        let size = CGSize(width: image.width * s, height: image.height * s)
        return CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}
