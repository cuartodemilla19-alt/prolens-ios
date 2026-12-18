import CoreMotion
import SwiftUI

// MARK: Cuadrículas de composición

struct GridOverlay: View {
    let style: GridStyle

    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            func v(_ f: CGFloat) { path.move(to: CGPoint(x: size.width * f, y: 0)); path.addLine(to: CGPoint(x: size.width * f, y: size.height)) }
            func h(_ f: CGFloat) { path.move(to: CGPoint(x: 0, y: size.height * f)); path.addLine(to: CGPoint(x: size.width, y: size.height * f)) }
            switch style {
            case .none: break
            case .thirds: for f: CGFloat in [1.0/3, 2.0/3] { v(f); h(f) }
            case .golden: for f: CGFloat in [0.382, 0.618] { v(f); h(f) }
            case .square: for f: CGFloat in [0.25, 0.5, 0.75] { v(f); h(f) }
            case .center:
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                path.move(to: CGPoint(x: c.x - 18, y: c.y)); path.addLine(to: CGPoint(x: c.x + 18, y: c.y))
                path.move(to: CGPoint(x: c.x, y: c.y - 18)); path.addLine(to: CGPoint(x: c.x, y: c.y + 18))
            }
            ctx.stroke(path, with: .color(.white.opacity(0.45)), lineWidth: 0.7)
        }
        .allowsHitTesting(false)
    }
}

// MARK: Nivel de horizonte

final class MotionLevel: ObservableObject {
    @Published var roll: Double = 0     // grados respecto al horizonte más cercano
    @Published var pitch: Double = 0
    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let g = motion?.gravity else { return }
            let angle = atan2(g.x, -g.y) * 180 / .pi
            self?.roll = angle - (angle / 90).rounded() * 90
            self?.pitch = g.z * 90
        }
    }
    func stop() { manager.stopDeviceMotionUpdates() }
}

struct LevelIndicator: View {
    @StateObject private var motion = MotionLevel()

    var body: some View {
        let level = abs(motion.roll) < 1
        ZStack {
            Rectangle()
                .fill(level ? Color.green : Color.white.opacity(0.8))
                .frame(width: 140, height: level ? 2 : 1)
                .rotationEffect(.degrees(-motion.roll))
            Rectangle().fill(Color.white.opacity(0.5)).frame(width: 30, height: 1)
            if !level {
                Text(String(format: "%.0f°", motion.roll))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
                    .offset(y: 14)
            }
        }
        .animation(.easeOut(duration: 0.1), value: motion.roll)
        .onAppear { motion.start() }
        .onDisappear { motion.stop() }
        .allowsHitTesting(false)
    }
}

// MARK: Histograma

struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        Canvas { ctx, size in
            func draw(_ values: [Float], _ color: Color) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in values.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(values.count - 1)
                    path.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(v))))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                ctx.fill(path, with: .color(color))
            }
            draw(histogram.red, .red.opacity(0.45))
            draw(histogram.green, .green.opacity(0.45))
            draw(histogram.blue, .blue.opacity(0.45))
            draw(histogram.luma, .white.opacity(0.55))
        }
        .frame(width: 110, height: 52)
        .background(.black.opacity(0.45))
        .overlay(alignment: .topTrailing) {
            if histogram.clippedHighlights > 0.02 {
                Circle().fill(.red).frame(width: 6, height: 6).padding(3)
            }
        }
        .overlay(alignment: .topLeading) {
            if histogram.clippedShadows > 0.05 {
                Circle().fill(.blue).frame(width: 6, height: 6).padding(3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .allowsHitTesting(false)
    }
}

// MARK: Fotómetro (desvío de exposición en modo manual)

struct ExposureMeter: View {
    let offset: Float

    var body: some View {
        HStack(spacing: 3) {
            ForEach(-6...6, id: \.self) { i in
                Rectangle()
                    .fill(i == 0 ? Color.yellow : Color.white.opacity(0.5))
                    .frame(width: 1, height: i % 3 == 0 ? 8 : 4)
            }
        }
        .overlay {
            GeometryReader { geo in
                let clamped = CGFloat(min(max(offset, -2), 2))
                Triangle().fill(.yellow).frame(width: 7, height: 5)
                    .position(x: geo.size.width / 2 + clamped / 2 * geo.size.width / 2, y: -4)
            }
        }
        .overlay(alignment: .trailing) {
            Text(String(format: "%+.1f", offset))
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(.yellow)
                .offset(x: 30)
        }
        .allowsHitTesting(false)
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.closeSubpath()
        }
    }
}

struct FocusSquare: View {
    @State private var scale: CGFloat = 1.4
    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .stroke(Color.yellow, lineWidth: 1.2)
            .frame(width: 72, height: 72)
            .scaleEffect(scale)
            .onAppear { withAnimation(.spring(duration: 0.3)) { scale = 1 } }
            .allowsHitTesting(false)
    }
}
