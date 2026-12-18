import SwiftUI

/// Fila de parámetros (ISO · S · EV · WB · MF · ZOOM) + dial de rueda estilo cámara de cine.
struct ManualControls: View {
    @EnvironmentObject var camera: CameraService
    @Binding var selected: ManualParameter?

    var body: some View {
        VStack(spacing: 10) {
            if let p = selected {
                VStack(spacing: 2) {
                    Text(p.help).font(.caption2).foregroundStyle(.white.opacity(0.75))
                    dial(for: p)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(spacing: 4) {
                ForEach(ManualParameter.allCases) { p in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { selected = selected == p ? nil : p }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: p.icon).font(.system(size: 14))
                                .foregroundStyle(isAuto(p) ? .white : .yellow)
                            Text(p.rawValue).font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(isAuto(p) && p != .zoom ? "Auto" : value(p))
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(selected == p || !isAuto(p) ? .yellow : .white.opacity(0.6))
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(selected == p ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    private func isAuto(_ p: ManualParameter) -> Bool {
        switch p {
        case .iso, .shutter: return camera.autoExposure
        case .ev: return camera.bias == 0
        case .wb: return camera.autoWB
        case .focus: return camera.autoFocus
        case .zoom: return true
        }
    }

    private func value(_ p: ManualParameter) -> String {
        switch p {
        case .iso: return Formatters.iso(camera.iso)
        case .shutter: return ShutterScale.label(camera.shutter)
        case .ev: return Formatters.ev(camera.bias)
        case .wb: return Formatters.kelvin(camera.temperature)
        case .focus: return camera.autoFocus ? "AF" : String(format: "%.2f", camera.lensPosition)
        case .zoom: return Formatters.zoom(camera.displayZoom)
        }
    }

    // MARK: Diales

    private var shutterStops: [Double] {
        let r = camera.shutterRange
        let s = ShutterScale.stops.filter { r.contains($0) }
        return s.isEmpty ? [camera.shutter] : s
    }

    @ViewBuilder
    private func dial(for p: ManualParameter) -> some View {
        switch p {
        case .iso:
            let r = camera.isoRange
            let span = log(Double(r.upperBound / r.lowerBound))
            DialRow(title: "SENSIBILIDAD (ISO)", isAuto: camera.autoExposure, autoAction: camera.setAutoExposure,
                    value: log(Double(camera.iso / r.lowerBound)) / span, ticks: 60) { t in
                camera.setManualExposure(iso: r.lowerBound * Float(exp(t * span)))
            }
        case .shutter:
            let stops = shutterStops
            let idx = stops.enumerated().min { abs($0.element - camera.shutter) < abs($1.element - camera.shutter) }?.offset ?? 0
            DialRow(title: "VELOCIDAD", isAuto: camera.autoExposure, autoAction: camera.setAutoExposure,
                    value: Double(idx) / Double(max(stops.count - 1, 1)), ticks: max(stops.count - 1, 1), snaps: true) { t in
                let i = Int((t * Double(stops.count - 1)).rounded())
                camera.setManualExposure(shutter: stops[min(max(i, 0), stops.count - 1)])
            }
        case .ev:
            let lo = max(camera.biasRange.lowerBound, -3), hi = min(camera.biasRange.upperBound, 3)
            DialRow(title: "BRILLO", isAuto: camera.bias == 0, autoAction: { camera.setBias(0) },
                    value: Double((camera.bias - lo) / (hi - lo)), ticks: 18, snaps: true) { t in
                let raw = lo + Float(t) * (hi - lo)
                camera.setBias((raw * 3).rounded() / 3)
            }
        case .wb:
            DialRow(title: "COLOR DE LA LUZ", isAuto: camera.autoWB, autoAction: camera.setAutoWhiteBalance,
                    value: Double((camera.temperature - 2500) / 7500), ticks: 75) { t in
                camera.setWhiteBalance(temperature: 2500 + Float(t) * 7500)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 14) {
                    ForEach([("☀️", 5500), ("☁️", 6500), ("💡", 3200), ("🌳", 7500), ("🏢", 4000)], id: \.1) { item in
                        Button(item.0) { camera.setWhiteBalance(temperature: Float(item.1)) }
                    }
                }
                .font(.system(size: 14))
                .offset(y: 22)
            }
            .padding(.bottom, 20)
        case .focus:
            DialRow(title: "ENFOQUE", isAuto: camera.autoFocus, autoAction: camera.setAutoFocus,
                    value: Double(camera.lensPosition), ticks: 50) { t in
                camera.setManualFocus(Float(t))
            }
        case .zoom:
            let r = camera.zoomRange
            let span = log(Double(r.upperBound / r.lowerBound))
            DialRow(title: "ZOOM", isAuto: camera.zoom == 1, autoAction: { camera.setZoom(1, animated: true) },
                    value: log(Double(camera.zoom / r.lowerBound)) / span, ticks: 50) { t in
                camera.setZoom(r.lowerBound * CGFloat(exp(t * span)))
            }
        }
    }
}

struct DialRow: View {
    let title: String
    let isAuto: Bool
    let autoAction: () -> Void
    let value: Double
    let ticks: Int
    var snaps = false
    let onChange: (Double) -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Button(action: autoAction) {
                    Text("AUTO")
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(isAuto ? Color.yellow : Color.white.opacity(0.15), in: Capsule())
                        .foregroundStyle(isAuto ? .black : .white)
                }
            }
            .padding(.horizontal, 8)
            Dial(value: value, ticks: ticks, snaps: snaps, onChange: onChange)
                .frame(height: 30)
        }
    }
}

struct Dial: View {
    let value: Double
    let ticks: Int
    let snaps: Bool
    let onChange: (Double) -> Void
    @State private var start: Double?
    @State private var lastTick = -1
    private let spacing: CGFloat = 9

    var body: some View {
        let total = CGFloat(ticks) * spacing
        let v = min(max(value.isFinite ? value : 0, 0), 1)
        ZStack {
            HStack(spacing: spacing - 1) {
                ForEach(0...ticks, id: \.self) { i in
                    Rectangle()
                        .fill(Color.white.opacity(i % 5 == 0 ? 0.9 : 0.45))
                        .frame(width: 1, height: i % 5 == 0 ? 16 : 9)
                }
            }
            .fixedSize()
            .offset(x: total / 2 - CGFloat(v) * total)
            Rectangle().fill(Color.yellow).frame(width: 2, height: 24)
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .leading, endPoint: .trailing))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if start == nil { start = v }
                    let t = min(max((start ?? v) - Double(g.translation.width / total), 0), 1)
                    let tick = Int((t * Double(ticks)).rounded())
                    if tick != lastTick {
                        lastTick = tick
                        UISelectionFeedbackGenerator().selectionChanged()
                        onChange(snaps ? Double(tick) / Double(ticks) : t)
                    } else if !snaps {
                        onChange(t)
                    }
                }
                .onEnded { _ in start = nil }
        )
    }
}
