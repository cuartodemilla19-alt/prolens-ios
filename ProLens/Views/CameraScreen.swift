import Combine
import PhotosUI
import SwiftUI

struct CameraScreen: View {
    @EnvironmentObject var camera: CameraService
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var analyzerProxy = AnalyzerProxy.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedParam: ManualParameter?
    @State private var focusPoint: CGPoint?
    @State private var showSettings = false
    @State private var showFilters = false
    @State private var editorImage: EditorInput?
    @State private var pickerItem: PhotosPickerItem?

    @State private var privacyImage: EditorInput?
    @State private var privacyItem: PhotosPickerItem?
    @State private var showGallery = false
    @State private var showScanner = false
    @State private var zooming = false

    private var modes: [CaptureMode] {
        DualCameraService.isSupported ? CaptureMode.allCases : CaptureMode.allCases.filter { $0 != .dual }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !camera.authorized {
                permissionView
            } else {
                VStack(spacing: 0) {
                    topBar
                    viewfinder
                    Spacer(minLength: 4)
                    if showFilters { FilterStrip(look: $camera.look).padding(.bottom, 6) }
                    modePanel.padding(.horizontal, 8)
                    if camera.mode == .photo || camera.mode == .video { lensRow.padding(.top, 8) }
                    modeRow.padding(.top, 8)
                    bottomBar.padding(.vertical, 10)
                }
            }
        }
        .onAppear {
            analyzerProxy.bind(camera.analyzer)
            camera.start()
            syncAnalyzer()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { camera.start() } else if phase == .background { camera.stop() }
        }
        .onChange(of: settings.focusPeaking) { _, _ in syncAnalyzer() }
        .onChange(of: settings.zebra) { _, _ in syncAnalyzer() }
        .onChange(of: settings.showHistogram) { _, _ in syncAnalyzer() }
        .onChange(of: settings.proMode) { _, pro in
            syncAnalyzer()
            if !pro { selectedParam = nil; camera.resetToAuto() }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    editorImage = EditorInput(image: img)
                }
                pickerItem = nil
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView().environmentObject(camera).environmentObject(settings)
        }
        .onChange(of: privacyItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    privacyImage = EditorInput(image: img)
                }
                privacyItem = nil
            }
        }
        .fullScreenCover(item: $editorImage) { input in
            PhotoEditorView(original: input.image)
        }
        .fullScreenCover(item: $privacyImage) { input in
            PrivacyEditorView(original: input.image)
        }
        .fullScreenCover(isPresented: $showGallery) {
            GalleryView().environmentObject(camera)
        }
        .fullScreenCover(isPresented: $showScanner, onDismiss: { camera.start() }) {
            ScannerHub()
        }
        .fullScreenCover(isPresented: Binding(get: { !settings.onboarded }, set: { settings.onboarded = !$0 })) {
            OnboardingView().environmentObject(settings)
        }
    }

    private func syncAnalyzer() {
        // Las asistencias técnicas solo se muestran en modo Pro.
        let pro = settings.proMode
        camera.analyzer.setOptions(histogram: pro && settings.showHistogram,
                                   peaking: pro && settings.focusPeaking,
                                   zebra: pro && settings.zebra)
    }

    // MARK: Barra superior

    private var topBar: some View {
        HStack(spacing: 16) {
            if camera.mode == .photo {
                Button { camera.flash = FlashOption.allCases[(FlashOption.allCases.firstIndex(of: camera.flash)! + 1) % 3] } label: {
                    Image(systemName: camera.flash.icon).foregroundStyle(camera.flash == .off ? .white : .yellow)
                }
                Button {
                    camera.timer = TimerOption.allCases[(TimerOption.allCases.firstIndex(of: camera.timer)! + 1) % 3]
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "timer")
                        if camera.timer != .off { Text(camera.timer.label).font(.system(size: 11, weight: .bold)) }
                    }
                    .foregroundStyle(camera.timer == .off ? .white : .yellow)
                }
            }
            Button { withAnimation { showFilters.toggle() } } label: {
                Image(systemName: "camera.filters").foregroundStyle(camera.look == .none ? .white : .yellow)
            }
            if settings.proMode && camera.mode == .photo {
                Menu {
                    ForEach(CaptureFormat.allCases) { f in
                        Button { camera.format = f } label: {
                            if camera.format == f { Label(f.rawValue, systemImage: "checkmark") } else { Text(f.rawValue) }
                        }
                        .disabled((f == .proRAW && !camera.supportsProRAW) || (f.needsRaw && !camera.supportsRAW && camera.format != .proRAW))
                    }
                    Toggle("Varias exposiciones (bracketing)", isOn: $camera.bracketing)
                    Toggle("Linterna", isOn: Binding(get: { camera.torch }, set: { _ in camera.toggleTorch() }))
                } label: {
                    Text(camera.format.rawValue)
                        .font(.system(size: 11, weight: .heavy))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white, lineWidth: 1))
                }
            }
            Spacer()
            // Interruptor Auto / Pro
            Button { withAnimation(.snappy) { settings.proMode.toggle() } } label: {
                Text(settings.proMode ? "PRO" : "AUTO")
                    .font(.system(size: 12, weight: .heavy))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(settings.proMode ? Color.yellow : Color.white.opacity(0.18), in: Capsule())
                    .foregroundStyle(settings.proMode ? .black : .white)
            }
            Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
        }
        .font(.system(size: 18))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    // MARK: Visor

    @ViewBuilder private var viewfinder: some View {
        if camera.mode == .dual {
            DualViewfinder(dual: camera.dual, flash: camera.flashScreen)
        } else {
            singleViewfinder
        }
    }

    private var singleViewfinder: some View {
        ZStack {
            CameraPreview(camera: camera, onTap: { p in
                focusPoint = p
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if focusPoint == p { focusPoint = nil } }
            }, onZooming: { z in withAnimation(.easeOut(duration: 0.2)) { zooming = z } })
            if camera.look != .none {
                FilteredPreview().allowsHitTesting(false)
            }
            if let overlay = analyzerProxy.overlay, settings.proMode {
                Image(decorative: overlay, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .allowsHitTesting(false)
            }
            GridOverlay(style: settings.grid)
            if settings.showLevel { LevelIndicator() }
            if let p = focusPoint { FocusSquare().position(p).id("\(p.x)-\(p.y)") }

            VStack {
                HStack(alignment: .top) {
                    if settings.proMode && settings.showHistogram { HistogramView(histogram: analyzerProxy.histogram) }
                    Spacer()
                    if camera.isRecording { RecordingBadge(seconds: camera.recordingSeconds) }
                    if settings.proMode && !camera.autoExposure {
                        ExposureMeter(offset: camera.meterOffset).padding(.trailing, 34).padding(.top, 8)
                    }
                }
                Spacer()
                if camera.look != .none {
                    Text(camera.look.rawValue).font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.45), in: Capsule())
                }
                if let msg = camera.message { Banner(text: msg, color: .black) { camera.message = nil } }
            }
            .padding(8)

            if zooming {
                ZoomIndicator(zoom: camera.displayZoom).allowsHitTesting(false).transition(.opacity)
            }
            if camera.countdown > 0 {
                Text("\(camera.countdown)").font(.system(size: 96, weight: .thin)).foregroundStyle(.white)
            }
            if let p = camera.longProgress {
                VStack(spacing: 8) {
                    ProgressView(value: min(p, 1)).tint(.yellow).frame(width: 160)
                    Text(p >= 1 ? "Procesando…" : "No muevas el iPhone…").font(.headline)
                }
                .padding(16)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
            }
            if camera.flashScreen { Color.black.allowsHitTesting(false) }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipped()
    }

    // MARK: Paneles según el modo

    @ViewBuilder private var modePanel: some View {
        switch camera.mode {
        case .photo, .video:
            if settings.proMode {
                ManualControls(selected: $selectedParam)
            } else {
                Text(camera.mode == .photo ? "Toca para enfocar · desliza un dedo ↑↓ para hacer zoom"
                                           : "Toca para enfocar · desliza ↑↓ para zoom · botón rojo para grabar")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        case .longExposure:
            LongExposurePanel()
        case .dual:
            DualPanel(dual: camera.dual)
        }
    }

    private var lensRow: some View {
        HStack(spacing: 10) {
            ForEach(camera.availableLenses) { lens in
                Button { camera.select(lens: lens) } label: {
                    Group {
                        if lens == .front {
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                        } else {
                            Text(camera.lens == lens ? Formatters.zoom(camera.displayZoom) : camera.lensLabel(lens) + "x")
                        }
                    }
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(.white.opacity(camera.lens == lens ? 0.25 : 0.1)))
                    .foregroundStyle(camera.lens == lens ? .yellow : .white)
                }
            }
        }
    }

    private var modeRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(modes) { m in
                    Button(m.rawValue) { camera.setMode(m) }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(camera.mode == m ? .yellow : .white.opacity(0.7))
                }
                Button("ESCÁNER") {
                    camera.stop()
                    showScanner = true
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
                .disabled(camera.isRecording || camera.dual.isRecording)
            }
            .padding(.horizontal, 24)
        }
        .frame(height: 22)
    }

    private var bottomBar: some View {
        ZStack {
            ShutterButton(camera: camera, dual: camera.dual)
            HStack {
                Button { showGallery = true } label: {
                    Group {
                        if let t = camera.lastThumbnail {
                            Image(uiImage: t).resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo.on.rectangle").font(.system(size: 20))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.white.opacity(0.1))
                        }
                    }
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Spacer()
                HStack(spacing: 14) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        VStack(spacing: 3) {
                            Image(systemName: "slider.horizontal.3").font(.system(size: 20))
                            Text("Editar").font(.system(size: 10, weight: .semibold))
                        }
                        .frame(width: 46, height: 54)
                    }
                    PhotosPicker(selection: $privacyItem, matching: .images) {
                        VStack(spacing: 3) {
                            Image(systemName: "lock.shield").font(.system(size: 20))
                            Text("Privado").font(.system(size: 10, weight: .semibold))
                        }
                        .frame(width: 46, height: 54)
                    }
                }
                .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 20)
    }

    private var permissionView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill").font(.largeTitle)
            Text("ProLens necesita acceso a la cámara").font(.headline)
            Button("Abrir Ajustes") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
    }

}

