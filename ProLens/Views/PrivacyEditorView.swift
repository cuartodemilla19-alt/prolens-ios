import SwiftUI

/// Edición de imágenes confidenciales (identificaciones, pasaportes, recibos):
/// oculta números, caras y códigos, añade marca de agua y exporta una copia limpia sin metadatos.
/// Todo se procesa en el iPhone; nada sale del teléfono salvo lo que tú compartas.
struct PrivacyEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private let base: UIImage
    private let proxy: UIImage
    @State private var regions: [SensitiveRegion] = []
    @State private var history: [[SensitiveRegion]] = []
    @State private var detecting = true
    @State private var style: RedactStyle = .black
    @State private var watermarkOn = true
    @State private var watermark = "Solo para verificación"
    @State private var watermarkOpacity = 0.35
    @State private var preview: UIImage?
    @State private var dragStart: CGPoint?
    @State private var dragRect: CGRect?
    @State private var showBoxes = true
    @State private var busy: String?
    @State private var message: String?
    @State private var share: ShareItem?

    init(original: UIImage) {
        let b = ImageEngine.normalize(original, maxEdge: 3000)
        base = b
        proxy = ImageEngine.normalize(b, maxEdge: 1400)
    }

    private var hiddenRects: [CGRect] { regions.filter(\.hidden).map(\.rect) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Text("Toca un recuadro amarillo para taparlo, o arrastra el dedo para tapar cualquier zona.")
                .font(.caption).foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20).padding(.bottom, 6)
            canvas
            controls.padding(14)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .overlay {
            // Pantalla de privacidad: oculta el documento en el selector de apps.
            if scenePhase != .active {
                ZStack {
                    Color.black
                    Image(systemName: "lock.fill").font(.system(size: 50))
                }
                .ignoresSafeArea()
            }
        }
        .task { await detect() }
        .onChange(of: regions) { _, _ in renderPreview() }
        .onChange(of: style) { _, _ in renderPreview() }
        .onChange(of: watermarkOn) { _, _ in renderPreview() }
        .onChange(of: watermark) { _, _ in renderPreview() }
        .onChange(of: watermarkOpacity) { _, _ in renderPreview() }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 18)) }
            Spacer()
            Label("Datos confidenciales", systemImage: "lock.shield").font(.headline)
            Spacer()
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 18)) }
                .disabled(history.isEmpty)
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
    }

    // MARK: Lienzo

    private var canvas: some View {
        GeometryReader { g in
            let frame = aspectFitRect(proxy.size, in: g.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: preview ?? proxy)
                    .resizable().scaledToFit()
                    .frame(width: g.size.width, height: g.size.height)
                if showBoxes {
                    ForEach(regions.filter { !$0.hidden }) { r in
                        let rr = screenRect(r.rect, frame)
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(color(for: r), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                            .frame(width: rr.width, height: rr.height)
                            .position(x: rr.midX, y: rr.midY)
                            .allowsHitTesting(false)
                    }
                }
                if let d = dragRect {
                    let rr = screenRect(d, frame)
                    Rectangle().fill(Color.black.opacity(0.6))
                        .overlay(Rectangle().stroke(.yellow, lineWidth: 1.5))
                        .frame(width: rr.width, height: rr.height)
                        .position(x: rr.midX, y: rr.midY)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let p = norm(v.location, frame)
                        if dragStart == nil { dragStart = norm(v.startLocation, frame) }
                        if let s = dragStart, hypot(v.translation.width, v.translation.height) > 8 {
                            dragRect = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
                        }
                    }
                    .onEnded { v in
                        if let d = dragRect, d.width > 0.01, d.height > 0.005 {
                            history.append(regions)
                            regions.append(SensitiveRegion(rect: d, kind: .manual, hidden: true))
                        } else if hypot(v.translation.width, v.translation.height) <= 8 {
                            toggle(at: norm(v.location, frame))
                        }
                        dragStart = nil
                        dragRect = nil
                    }
            )
        }
        .overlay {
            if detecting || busy != nil {
                VStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text(busy ?? "Buscando datos personales…").font(.subheadline)
                }
                .padding(16)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .overlay(alignment: .bottom) {
            if let message { Banner(text: message, color: .black) { self.message = nil }.padding(8) }
        }
    }

    private func color(for r: SensitiveRegion) -> Color {
        if r.isFace { return .cyan }
        if r.isCode { return .orange }
        return .yellow
    }

    private func norm(_ p: CGPoint, _ frame: CGRect) -> CGPoint {
        CGPoint(x: min(max((p.x - frame.minX) / frame.width, 0), 1),
                y: min(max((p.y - frame.minY) / frame.height, 0), 1))
    }

    private func screenRect(_ r: CGRect, _ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + r.minX * frame.width, y: frame.minY + r.minY * frame.height,
               width: r.width * frame.width, height: r.height * frame.height)
    }

    // MARK: Controles

    private var controls: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Números y fechas", icon: "number", filter: \.isNumber)
                    chip("Caras", icon: "face.smiling", filter: \.isFace)
                    chip("Códigos", icon: "barcode", filter: \.isCode)
                    chip("Todo el texto", icon: "text.alignleft", filter: \.isText)
                    Button { showBoxes.toggle() } label: {
                        Label(showBoxes ? "Ocultar guías" : "Ver guías", systemImage: showBoxes ? "eye.slash" : "eye")
                            .font(.caption.bold())
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                }
            }
            Picker("Estilo", selection: $style) {
                ForEach(RedactStyle.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                Toggle(isOn: $watermarkOn) { Text("Marca de agua").font(.subheadline) }
                    .toggleStyle(.switch).fixedSize()
                if watermarkOn {
                    TextField("Texto", text: $watermark)
                        .font(.subheadline)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            if watermarkOn {
                HStack {
                    Text("Visibilidad").font(.caption)
                    Slider(value: $watermarkOpacity, in: 0.15...0.8).tint(.yellow)
                }
            }
            HStack(spacing: 12) {
                Button { Task { await export(save: false) } } label: {
                    Label("Compartir", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
                Button { Task { await export(save: true) } } label: {
                    Label("Guardar copia", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(.white)
            }
            .controlSize(.large)
            Text("Se procesa sin internet. La copia se crea sin ubicación ni datos de la cámara. «Tapar» es lo más seguro.")
                .font(.caption2).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
        }
        .disabled(detecting || busy != nil)
    }

    private func chip(_ title: String, icon: String, filter: KeyPath<SensitiveRegion, Bool>) -> some View {
        let matching = regions.filter { $0[keyPath: filter] }
        let allHidden = !matching.isEmpty && matching.allSatisfy(\.hidden)
        return Button {
            guard !matching.isEmpty else { message = "No encontré \(title.lowercased()) en la imagen"; return }
            history.append(regions)
            for i in regions.indices where regions[i][keyPath: filter] { regions[i].hidden = !allHidden }
        } label: {
            Label("\(title) (\(matching.count))", systemImage: icon)
                .font(.caption.bold())
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(allHidden ? Color.yellow : Color.white.opacity(0.12), in: Capsule())
                .foregroundStyle(allHidden ? .black : .white)
        }
    }

    // MARK: Lógica

    private func detect() async {
        let img = base
        let found = await Task.detached { ImageEngine.detectSensitive(in: img) }.value
        // Por defecto se tapan los números (documento, fechas) y los códigos.
        regions = found.map { r in
            var r = r
            r.hidden = r.isNumber || r.isCode
            return r
        }
        detecting = false
        let n = regions.filter(\.hidden).count
        message = n > 0 ? "Tapé \(n) zonas con números o códigos. Revisa y ajusta." : "Toca o arrastra para tapar lo que quieras."
        renderPreview()
    }

    private func toggle(at p: CGPoint) {
        let hits = regions.indices.filter { regions[$0].rect.insetBy(dx: -0.01, dy: -0.01).contains(p) }
        guard let i = hits.min(by: { regions[$0].rect.width * regions[$0].rect.height < regions[$1].rect.width * regions[$1].rect.height }) else { return }
        history.append(regions)
        if regions[i].kind == .manual {
            regions.remove(at: i)
        } else {
            regions[i].hidden.toggle()
        }
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        regions = last
    }

    private func renderPreview() {
        let img = proxy, rects = hiddenRects, st = style
        let wm: String? = watermarkOn ? watermark : nil
        let op = watermarkOpacity
        Task {
            let out = await Task.detached {
                ImageEngine.redact(img, regions: rects, style: st, watermark: wm, watermarkOpacity: op)
            }.value
            preview = out
        }
    }

    private func export(save: Bool) async {
        busy = "Preparando copia segura…"
        let img = base, rects = hiddenRects, st = style
        let wm: String? = watermarkOn ? watermark : nil
        let op = watermarkOpacity
        let out = await Task.detached {
            ImageEngine.redact(img, regions: rects, style: st, watermark: wm, watermarkOpacity: op)
        }.value
        busy = nil
        if save {
            let ok = await PhotoLibrary.save(image: out, png: false)
            message = ok ? "Copia protegida guardada en Fotos" : "No se pudo guardar. Revisa el permiso de Fotos."
        } else {
            share = ShareItem(items: [out])
        }
    }
}
