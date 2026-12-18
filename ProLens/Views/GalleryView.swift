import Photos
import SwiftUI

/// Lee las fotos recientes de la Fototeca y permite eliminarlas.
final class GalleryStore: ObservableObject {
    enum Status { case loading, denied, ready }
    @Published var status: Status = .loading
    @Published var assets: [PHAsset] = []
    @Published var limited = false

    func load() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { s in
            DispatchQueue.main.async {
                switch s {
                case .authorized, .limited:
                    self.limited = s == .limited
                    self.fetch()
                default:
                    self.status = .denied
                }
            }
        }
    }

    func fetch() {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = 600
        let result = PHAsset.fetchAssets(with: .image, options: opts)
        var list: [PHAsset] = []
        result.enumerateObjects { a, _, _ in list.append(a) }
        assets = list
        status = .ready
    }

    /// iOS muestra su propia confirmación antes de borrar; la foto va a "Eliminado recientemente".
    func delete(_ asset: PHAsset, done: @escaping (Bool) -> Void) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        }, completionHandler: { ok, _ in
            DispatchQueue.main.async {
                if ok { self.assets.removeAll { $0.localIdentifier == asset.localIdentifier } }
                done(ok)
            }
        })
    }

    static func image(for asset: PHAsset, size: CGSize, done: @escaping (UIImage?) -> Void) {
        let o = PHImageRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .opportunistic
        o.resizeMode = .fast
        PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: o) { img, _ in
            done(img)
        }
    }

    /// Imagen completa (para editar o compartir).
    static func fullImage(for asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true
            o.deliveryMode = .highQualityFormat
            o.version = .current
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { data, _, _, _ in
                c.resume(returning: data.flatMap { UIImage(data: $0) })
            }
        }
    }
}

struct GalleryView: View {
    @EnvironmentObject var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = GalleryStore()
    @State private var index = 0
    @State private var editorInput: EditorInput?
    @State private var privacyInput: EditorInput?
    @State private var share: ShareItem?
    @State private var loading = false
    @State private var message: String?

    private var current: PHAsset? { store.assets.indices.contains(index) ? store.assets[index] : nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
            VStack {
                topBar
                Spacer()
                if let message { Banner(text: message, color: .black) { self.message = nil }.padding(.horizontal) }
                if current != nil { bottomBar }
            }
            if loading { ProgressView().tint(.white).scaleEffect(1.4) }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .onAppear { store.load() }
        .onDisappear(perform: updateCameraThumbnail)
        .fullScreenCover(item: $editorInput, onDismiss: { store.fetch() }) { PhotoEditorView(original: $0.image) }
        .fullScreenCover(item: $privacyInput, onDismiss: { store.fetch() }) { PrivacyEditorView(original: $0.image) }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
    }

    @ViewBuilder private var content: some View {
        switch store.status {
        case .loading:
            ProgressView().tint(.white)
        case .denied:
            VStack(spacing: 14) {
                Image(systemName: "photo.on.rectangle.angled").font(.largeTitle)
                Text("ProLens necesita permiso para ver tus fotos").font(.headline)
                Text("Así puedes verlas, editarlas o eliminarlas desde aquí.").font(.subheadline).foregroundStyle(.secondary)
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            }
            .multilineTextAlignment(.center)
            .padding(30)
        case .ready:
            if store.assets.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo").font(.largeTitle)
                    Text("Todavía no hay fotos").font(.headline)
                }
            } else {
                TabView(selection: $index) {
                    ForEach(Array(store.assets.enumerated()), id: \.element.localIdentifier) { i, asset in
                        AssetPage(asset: asset).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .bold))
                    .frame(width: 38, height: 38)
                    .background(.black.opacity(0.4), in: Circle())
            }
            Spacer()
            if let a = current {
                VStack(spacing: 1) {
                    Text(a.creationDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
                        .font(.subheadline.bold())
                    Text("\(index + 1) de \(store.assets.count)\(store.limited ? " · acceso limitado" : "")")
                        .font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(.black.opacity(0.4), in: Capsule())
            }
            Spacer()
            Color.clear.frame(width: 38, height: 38)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var bottomBar: some View {
        HStack {
            IconLabelButton(title: "Compartir", icon: "square.and.arrow.up") {
                withFullImage { share = ShareItem(items: [$0]) }
            }
            IconLabelButton(title: "Editar", icon: "slider.horizontal.3") {
                withFullImage { editorInput = EditorInput(image: $0) }
            }
            IconLabelButton(title: "Confidencial", icon: "lock.shield") {
                withFullImage { privacyInput = EditorInput(image: $0) }
            }
            IconLabelButton(title: "Eliminar", icon: "trash", tint: .red) { deleteCurrent() }
        }
        .padding(.vertical, 12)
        .background(.black.opacity(0.55))
        .disabled(loading)
    }

    private func withFullImage(_ then: @escaping (UIImage) -> Void) {
        guard let a = current else { return }
        loading = true
        Task {
            let img = await GalleryStore.fullImage(for: a)
            loading = false
            if let img { then(img) } else { message = "No se pudo abrir la foto" }
        }
    }

    private func deleteCurrent() {
        guard let a = current else { return }
        store.delete(a) { ok in
            if ok {
                index = min(index, max(store.assets.count - 1, 0))
                message = "Foto eliminada (queda 30 días en «Eliminado recientemente»)"
            }
        }
    }

    private func updateCameraThumbnail() {
        guard store.status == .ready else { return }
        guard let first = store.assets.first else {
            camera.lastThumbnail = nil
            camera.lastPhotoData = nil
            return
        }
        GalleryStore.image(for: first, size: CGSize(width: 160, height: 160)) { img in
            DispatchQueue.main.async { if let img { camera.lastThumbnail = img } }
        }
    }
}

private struct AssetPage: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            let scale = UIScreen.main.scale
            let size = CGSize(width: UIScreen.main.bounds.width * scale, height: UIScreen.main.bounds.height * scale)
            GalleryStore.image(for: asset, size: size) { img in
                DispatchQueue.main.async { if let img { image = img } }
            }
        }
    }
}