// MARK: - Piezas

struct EditorInput: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct Banner: View {
    let text: String
    let color: Color
    let close: () -> Void
    var body: some View {
        Text(text).font(.footnote).padding(10)
            .frame(maxWidth: .infinity)
            .background(color.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
            .onTapGesture(perform: close)
            .task { try? await Task.sleep(for: .seconds(4)); close() }
    }
}

struct RecordingBadge: View {
    let seconds: Int
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.black.opacity(0.5), in: Capsule())
    }
}

struct ShutterButton: View {
    @ObservedObject var camera: CameraService
    @ObservedObject var dual: DualCameraService

    private var isVideo: Bool { camera.mode == .video || (camera.mode == .dual && camera.dualVideo) }
    private var recording: Bool { camera.isRecording || dual.isRecording }

    var body: some View {
        Button { camera.shutterPressed() } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                if isVideo {
                    RoundedRectangle(cornerRadius: recording ? 6 : 31)
                        .fill(.red)
                        .frame(width: recording ? 30 : 62, height: recording ? 30 : 62)
                } else if camera.mode == .longExposure {
                    Circle().fill(camera.longProgress == nil ? Color.white : Color.gray).frame(width: 62, height: 62)
                    Image(systemName: "hourglass").foregroundStyle(.black)
                } else {
                    Circle().fill(camera.isCapturing ? .gray : .white).frame(width: 62, height: 62)
                }
            }
            .animation(.spring(duration: 0.25), value: recording)
        }
    }
}

