import AVFoundation
import SwiftUI

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onTap: ((CGPoint, CGPoint) -> Void)?       // (punto en la vista, punto del dispositivo)
    var onPinch: ((CGFloat, UIGestureRecognizer.State) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        onTap?(p, previewLayer.captureDevicePointConverted(fromLayerPoint: p))
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        onPinch?(g.scale, g.state)
    }
}

struct CameraPreview: UIViewRepresentable {
    let camera: CameraService
    var onTap: (CGPoint) -> Void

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
            if state == .began { startZoom = camera.zoom }
            camera.setZoom(startZoom * scale)
        }
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}
}
