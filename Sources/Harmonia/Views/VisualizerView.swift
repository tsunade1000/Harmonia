import SwiftUI

/// Visualisation temps réel du signal audio.
///
/// Le dessin passe par `Canvas` : une centaine de barres redessinées 30 fois
/// par seconde en vues SwiftUI classiques provoquerait autant de comparaisons
/// d'arbre, alors que `Canvas` peint directement dans un contexte graphique.
struct VisualizerView: View {
    @ObservedObject var model: VisualizerViewModel
    var accent: Color = .accentColor
    var isCompact: Bool = false

    var body: some View {
        Group {
            switch model.style {
            case .bars:   barsView
            case .mirror: mirrorView
            case .wave:   waveView
            case .circle: circleView
            case .off:    Color.clear
            }
        }
        .onAppear { model.isVisible = true }
        .onDisappear { model.isVisible = false }
        .accessibilityHidden(true)   // purement décoratif
    }

    // MARK: - Styles

    private var barsView: some View {
        Canvas { context, size in
            let count = model.bandCount
            guard count > 0 else { return }
            let spacing: CGFloat = isCompact ? 1 : 2
            let barWidth = max(1, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))

            for index in 0..<count {
                let height = model.normalizedHeight(at: index) * size.height
                guard height > 0.5 else { continue }
                let x = CGFloat(index) * (barWidth + spacing)
                let rect = CGRect(x: x, y: size.height - height, width: barWidth, height: height)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: min(barWidth / 2, 2)),
                    with: .color(model.color(at: index, accent: accent)))
            }
        }
    }

    private var mirrorView: some View {
        Canvas { context, size in
            let count = model.bandCount
            guard count > 0 else { return }
            let spacing: CGFloat = isCompact ? 1 : 2
            let barWidth = max(1, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let center = size.height / 2

            for index in 0..<count {
                let half = model.normalizedHeight(at: index) * center
                guard half > 0.5 else { continue }
                let x = CGFloat(index) * (barWidth + spacing)
                let rect = CGRect(x: x, y: center - half, width: barWidth, height: half * 2)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: min(barWidth / 2, 2)),
                    with: .color(model.color(at: index, accent: accent)))
            }
        }
    }

    /// Courbe lissée reliant le sommet de chaque bande.
    private var waveView: some View {
        Canvas { context, size in
            let count = model.bandCount
            guard count > 1 else { return }
            var path = Path()
            let step = size.width / CGFloat(count - 1)

            for index in 0..<count {
                let point = CGPoint(x: CGFloat(index) * step,
                                    y: size.height - model.normalizedHeight(at: index) * size.height)
                if index == 0 {
                    path.move(to: point)
                } else {
                    // Contrôle à mi-chemin : évite les angles vifs entre bandes.
                    let previous = CGPoint(x: CGFloat(index - 1) * step,
                                           y: size.height - model.normalizedHeight(at: index - 1) * size.height)
                    let control = CGPoint(x: (previous.x + point.x) / 2, y: previous.y)
                    path.addQuadCurve(to: point, control: control)
                }
            }

            context.stroke(path, with: .color(accent), lineWidth: 2)

            var filled = path
            filled.addLine(to: CGPoint(x: size.width, y: size.height))
            filled.addLine(to: CGPoint(x: 0, y: size.height))
            filled.closeSubpath()
            context.fill(filled, with: .linearGradient(
                Gradient(colors: [accent.opacity(0.32), accent.opacity(0.02)]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)))
        }
    }

    private var circleView: some View {
        Canvas { context, size in
            let count = model.bandCount
            guard count > 0 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) * 0.26

            for index in 0..<count {
                let angle = Double(index) / Double(count) * 2 * .pi - .pi / 2
                let length = model.normalizedHeight(at: index) * radius * 1.15
                let start = CGPoint(x: center.x + cos(angle) * radius,
                                    y: center.y + sin(angle) * radius)
                let end = CGPoint(x: center.x + cos(angle) * (radius + length),
                                  y: center.y + sin(angle) * (radius + length))
                var path = Path()
                path.move(to: start)
                path.addLine(to: end)
                context.stroke(path,
                               with: .color(model.color(at: index, accent: accent)),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }

            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                       width: radius * 2, height: radius * 2)),
                with: .color(accent.opacity(0.25)),
                lineWidth: 1)
        }
    }
}
