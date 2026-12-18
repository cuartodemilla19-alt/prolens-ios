import AVFoundation
import SwiftUI

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onTap: ((CGPoint, CGPoint) -> Void)?       // (punto en la vista, punto del dispositivo)
    var onPinch: ((CGFloat, UIGestureRecognizer.State) -> Void)?
    var onSlide: ((CGFloat, UIGestureRecognizer.State) -> Void)?   // desplazamiento vertical de un dedo

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        onTap?(p, previewLayer.captureDevicePointConverted(fromLayerPoint: p))
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        onPinch?(g.scale, g.state)
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        onSlide?(g.translation(in: self).y, g.state)
    }
}

struct CameraPreview: UIViewRepresentable {
    let camera: CameraService
    var onTap: (CGPoint) -> Void
    var onZooming: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.backgroundColor = .black
        view.previewLayer.session = camera.session
        view.previewLayer.videoGravity = .resizeAspectFill
        camera.attach(previewLayer: view.previewLayer)

        var startZoom: CGFloat = 1
        view.onTap = { viewPoint, devicePoint in
            camera.focusAndMeter(at: devicePoint)
            onTap(viewPoint)
        }
        view.onPinch = { scale, state in
            if state == .began { startZoom = camera.zoom; onZooming(true) }
            camera.setZoom(startZoom * scale)
            if state == .ended || state == .cancelled || state == .failed { onZooming(false) }
        }
        // Zoom con un dedo: deslizar hacia arriba acerca, hacia abajo aleja (curva exponencial, suave en todo el rango).
        view.onSlide = { dy, state in
            if state == .began { startZoom = camera.zoom; onZooming(true) }
            camera.setZoom(startZoom * exp(-dy / 160))
            if state == .ended || state == .cancelled || state == .failed { onZooming(false) }
        }
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}
}
