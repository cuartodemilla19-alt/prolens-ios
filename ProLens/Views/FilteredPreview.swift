import CoreImage
import MetalKit
import SwiftUI

/// Recibe fotogramas (de la cámara normal o de la doble cámara) y los dibuja con el estilo elegido.
final class PreviewSink {
    static let shared = PreviewSink()
    private let lock = NSLock()
    private var _look: FilmLook = .none
    weak var view: FilteredPreviewView?

    var look: FilmLook {
        get { lock.lock(); defer { lock.unlock() }; return _look }
        set { lock.lock(); _look = newValue; lock.unlock() }
    }

    func push(_ image: CIImage) {
        view?.show(image)
    }
}

final class FilteredPreviewView: MTKView, MTKViewDelegate {
    private var ciContext: CIContext?
    private var queue: MTLCommandQueue?
    private let lock = NSLock()
    private var pending: CIImage?
    private var drawScheduled = false

    init() {
        let dev = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: dev)
        framebufferOnly = false
        isPaused = true
        enableSetNeedsDisplay = false
        autoResizeDrawable = true
        backgroundColor = .black
        colorPixelFormat = .bgra8Unorm
        delegate = self
        if let dev {
            queue = dev.makeCommandQueue()
            ciContext = CIContext(mtlDevice: dev, options: [.cacheIntermediates: false])
        }
    }
    required init(coder: NSCoder) { fatalError() }

    func show(_ image: CIImage) {
        lock.lock()
        pending = image
        let schedule = !drawScheduled
        drawScheduled = true
        lock.unlock()
        if schedule { DispatchQueue.main.async { self.draw() } }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        lock.lock()
        let image = pending
        drawScheduled = false
        lock.unlock()
        guard let image, let ciContext, let drawable = currentDrawable,
              let buffer = queue?.makeCommandBuffer() else { return }

        let styled = PreviewSink.shared.look.apply(image)
        let ds = drawableSize
        let ext = styled.extent
        // Relleno con recorte (igual que el visor normal).
        let s = max(ds.width / ext.width, ds.height / ext.height)
        let scaled = styled.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let dx = (ds.width - scaled.extent.width) / 2 - scaled.extent.minX
        let dy = (ds.height - scaled.extent.height) / 2 - scaled.extent.minY
        let placed = scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))

        ciContext.render(placed, to: drawable.texture, commandBuffer: buffer,
                         bounds: CGRect(origin: .zero, size: ds),
                         colorSpace: CGColorSpaceCreateDeviceRGB())
        buffer.present(drawable)
        buffer.commit()
    }
}

struct FilteredPreview: UIViewRepresentable {
    func makeUIView(context: Context) -> FilteredPreviewView {
        let v = FilteredPreviewView()
        PreviewSink.shared.view = v
        return v
    }
    func updateUIView(_ uiView: FilteredPreviewView, context: Context) {
        PreviewSink.shared.view = uiView
    }
}
