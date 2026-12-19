import PhotosUI
import SwiftUI

private struct EditorState {
    let base: UIImage
    let adj: PhotoAdjustments
    let hasAlpha: Bool
}

enum EditTool: String, CaseIterable, Identifiable {
    case adjust = "Ajustes", filters = "Filtros", crop = "Recortar", retouch = "Borrar", portrait = "Retrato", background = "Fondo"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .adjust: return "slider.horizontal.3"
        case .filters: return "camera.filters"
        case .crop: return "crop.rotate"
        case .retouch: return "bandage"
        case .portrait: return "person.crop.rectangle"
        case .background: return "photo.on.rectangle"
        }
    }
}

/// Renderiza la vista previa en segundo plano, descartando peticiones intermedias (sliders fluidos).
final class PreviewRenderer: ObservableObject {
    @Published var image: UIImage?
    private let queue = DispatchQueue(label: "prolens.preview", qos: .userInitiated)
    private var pending: (UIImage, PhotoAdjustments)?
    private var running = false

    func request(_ source: UIImage, _ adj: PhotoAdjustments) {
        pending = (source, adj)
        if !running { next() }
    }

    private func next() {
        guard let job = pending else { running = false; return }
        pending = nil
        running = true
        queue.async {
            let out = ImageEngine.render(job.1, image: job.0)
            DispatchQueue.main.async {
                self.image = out
                self.next()
            }
        }
    }
}

