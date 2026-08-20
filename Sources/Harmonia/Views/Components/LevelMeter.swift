import SwiftUI

/// Petit vumètre stéréo affiché près du contrôle de volume.
struct LevelMeter: View {
    var level: Float
    var peak: Float
    var barCount: Int = 12

    var body: some View {
        HStack(spacing: 1.5) {
            ForEach(0..<barCount, id: \.self) { index in
                let threshold = Float(index + 1) / Float(barCount)
                RoundedRectangle(cornerRadius: 0.8)
                    .fill(color(for: threshold))
                    .frame(width: 2)
            }
        }
        .frame(height: 12)
        .animation(.linear(duration: 0.08), value: level)
        .accessibilityHidden(true)   // information redondante avec le volume
    }

    /// Les trois derniers segments virent à l'orange puis au rouge : repère
    /// visuel classique d'un niveau proche de la saturation.
    private func color(for threshold: Float) -> Color {
        guard level >= threshold else { return Color.primary.opacity(0.12) }
        if threshold > 0.92 { return .red }
        if threshold > 0.8 { return .orange }
        return .accentColor
    }
}
