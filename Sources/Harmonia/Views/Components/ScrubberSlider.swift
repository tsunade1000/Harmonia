import SwiftUI

/// Barre de progression manipulable.
///
/// `Slider` standard convient mal ici : on veut une barre fine qui s'épaissit
/// au survol, une pastille qui n'apparaît qu'en interaction, et surtout la
/// possibilité de suspendre la mise à jour automatique pendant le glissement
/// (sinon la poignée « saute » entre la position de la souris et celle du
/// moteur audio).
struct ScrubberSlider: View {
    /// Valeur 0…1.
    @Binding var value: Double
    /// Signalé au début et à la fin d'un glissement.
    var onEditingChanged: (Bool) -> Void = { _ in }
    var height: CGFloat = 4
    var activeHeight: CGFloat = 7
    var accent: Color = .accentColor

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var dragValue: Double = 0

    private var displayedValue: Double {
        isDragging ? dragValue : min(1, max(0, value))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let thickness = (isHovering || isDragging) ? activeHeight : height

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: thickness)

                Capsule()
                    .fill(accent)
                    .frame(width: max(0, width * displayedValue), height: thickness)

                if isHovering || isDragging {
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                        .frame(width: activeHeight * 1.8, height: activeHeight * 1.8)
                        .offset(x: max(0, width * displayedValue - activeHeight * 0.9))
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        dragValue = min(1, max(0, gesture.location.x / max(1, width)))
                    }
                    .onEnded { gesture in
                        let final = min(1, max(0, gesture.location.x / max(1, width)))
                        dragValue = final
                        value = final
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
            .animation(.easeOut(duration: 0.15), value: isHovering)
        }
        .frame(height: activeHeight * 2)
        .accessibilityElement()
        .accessibilityLabel("player.progress".localized)
        .accessibilityValue("\(Int(displayedValue * 100)) %")
        .accessibilityAdjustableAction { direction in
            let step = 0.02
            switch direction {
            case .increment: value = min(1, value + step)
            case .decrement: value = max(0, value - step)
            @unknown default: break
            }
        }
    }
}
