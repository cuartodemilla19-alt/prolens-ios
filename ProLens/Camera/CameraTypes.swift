import AVFoundation
import SwiftUI

enum CaptureMode: String, CaseIterable, Identifiable {
    case photo = "FOTO"
    case video = "VIDEO"
    case longExposure = "LARGA EXP."
    case dual = "DOBLE"
    var id: String { rawValue }
}

enum CaptureFormat: String, CaseIterable, Identifiable {
    case heif = "HEIF"
    case jpeg = "JPEG"
    case raw = "RAW"
    case rawHeif = "RAW+HEIF"
    case proRAW = "ProRAW"
    var id: String { rawValue }
    var needsRaw: Bool { self == .raw || self == .rawHeif }
}

enum FlashOption: String, CaseIterable, Identifiable {
    case off, on, auto
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .off: return "bolt.slash.fill"
        case .on: return "bolt.fill"
        case .auto: return "bolt.badge.automatic.fill"
        }
    }
    var avMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: return .off
        case .on: return .on
        case .auto: return .auto
        }
    }
}

enum TimerOption: Int, CaseIterable, Identifiable {
    case off = 0, three = 3, ten = 10
    var id: Int { rawValue }
    var label: String { self == .off ? "Off" : "\(rawValue)s" }
}

enum GridStyle: String, CaseIterable, Identifiable {
    case none = "Ninguna"
    case thirds = "Tercios"
    case golden = "Proporción áurea"
    case square = "Cuadrícula 4x4"
    case center = "Cruz central"
    var id: String { rawValue }
}

enum LensKind: String, CaseIterable, Identifiable {
    case ultraWide, wide, tele, front
    var id: String { rawValue }

    var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .ultraWide: return .builtInUltraWideCamera
        case .wide, .front: return .builtInWideAngleCamera
        case .tele: return .builtInTelephotoCamera
        }
    }
    var position: AVCaptureDevice.Position { self == .front ? .front : .back }
}

enum ManualParameter: String, CaseIterable, Identifiable {
    case ev = "Brillo"
    case shutter = "Velocidad"
    case iso = "Sensibilidad"
    case wb = "Color"
    case focus = "Enfoque"
    case zoom = "Zoom"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .ev: return "sun.max.fill"
        case .shutter: return "timer"
        case .iso: return "camera.aperture"
        case .wb: return "thermometer.sun.fill"
        case .focus: return "scope"
        case .zoom: return "plus.magnifyingglass"
        }
    }

    /// Explicación sencilla que aparece sobre el dial.
    var help: String {
        switch self {
        case .ev: return "Aclara u oscurece la foto"
        case .shutter: return "Rápida congela el movimiento · lenta da más luz"
        case .iso: return "Más alta = más luz, pero más grano"
        case .wb: return "Izquierda más azul · derecha más cálido"
        case .focus: return "Izquierda enfoca cerca · derecha enfoca lejos"
        case .zoom: return "Acerca o aleja la imagen"
        }
    }
}

enum VideoResolution: String, CaseIterable, Identifiable {
    case hd = "1080p"
    case uhd = "4K"
    var id: String { rawValue }
    var width: Int32 { self == .uhd ? 3840 : 1920 }
}

/// Velocidades de obturación estándar en tercios de paso (segundos).
enum ShutterScale {
    static let stops: [Double] = [
        1.0/8000, 1.0/6400, 1.0/5000, 1.0/4000, 1.0/3200, 1.0/2500, 1.0/2000, 1.0/1600,
        1.0/1250, 1.0/1000, 1.0/800, 1.0/640, 1.0/500, 1.0/400, 1.0/320, 1.0/250,
        1.0/200, 1.0/160, 1.0/125, 1.0/100, 1.0/80, 1.0/60, 1.0/50, 1.0/40,
        1.0/30, 1.0/25, 1.0/20, 1.0/15, 1.0/13, 1.0/10, 1.0/8, 1.0/6,
        1.0/5, 1.0/4, 0.3, 0.4, 0.5, 0.6, 0.8, 1.0
    ]

    static func label(_ seconds: Double) -> String {
        if seconds >= 0.3 { return String(format: "%.1f\"", seconds) }
        return "1/\(Int((1.0 / seconds).rounded()))"
    }
}

enum Formatters {
    static func iso(_ v: Float) -> String { "\(Int(v.rounded()))" }
    static func ev(_ v: Float) -> String { String(format: "%+.1f", v) }
    static func kelvin(_ v: Float) -> String { "\(Int((v / 50).rounded() * 50))K" }
    static func zoom(_ v: CGFloat) -> String {
        v < 10 ? String(format: "%.1fx", v) : String(format: "%.0fx", v)
    }
}