struct FilterStrip: View {
    @Binding var look: FilmLook
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                item(.none)
                FilterGroupLabel(text: "MEJORAR")
                ForEach(FilmLook.enhancements) { item($0) }
                FilterGroupLabel(text: "PELÍCULA")
                ForEach(FilmLook.films) { item($0) }
            }
            .padding(.horizontal, 16)
        }
    }

    private func item(_ f: FilmLook) -> some View {
        Button { look = f } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(LinearGradient(colors: f.swatch.map { Color($0) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                    .overlay(Circle().stroke(look == f ? Color.yellow : .clear, lineWidth: 3))
                Text(f.rawValue).font(.system(size: 10, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(look == f ? .yellow : .white)
            }
            .frame(width: 58)
        }
    }
}

struct LongExposurePanel: View {
    @EnvironmentObject var camera: CameraService
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(LongExposureStyle.allCases) { s in
                    Button { camera.longStyle = s } label: {
                        VStack(spacing: 3) {
                            Image(systemName: s.icon).font(.system(size: 18))
                            Text(s.rawValue).font(.system(size: 10, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(camera.longStyle == s ? Color.yellow.opacity(0.25) : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(camera.longStyle == s ? .yellow : .white)
                    }
                }
            }
            HStack {
                Text(camera.longStyle.hint).font(.caption2).foregroundStyle(.white.opacity(0.7))
                Spacer()
                ForEach([1.0, 3.0, 5.0], id: \.self) { d in
                    Button("\(Int(d))s") { camera.longDuration = d }
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(camera.longDuration == d ? Color.yellow : Color.white.opacity(0.15), in: Capsule())
                        .foregroundStyle(camera.longDuration == d ? .black : .white)
                }
            }
        }
    }
}

struct DualPanel: View {
    @EnvironmentObject var camera: CameraService
    @ObservedObject var dual: DualCameraService
    var body: some View {
        HStack {
            Picker("", selection: $camera.dualVideo) {
                Text("Video").tag(true)
                Text("Foto").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(width: 160)
            .disabled(dual.isRecording)
            Spacer()
            Button { dual.setFrontIsMain(!dual.frontIsMain) } label: {
                Label("Intercambiar", systemImage: "rectangle.2.swap").font(.caption.bold())
            }
            .buttonStyle(.bordered).tint(.white)
        }
    }
}

struct DualViewfinder: View {
    @ObservedObject var dual: DualCameraService
    let flash: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                FilteredPreview()
                VStack {
                    HStack {
                        Spacer()
                        if dual.isRecording { RecordingBadge(seconds: dual.recordingSeconds) }
                    }
                    Spacer()
                    Text("Arrastra el recuadro pequeño para moverlo").font(.caption2)
                        .padding(6).background(.black.opacity(0.4), in: Capsule())
                    if let m = dual.message { Banner(text: m, color: .black) { dual.message = nil } }
                }
                .padding(8)
                if flash { Color.black.allowsHitTesting(false) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8).onChanged { g in
                dual.pipCenter = CGPoint(x: g.location.x / geo.size.width, y: g.location.y / geo.size.height)
            })
        }
        .aspectRatio(9.0 / 16.0, contentMode: .fit)
        .clipped()
    }
}

/// Re-publica el analizador (que vive dentro de CameraService) para que SwiftUI observe sus cambios.
final class AnalyzerProxy: ObservableObject {
    static let shared = AnalyzerProxy()
    @Published var histogram = Histogram()
    @Published var overlay: CGImage?
    private var bound = false

    func bind(_ analyzer: FrameAnalyzer) {
        guard !bound else { return }
        bound = true
        analyzer.$histogram.assign(to: &$histogram)
        analyzer.$overlay.assign(to: &$overlay)
    }
}


/// Indicador grande del zoom mientras se desliza el dedo.
struct ZoomIndicator: View {
    let zoom: CGFloat
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "chevron.up").font(.system(size: 14, weight: .bold)).opacity(0.7)
            Text(Formatters.zoom(zoom))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.yellow)
            Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold)).opacity(0.7)
            Text("Arriba acerca · abajo aleja").font(.caption2)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22).padding(.vertical, 14)
        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 18))
    }
}