/// Editor de fotos: ajustes, filtros, recorte, borrar objetos, retrato y fondo. Todo en el iPhone.
struct PhotoEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var renderer = PreviewRenderer()
    private let originalProxy: UIImage

    @State private var base: UIImage
    @State private var proxy: UIImage
    @State private var adj = PhotoAdjustments()
    @State private var hasAlpha = false
    @State private var history: [EditorState] = []
    @State private var tool: EditTool = .adjust
    @State private var kind: AdjustKind = .exposure
    @State private var busy: String?
    @State private var message: String?
    @State private var showOriginal = false
    @State private var share: ShareItem?
    @State private var lookThumbs: [FilmLook: UIImage] = [:]

    // Recorte
    @State private var geo = CropGeometry()
    @State private var aspect: CropAspect = .free
    @State private var cropSource: UIImage?
    @State private var geoPreview: UIImage?

    // Borrar
    @State private var eraseByTap = false
    @State private var strokes: [[CGPoint]] = []
    @State private var drawing = false
    @State private var brush: CGFloat = 0.05
    @State private var subjects: ImageEngine.Subjects?
    @State private var subjectsFor: UIImage?

    // Retrato
    @State private var portraitSource: UIImage?
    @State private var portraitSubjects: ImageEngine.Subjects?
    @State private var portraitBlur = 0.0

    // Fondo
    @State private var bgItem: PhotosPickerItem?
    @State private var bgColor = Color(red: 0.93, green: 0.93, blue: 0.95)

    init(original: UIImage) {
        let b = ImageEngine.normalize(original)
        let p = ImageEngine.normalize(b, maxEdge: 1600)
        originalProxy = p
        _base = State(initialValue: b)
        _proxy = State(initialValue: p)
    }

    private var shownImage: UIImage {
        if tool == .crop { return geoPreview ?? proxy }
        if showOriginal { return originalProxy }
        return renderer.image ?? proxy
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            canvas
            panel
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .frame(height: 150, alignment: .top)
            toolBar
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .onAppear { refresh() }
        .onChange(of: adj) { _, _ in refresh() }
        .onChange(of: tool) { old, new in leave(old); enter(new) }
        .onChange(of: [Double(geo.turns), geo.flip ? 1 : 0, geo.angle]) { _, _ in updateGeoPreview() }
        .onChange(of: bgItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    await replaceBackground(.image(img), transparent: false)
                }
                bgItem = nil
            }
        }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
    }

    // MARK: Barra superior

    private var topBar: some View {
        HStack(spacing: 18) {
            Button { dismiss() } label: { Image(systemName: "xmark") }
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(history.isEmpty || busy != nil)
            Spacer()
            Text("Antes")
                .font(.caption.bold())
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(showOriginal ? Color.yellow : Color.white.opacity(0.15), in: Capsule())
                .foregroundStyle(showOriginal ? .black : .white)
                .onLongPressGesture(minimumDuration: 0, maximumDistance: 60, perform: {},
                                    onPressingChanged: { showOriginal = $0 })
            Button {
                pushHistory()
                var a = ImageEngine.autoAdjustments(for: proxy)
                a.look = adj.look
                a.lookAmount = adj.lookAmount
                adj = a
                tool = .adjust
            } label: { Image(systemName: "wand.and.rays") }
            Button { Task { await shareImage() } } label: { Image(systemName: "square.and.arrow.up") }
            Button("Guardar") { Task { await save() } }
                .font(.headline).foregroundStyle(.yellow)
        }
        .font(.system(size: 18))
        .padding(.horizontal, 16)
        .frame(height: 48)
        .disabled(busy != nil)
    }

    // MARK: Lienzo

    private var canvas: some View {
        GeometryReader { g in
            let img = shownImage
            let frame = aspectFitRect(img.size, in: g.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: g.size.width, height: g.size.height)
                if tool == .crop {
                    CropBox(rect: $geo.rect, ratio: aspect.ratio(original: img.size), imageSize: img.size, frame: frame)
                }
                if tool == .retouch { retouchOverlay(frame: frame) }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .padding(tool == .crop ? 18 : 0)
        .overlay {
            if let busy {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(busy).font(.subheadline)
                }
                .padding(18)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .overlay(alignment: .bottom) {
            if let message { Banner(text: message, color: .black) { self.message = nil }.padding(10) }
        }
    }

    private func norm(_ p: CGPoint, _ frame: CGRect) -> CGPoint {
        CGPoint(x: min(max((p.x - frame.minX) / frame.width, 0), 1),
                y: min(max((p.y - frame.minY) / frame.height, 0), 1))
    }

    private func denorm(_ p: CGPoint, _ frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + p.x * frame.width, y: frame.minY + p.y * frame.height)
    }

    @ViewBuilder private func retouchOverlay(frame: CGRect) -> some View {
        if eraseByTap {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { loc in Task { await removeObject(at: norm(loc, frame)) } }
        } else {
            Canvas { ctx, _ in
                for s in strokes where !s.isEmpty {
                    var path = Path()
                    path.move(to: denorm(s[0], frame))
                    for pt in s.dropFirst() { path.addLine(to: denorm(pt, frame)) }
                    if s.count == 1 { path.addLine(to: denorm(CGPoint(x: s[0].x + 0.001, y: s[0].y), frame)) }
                    ctx.stroke(path, with: .color(.red.opacity(0.5)),
                               style: StrokeStyle(lineWidth: brush * frame.width, lineCap: .round, lineJoin: .round))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let n = norm(v.location, frame)
                        if !drawing {
                            drawing = true
                            strokes.append([n])
                        } else if !strokes.isEmpty {
                            strokes[strokes.count - 1].append(n)
                        }
                    }
                    .onEnded { _ in drawing = false }
            )
        }
    }

    // MARK: Paneles

    @ViewBuilder private var panel: some View {
        switch tool {
        case .adjust: adjustPanel
        case .filters: filtersPanel
        case .crop: cropPanel
        case .retouch: retouchPanel
        case .portrait: portraitPanel
        case .background: backgroundPanel
        }
    }

    private func binding(_ k: AdjustKind) -> Binding<Double> {
        Binding(get: { adj[keyPath: k.key] }, set: { adj[keyPath: k.key] = $0 })
    }

    private var adjustPanel: some View {
        VStack(spacing: 8) {
            HStack {
                Text(kind.rawValue).font(.subheadline.bold())
                Spacer()
                Text("\(Int((adj[keyPath: kind.key] * 100).rounded()))")
                    .monospacedDigit().foregroundStyle(.yellow)
                Button("Restablecer") { pushHistory(); adj[keyPath: kind.key] = 0 }
                    .font(.caption)
                    .disabled(adj[keyPath: kind.key] == 0)
            }
            Slider(value: binding(kind), in: kind.range, onEditingChanged: { editing in if editing { pushHistory() } })
                .tint(.yellow)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(AdjustKind.allCases) { k in
                        Button { kind = k } label: {
                            VStack(spacing: 4) {
                                Image(systemName: k.icon)
                                    .font(.system(size: 16))
                                    .frame(width: 40, height: 40)
                                    .background(Circle().stroke(adj[keyPath: k.key] != 0 ? Color.yellow : Color.white.opacity(0.3), lineWidth: 1.5))
                                Text(k.rawValue).font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(kind == k ? .yellow : .white.opacity(0.8))
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private func lookButton(_ l: FilmLook) -> some View {
        Button {
            pushHistory()
            adj.look = l
            adj.lookAmount = 1
        } label: {
            VStack(spacing: 4) {
                Image(uiImage: lookThumbs[l] ?? proxy)
                    .resizable().scaledToFill()
                    .frame(width: 62, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(adj.look == l ? Color.yellow : .clear, lineWidth: 2.5))
                Text(l.rawValue).font(.system(size: 10, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(adj.look == l ? .yellow : .white)
            }
            .frame(width: 66)
        }
    }

    private var filtersPanel: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    lookButton(.none)
                    FilterGroupLabel(text: "MEJORAR")
                    ForEach(FilmLook.enhancements) { lookButton($0) }
                    FilterGroupLabel(text: "PELÍCULA")
                    ForEach(FilmLook.films) { lookButton($0) }
                }
            }
            if adj.look != .none {
                HStack {
                    Text("Intensidad").font(.caption)
                    Slider(value: $adj.lookAmount, in: 0...1, onEditingChanged: { e in if e { pushHistory() } })
                        .tint(.yellow)
                }
            }
        }
    }

    private var cropPanel: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "level").font(.caption)
                Slider(value: $geo.angle, in: -15...15).tint(.yellow)
                Text(String(format: "%+.0f°", geo.angle)).font(.caption.monospacedDigit()).frame(width: 40)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropAspect.allCases) { a in
                        Button(a.rawValue) { aspect = a; resetCropRect() }
                            .font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(aspect == a ? Color.yellow : Color.white.opacity(0.12), in: Capsule())
                            .foregroundStyle(aspect == a ? .black : .white)
                    }
                }
            }
            HStack(spacing: 18) {
                Button { geo.turns += 1; resetCropRect() } label: { Image(systemName: "rotate.right") }
                Button { geo.flip.toggle() } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                Button("Restablecer") { geo = CropGeometry(); aspect = .free }
                    .font(.caption)
                Spacer()
                Button("Aplicar") { Task { await applyCrop() } }
                    .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
            }
            .font(.system(size: 18))
        }
    }

    private var retouchPanel: some View {
        VStack(spacing: 10) {
            Picker("", selection: $eraseByTap) {
                Text("Pintar lo que sobra").tag(false)
                Text("Tocar un objeto").tag(true)
            }
            .pickerStyle(.segmented)
            if eraseByTap {
                Text("Toca una persona u objeto y desaparecerá. Funciona mejor con objetos pequeños sobre fondos sencillos.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack {
                    Image(systemName: "paintbrush.pointed").font(.caption)
                    Slider(value: $brush, in: 0.015...0.15).tint(.yellow)
                    Button("Limpiar") { strokes = [] }.font(.caption).disabled(strokes.isEmpty)
                    Button("Borrar") { Task { await applyErase() } }
                        .buttonStyle(.borderedProminent).tint(.red)
                        .disabled(strokes.isEmpty)
                }
                Text("Pinta encima de lo que quieras quitar (cables, manchas, personas al fondo).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var portraitPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Desenfoca el fondo como una cámara réflex. Mueve la barra y suelta para ver el resultado.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Image(systemName: "circle")
                Slider(value: $portraitBlur, in: 0...40, onEditingChanged: { editing in
                    if !editing { Task { await applyPortrait() } }
                })
                .tint(.yellow)
                Image(systemName: "circle.dotted")
            }
        }
    }

    private var backgroundPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Detecta a la persona u objeto principal y cambia todo lo demás.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                bgButton("Quitar", icon: "scissors") { Task { await replaceBackground(.transparent, transparent: true) } }
                bgButton("Blanco", icon: "square.fill") { Task { await replaceBackground(.color(.white), transparent: false) } }
                bgButton("Negro", icon: "square.fill") { Task { await replaceBackground(.color(.black), transparent: false) } }
                PhotosPicker(selection: $bgItem, matching: .images) {
                    VStack(spacing: 4) {
                        Image(systemName: "photo").font(.system(size: 18))
                        Text("Foto").font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            HStack {
                ColorPicker("Otro color", selection: $bgColor, supportsOpacity: false).font(.caption)
                Button("Usar color") { Task { await replaceBackground(.color(UIColor(bgColor)), transparent: false) } }
                    .font(.caption.bold())
            }
        }
    }

    private func bgButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var toolBar: some View {
        HStack {
            ForEach(EditTool.allCases) { t in
                Button { tool = t } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon).font(.system(size: 19))
                        Text(t.rawValue).font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(tool == t ? .yellow : .white.opacity(0.7))
                }
            }
        }
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.06))
        .disabled(busy != nil)
    }

    // MARK: Estado e historial

    private func refresh() { renderer.request(proxy, adj) }

    private func setBase(_ img: UIImage) {
        base = img
        proxy = ImageEngine.normalize(img, maxEdge: 1600)
        refresh()
    }

    private func pushHistory() {
        history.append(EditorState(base: base, adj: adj, hasAlpha: hasAlpha))
        if history.count > 10 { history.removeFirst() }
    }

    private func commit(_ img: UIImage, alpha: Bool? = nil) {
        pushHistory()
        setBase(img)
        if let alpha { hasAlpha = alpha }
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        portraitSource = nil
        portraitBlur = 0
        if last.base !== base { setBase(last.base) }
        adj = last.adj
        hasAlpha = last.hasAlpha
    }

    private func leave(_ t: EditTool) {
        switch t {
        case .crop:
            geo = CropGeometry(); aspect = .free; geoPreview = nil; cropSource = nil
        case .retouch:
            strokes = []
        case .portrait:
            portraitSource = nil; portraitSubjects = nil; portraitBlur = 0
        default:
            break
        }
    }

    private func enter(_ t: EditTool) {
        switch t {
        case .crop:
            cropSource = ImageEngine.normalize(renderer.image ?? proxy, maxEdge: 1000)
            resetCropRect()
            updateGeoPreview()
        case .filters:
            makeLookThumbs()
        default:
            break
        }
    }

    // MARK: Filtros

    private func makeLookThumbs() {
        let small = ImageEngine.normalize(proxy, maxEdge: 160)
        Task {
            let thumbs: [FilmLook: UIImage] = await Task.detached {
                var out: [FilmLook: UIImage] = [:]
                for l in FilmLook.allCases {
                    var a = PhotoAdjustments()
                    a.look = l
                    out[l] = ImageEngine.render(a, image: small)
                }
                return out
            }.value
            lookThumbs = thumbs
        }
    }

    // MARK: Recorte

    private func updateGeoPreview() {
        guard tool == .crop, let src = cropSource else { return }
        geoPreview = ImageEngine.orientedImage(src, turns: geo.turns, flip: geo.flip, angle: geo.angle)
    }

    private func resetCropRect() {
        let s = proxy.size
        let oriented = geo.turns % 2 == 0 ? s : CGSize(width: s.height, height: s.width)
        guard let ratio = aspect.ratio(original: oriented) else {
            geo.rect = CGRect(x: 0, y: 0, width: 1, height: 1)
            return
        }
        let rn = ratio * oriented.height / max(oriented.width, 1)
        var w: CGFloat = 1, h: CGFloat = 1 / rn
        if h > 1 { h = 1; w = rn }
        geo.rect = CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }

    private func applyCrop() async {
        let g = geo
        let src = base
        guard g != CropGeometry() else { tool = .adjust; return }
        busy = "Aplicando…"
        let out = await Task.detached { ImageEngine.applyGeometry(g, to: src) }.value
        busy = nil
        if let out { commit(out) } else { message = "No se pudo recortar" }
        tool = .adjust
    }

    // MARK: Borrar

    private func applyErase() async {
        guard !strokes.isEmpty else { return }
        let src = base
        let s = strokes
        let w = brush
        busy = "Borrando…"
        let out: UIImage? = await Task.detached {
            let size = CGSize(width: src.size.width * src.scale, height: src.size.height * src.scale)
            guard let m = ImageEngine.brushMask(strokes: s, width: w, imageSize: size) else { return nil }
            return Inpainter.inpaint(image: src, mask: m)
        }.value
        busy = nil
        strokes = []
        if let out { commit(out) } else { message = "No se pudo borrar" }
    }

    private func currentSubjects() async -> ImageEngine.Subjects? {
        let src = base
        if let subjects, subjectsFor === src { return subjects }
        let s = await Task.detached { try? ImageEngine.subjects(in: src) }.value
        subjects = s
        subjectsFor = src
        return s
    }

    private func removeObject(at p: CGPoint) async {
        busy = "Buscando el objeto…"
        defer { busy = nil }
        guard let s = await currentSubjects() else {
            message = "No encontré objetos separados. Usa «Pintar lo que sobra»."
            return
        }
        let label = ImageEngine.label(at: p, in: s)
        guard label != 0 else {
            message = "Ahí no hay un objeto separado. Píntalo con el pincel."
            return
        }
        busy = "Borrando…"
        let src = base
        let out: UIImage? = await Task.detached {
            guard let m = ImageEngine.mask(for: IndexSet(integer: label), in: s),
                  let cg = ImageEngine.context.createCGImage(m, from: m.extent) else { return nil }
            return Inpainter.inpaint(image: src, mask: cg)
        }.value
        if let out { commit(out) } else { message = "No se pudo borrar" }
    }

    // MARK: Retrato y fondo

    private func applyPortrait() async {
        let first = portraitSource == nil
        if first {
            portraitSource = base
            portraitSubjects = nil
        }
        guard let src = portraitSource else { return }
        busy = "Desenfocando el fondo…"
        defer { busy = nil }
        if portraitSubjects == nil {
            portraitSubjects = await Task.detached { try? ImageEngine.subjects(in: src) }.value
        }
        guard let s = portraitSubjects else {
            message = "No encontré una persona u objeto principal"
            portraitSource = nil
            portraitBlur = 0
            return
        }
        let amount = portraitBlur
        var out: UIImage? = src
        if amount >= 1 {
            out = await Task.detached { ImageEngine.replaceBackground(of: src, with: .blur(amount), subjects: s) }.value
        }
        guard let out else { message = "No se pudo aplicar el retrato"; return }
        if first { pushHistory() }
        setBase(out)
    }

    private func replaceBackground(_ bg: ImageEngine.Background, transparent: Bool) async {
        busy = "Cambiando el fondo…"
        defer { busy = nil }
        guard let s = await currentSubjects() else {
            message = "No encontré una persona u objeto principal"
            return
        }
        let src = base
        let out = await Task.detached { ImageEngine.replaceBackground(of: src, with: bg, subjects: s) }.value
        if let out { commit(out, alpha: transparent) } else { message = "No se pudo cambiar el fondo" }
    }

    // MARK: Exportar

    private func renderFinal() async -> UIImage {
        let a = adj
        let src = base
        return await Task.detached { ImageEngine.render(a, image: src) }.value
    }

    private func save() async {
        busy = "Guardando…"
        let out = await renderFinal()
        let ok = await PhotoLibrary.save(image: out, png: hasAlpha)
        busy = nil
        message = ok ? "Guardada en Fotos como copia nueva" : "No se pudo guardar. Revisa el permiso de Fotos."
    }

    private func shareImage() async {
        busy = "Preparando…"
        let out = await renderFinal()
        busy = nil
        if hasAlpha, let png = out.pngData() {
            share = ShareItem(items: [png])
        } else {
            share = ShareItem(items: [out])
        }
    }
}

