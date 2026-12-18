import AVFoundation
import Photos
import UIKit

struct CaptureOutput {
    var thumbnail: UIImage?
    var editableData: Data?
    var savedCount: Int
}

/// Recibe las fotos de una captura (normal, RAW+HEIF o bracketing) y las guarda en Fotos.
final class PhotoCaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate {
    private let look: FilmLook
    private let willCapture: () -> Void
    private let completion: (Result<CaptureOutput, Error>) -> Void
    private var processed: [Data] = []
    private var raw: Data?
    private var thumbnail: UIImage?
    private var lastError: Error?

    init(look: FilmLook, willCapture: @escaping () -> Void, completion: @escaping (Result<CaptureOutput, Error>) -> Void) {
        self.look = look
        self.willCapture = willCapture
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        willCapture()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { lastError = error; return }
        guard let data = photo.fileDataRepresentation() else { return }
        if photo.isRawPhoto { raw = data } else { processed.append(data) }

        if thumbnail == nil, let cg = photo.previewCGImageRepresentation() {
            let raw = (photo.metadata[kCGImagePropertyOrientation as String] as? UInt32) ?? 1
            let orientation = CGImagePropertyOrientation(rawValue: raw) ?? .up
            thumbnail = UIImage(cgImage: cg, scale: 1, orientation: UIImage.Orientation(orientation))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error = error ?? (processed.isEmpty && raw == nil ? lastError : nil) {
            completion(.failure(error))
            return
        }
        let look = self.look
        let processed = self.processed.map { look.apply(toPhotoData: $0) ?? $0 }
        let raw = self.raw
        let thumb = self.thumbnail ?? processed.first.flatMap { UIImage(data: $0) }
        let editable = processed.first ?? raw

        PhotoLibrary.save(processed: processed, raw: raw) { saved in
            self.completion(.success(CaptureOutput(thumbnail: thumb, editableData: editable, savedCount: saved)))
        }
    }
}

enum PhotoLibrary {
    static func authorize(_ done: @escaping (Bool) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            done(status == .authorized || status == .limited)
        }
    }

    /// RAW + procesada → un único asset con la DNG como foto alternativa.
    /// Bracketing → un asset por exposición.
    static func save(processed: [Data], raw: Data?, done: @escaping (Int) -> Void) {
        authorize { ok in
            guard ok else { done(0); return }
            var count = 0
            PHPhotoLibrary.shared().performChanges({
                if processed.count == 1, let raw {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, data: processed[0], options: nil)
                    let opts = PHAssetResourceCreationOptions()
                    opts.uniformTypeIdentifier = "com.adobe.raw-image"
                    req.addResource(with: .alternatePhoto, data: raw, options: opts)
                    count = 1
                } else {
                    for data in processed {
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                        count += 1
                    }
                    if let raw {
                        let opts = PHAssetResourceCreationOptions()
                        opts.uniformTypeIdentifier = "com.adobe.raw-image"
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: raw, options: opts)
                        count += 1
                    }
                }
            }, completionHandler: { success, _ in done(success ? count : 0) })
        }
    }

    static func saveVideo(at url: URL, done: @escaping (Bool) -> Void) {
        authorize { ok in
            guard ok else { done(false); return }
            PHPhotoLibrary.shared().performChanges({
                let opts = PHAssetResourceCreationOptions()
                opts.shouldMoveFile = false
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: opts)
            }, completionHandler: { success, _ in done(success) })
        }
    }

    static func save(image: UIImage, png: Bool, done: @escaping (Bool) -> Void) {
        guard let data = png ? image.pngData() : image.jpegData(compressionQuality: 0.95) else { done(false); return }
        authorize { ok in
            guard ok else { done(false); return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }, completionHandler: { success, _ in done(success) })
        }
    }
}

extension UIImage.Orientation {
    init(_ cg: CGImagePropertyOrientation) {
        switch cg {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
