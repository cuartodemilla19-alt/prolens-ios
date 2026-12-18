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
    @State private var editorImage: EditorInput?
    @State private var pickerItem: PhotosPickerItem?

    // Asistente IA
    @State private var advice: SceneAdvice?
    @State private var adviceLoading = false
    @State private var adviceError: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !camera.authorized {
                permissionView
            } else {
                VStack(spacing: 0) {
                    topBar
                    viewfinder
                    Spacer(minLength: 6)
                    ManualControls(selected: $selectedParam)
                        .padding(.horizontal, 8)
                    lensRow.padding(.top, 8)
                    modeRow.padding(.top, 6)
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
        .fullScreenCover(item: $editorImage) { input in
            AIEditorView(original: input.image).environmentObject(settings)
        }
    }

    private func syncAnalyzer() {
        camera.analyzer.setOptions(histogram: settings.showHistogram, peaking: settings.focusPeaking, zebra: settings.zebra)
    }

    // MARK: Barra superior

    private var topBar: some View {
        HStack(spacing: 18) {
            Button { camera.flash = FlashOption.allCases[(FlashOption.allCases.firstIndex(of: camera.flash)! + 1) % 3] } label: {
                Image(systemName: camera.flash.icon).foregroundStyle(camera.flash == .off ? .white : .yellow)
            }
            Button { camera.toggleTorch() } label: {
                Image(systemName: camera.torch ? "flashlight.on.fill" : "flashlight.off.fill")
                    .foregroundStyle(camera.torch ? .yellow : .white)
            }
            Menu {
                ForEach(CaptureFormat.allCases) { f in
                    Button {
                        camera.format = f
                    } label: {
                        if camera.format == f { Label(f.rawValue, systemImage: "checkmark") } else { Text(f.rawValue) }
                    }
                    .disabled((f == .proRAW && !camera.supportsProRAW) || (f.needsRaw && !camera.supportsRAW && camera.format != .proRAW))
                }
            } label: {
                Text(camera.format.rawValue)
                    .font(.system(size: 11, weight: .heavy))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white, lineWidth: 1))
            }
            Button {
                camera.timer = TimerOption.allCases[(TimerOption.allCases.firstIndex(of: camera.timer)! + 1) % 3]
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "timer")
                    if camera.timer != .off { Text(camera.timer.label).font(.system(size: 10, weight: .bold)) }
                }
                .foregroundStyle(camera.timer == .off ? .white : .yellow)
            }
            Button { camera.bracketing.toggle() } label: {
                Image(systemName: "square.stack.3d.up.fill").foregroundStyle(camera.bracketing ? .yellow : .white)
            }
            Spacer()
            Button { Task { await askClaude() } } label: {
                Image(systemName: adviceLoading ? "hourglass" : "sparkles").foregroundStyle(.purple)
            }
            .disabled(adviceLoading)
            Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
        }
        .font(.system(size: 17))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    // MARK: Visor

    private var viewfinder: some View {
        ZStack {
            CameraPreview(camera: camera) { p in
                focusPoint = p
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if focusPoint == p { focusPoint = nil } }
            }
            if let overlay = analyzerProxy.overlay {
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
                    if settings.showHistogram { HistogramView(histogram: analyzerProxy.histogram) }
                    Spacer()
                    if camera.isRecording { recordingBadge }
                    if !camera.autoExposure { ExposureMeter(offset: camera.meterOffset).padding(.trailing, 34).padding(.top, 8) }
                }
                Spacer()
                if let advice { AdviceCard(advice: advice, onApply: { camera.apply(advice: advice); self.advice = nil }, onClose: { self.advice = nil }) }
                if let adviceError { banner(adviceError, color: .red) { self.adviceError = nil } }
                if let msg = camera.message { banner(msg, color: .black) { camera.message = nil } }
            }
            .padding(8)

            if camera.countdown > 0 {
                Text("\(camera.countdown)").font(.system(size: 96, weight: .thin)).foregroundStyle(.white)
            }
            if camera.flashScreen { Color.black.allowsHitTesting(false) }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipped()
    }

    private var recordingBadge: some View {
        HStack(spacing: 4) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Text(String(format: "%02d:%02d", camera.recordingSeconds / 60, camera.recordingSeconds % 60))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.black.opacity(0.5), in: Capsule())
    }

    private func banner(_ text: String, color: Color, close: @escaping () -> Void) -> some View {
        Text(text).font(.footnote).padding(10)
            .frame(maxWidth: .infinity)
            .background(color.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
            .onTapGesture(perform: close)
            .task { try? await Task.sleep(for: .seconds(4)); close() }
    }

    // MARK: Lentes / modo / disparo

    private var lensRow: some View {
        HStack(spacing: 10) {
            ForEach(camera.availableLenses) { lens in
                Button { camera.select(lens: lens) } label: {
                    Text(camera.lens == lens ? Formatters.zoom(camera.displayZoom) : camera.lensLabel(lens))
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(.white.opacity(camera.lens == lens ? 0.25 : 0.1)))
                        .foregroundStyle(camera.lens == lens ? .yellow : .white)
                }
            }
        }
    }

    private var modeRow: some View {
        HStack(spacing: 24) {
            ForEach(CaptureMode.allCases) { m in
                Button(m.rawValue) { camera.setMode(m) }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(camera.mode == m ? .yellow : .white.opacity(0.7))
            }
        }
    }

    private var bottomBar: some View {
        HStack {
            Button {
                if let data = camera.lastPhotoData, let img = UIImage(data: data) { editorImage = EditorInput(image: img) }
            } label: {
                Group {
                    if let t = camera.lastThumbnail {
                        Image(uiImage: t).resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.1)
                    }
                }
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            Spacer()
            Button { camera.shutterPressed() } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                    if camera.mode == .video {
                        RoundedRectangle(cornerRadius: camera.isRecording ? 6 : 31)
                            .fill(.red)
                            .frame(width: camera.isRecording ? 30 : 62, height: camera.isRecording ? 30 : 62)
                    } else {
                        Circle().fill(camera.isCapturing ? .gray : .white).frame(width: 62, height: 62)
                    }
                }
                .animation(.spring(duration: 0.25), value: camera.isRecording)
            }
            Spacer()
            PhotosPicker(selection: $pickerItem, matching: .images) {
                VStack(spacing: 2) {
                    Image(systemName: "wand.and.stars").font(.system(size: 22))
                    Text("Editar IA").font(.system(size: 9, weight: .semibold))
                }
                .frame(width: 54, height: 54)
                .foregroundStyle(.purple)
            }
        }
        .padding(.horizontal, 28)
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

    // MARK: Claude: asistente de escena

    private func askClaude() async {
        guard let client = settings.claude else {
            adviceError = "Agrega tu API key de Anthropic en Ajustes → IA"
            return
        }
        adviceLoading = true
        defer { adviceLoading = false }
        guard let frame = await camera.analyzer.snapshot() else { adviceError = "No hay imagen del visor"; return }
        let context = CameraContext(
            iso: camera.iso, isoRange: camera.isoRange, shutter: camera.shutter, shutterRange: camera.shutterRange,
            temperature: camera.temperature, lens: camera.lensLabel(camera.lens), supportsProRAW: camera.supportsProRAW)
        do {
            advice = try await AIFeatures.sceneAdvice(client: client, frame: frame, context: context)
        } catch {
            adviceError = error.localizedDescription
        }
    }
}

struct EditorInput: Identifiable {
    let id = UUID()
    let image: UIImage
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

struct AdviceCard: View {
    let advice: SceneAdvice
    let onApply: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(advice.scene_type, systemImage: "sparkles").font(.subheadline.bold())
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark") }
            }
            Text("ISO \(Int(advice.iso)) · \(ShutterScale.label(advice.shutter_seconds)) · EV \(String(format: "%+.1f", advice.exposure_bias)) · \(Int(advice.white_balance_kelvin))K · \(advice.recommended_format)")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(.yellow)
            Text(advice.summary).font(.caption)
            Text("📐 " + advice.composition_tip).font(.caption2).foregroundStyle(.white.opacity(0.8))
            ForEach(advice.tips, id: \.self) { Text("• " + $0).font(.caption2).foregroundStyle(.white.opacity(0.8)) }
            Button("Aplicar ajustes", action: onApply)
                .buttonStyle(.borderedProminent).tint(.purple).controlSize(.small)
        }
        .padding(12)
        .foregroundStyle(.white)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