/// Marco de recorte con esquinas arrastrables y cuadrícula de tercios.
struct CropBox: View {
    @Binding var rect: CGRect
    let ratio: CGFloat?
    let imageSize: CGSize
    let frame: CGRect
    @State private var start: CGRect?

    private var normalizedRatio: CGFloat? {
        ratio.map { $0 * imageSize.height / max(imageSize.width, 1) }
    }

    var body: some View {
        let r = CGRect(x: frame.minX + rect.minX * frame.width, y: frame.minY + rect.minY * frame.height,
                       width: rect.width * frame.width, height: rect.height * frame.height)
        ZStack(alignment: .topLeading) {
            Path { p in
                p.addRect(frame)
                p.addRect(r)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            Path { p in
                p.addRect(r)
                for i in 1...2 {
                    let x = r.minX + r.width * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    let y = r.minY + r.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }
            .stroke(Color.white.opacity(0.85), lineWidth: 1)
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .frame(width: max(r.width - 40, 1), height: max(r.height - 40, 1))
                .position(x: r.midX, y: r.midY)
                .gesture(DragGesture().onChanged { v in move(v.translation) }.onEnded { _ in start = nil })
            ForEach(0..<4, id: \.self) { i in
                Circle()
                    .fill(Color.white)
                    .frame(width: 18, height: 18)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .position(corner(i, r))
                    .gesture(DragGesture().onChanged { v in resize(i, v.translation) }.onEnded { _ in start = nil })
            }
        }
    }

    private func corner(_ i: Int, _ r: CGRect) -> CGPoint {
        switch i {
        case 0: return CGPoint(x: r.minX, y: r.minY)
        case 1: return CGPoint(x: r.maxX, y: r.minY)
        case 2: return CGPoint(x: r.minX, y: r.maxY)
        default: return CGPoint(x: r.maxX, y: r.maxY)
        }
    }

    private func move(_ t: CGSize) {
        if start == nil { start = rect }
        guard let s = start, frame.width > 0, frame.height > 0 else { return }
        let x = min(max(s.minX + t.width / frame.width, 0), 1 - s.width)
        let y = min(max(s.minY + t.height / frame.height, 0), 1 - s.height)
        rect = CGRect(x: x, y: y, width: s.width, height: s.height)
    }

    private func resize(_ i: Int, _ t: CGSize) {
        if start == nil { start = rect }
        guard let s = start, frame.width > 0, frame.height > 0 else { return }
        let left = i == 0 || i == 2
        let top = i == 0 || i == 1
        let anchor = CGPoint(x: left ? s.maxX : s.minX, y: top ? s.maxY : s.minY)
        let px = min(max((left ? s.minX : s.maxX) + t.width / frame.width, 0), 1)
        let py = min(max((top ? s.minY : s.maxY) + t.height / frame.height, 0), 1)
        var w = max(left ? anchor.x - px : px - anchor.x, 0.08)
        var h = max(top ? anchor.y - py : py - anchor.y, 0.08)
        if let rn = normalizedRatio {
            if w / h > rn { w = h * rn } else { h = w / rn }
        }
        let x = left ? anchor.x - w : anchor.x
        let y = top ? anchor.y - h : anchor.y
        let out = CGRect(x: x, y: y, width: w, height: h).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        if !out.isNull, out.width > 0.02, out.height > 0.02 { rect = out }
    }
}
