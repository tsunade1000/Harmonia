import SwiftUI

/// Note de 0 à 5 étoiles, éditable.
///
/// Accessibilité : le contrôle est exposé comme un `adjustable`, ce qui permet
/// à VoiceOver de modifier la note avec les flèches sans avoir à viser une
/// étoile précise.
struct RatingControl: View {
    @Binding var rating: Int
    var isEditable: Bool = true
    var size: CGFloat = 12
    var spacing: CGFloat = 2

    @State private var hoveredValue: Int?

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(1...5, id: \.self) { value in
                Image(systemName: symbol(for: value))
                    .font(.system(size: size))
                    .foregroundStyle(color(for: value))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard isEditable else { return }
                        // Retaper la même étoile efface la note : c'est le seul
                        // moyen de revenir à « non noté » d'un seul geste.
                        rating = (rating == value) ? 0 : value
                    }
                    .onHover { inside in
                        guard isEditable else { return }
                        hoveredValue = inside ? value : nil
                    }
            }
        }
        .animation(.easeOut(duration: 0.12), value: hoveredValue)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("track.rating".localized)
        .accessibilityValue("rating.stars".localized(rating))
        .accessibilityAdjustableAction { direction in
            guard isEditable else { return }
            switch direction {
            case .increment: rating = min(5, rating + 1)
            case .decrement: rating = max(0, rating - 1)
            @unknown default: break
            }
        }
    }

    private func symbol(for value: Int) -> String {
        let reference = hoveredValue ?? rating
        return value <= reference ? "star.fill" : "star"
    }

    private func color(for value: Int) -> Color {
        let reference = hoveredValue ?? rating
        if value <= reference {
            return hoveredValue != nil ? .accentColor : .secondary
        }
        return Color.secondary.opacity(0.35)
    }
}
