import SwiftUI
import AppKit
import Combine

/// Palette d'accentuation proposée par l'application.
enum AccentPalette: String, CaseIterable, Identifiable, Sendable {
    case harmonia, ember, forest, ocean, plum, graphite, system

    var id: String { rawValue }
    var localizedName: String { "theme.accent.\(rawValue)".localized }

    var color: Color {
        switch self {
        case .harmonia: return Color(red: 0.36, green: 0.42, blue: 0.95)
        case .ember:    return Color(red: 0.93, green: 0.42, blue: 0.24)
        case .forest:   return Color(red: 0.24, green: 0.66, blue: 0.42)
        case .ocean:    return Color(red: 0.16, green: 0.62, blue: 0.80)
        case .plum:     return Color(red: 0.63, green: 0.33, blue: 0.72)
        case .graphite: return Color(red: 0.45, green: 0.47, blue: 0.52)
        case .system:   return Color.accentColor
        }
    }
}

/// Applique l'apparence choisie et fournit la teinte dérivée de la pochette.
///
/// La teinte extraite de la pochette est *atténuée* avant usage : appliquée
/// telle quelle en fond, une couleur saturée écrase le texte et fait chuter le
/// contraste sous le seuil d'accessibilité.
@MainActor
final class ThemeService: ObservableObject {

    @Published private(set) var artworkTint: Color?
    @Published var palette: AccentPalette {
        didSet { UserDefaults.standard.set(palette.rawValue, forKey: DefaultsKey.accentPalette) }
    }

    private let preferences: UserPreferences
    private var cancellables = Set<AnyCancellable>()

    init(preferences: UserPreferences? = nil) {
        let resolved = preferences ?? .shared
        self.preferences = resolved
        let stored = UserDefaults.standard.string(forKey: DefaultsKey.accentPalette) ?? "harmonia"
        self.palette = AccentPalette(rawValue: stored) ?? .harmonia

        resolved.$appearance
            .sink { [weak self] mode in self?.applyAppearance(mode) }
            .store(in: &cancellables)
        applyAppearance(resolved.appearance)
    }

    /// Force l'apparence au niveau AppKit : sans cela, les fenêtres auxiliaires
    /// (mini-lecteur, menu de la barre des menus) resteraient sur le thème système.
    func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system: NSApp?.appearance = nil
        case .light:  NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark:   NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Met à jour la teinte à partir de la pochette courante.
    func updateTint(from image: NSImage?) {
        guard preferences.useArtworkTint, let image else {
            withAnimation(.easeInOut(duration: 0.4)) { artworkTint = nil }
            return
        }
        Task.detached(priority: .utility) {
            let color = ImageUtilities.dominantColor(of: image)
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.5)) {
                    self.artworkTint = color.map { Color(nsColor: $0) }
                }
            }
        }
    }

    /// Couleur d'accent effective.
    var accentColor: Color { palette.color }

    /// Dégradé de fond de la vue « Lecture en cours ».
    func nowPlayingGradient(for scheme: ColorScheme) -> LinearGradient {
        let base = artworkTint ?? accentColor
        let opacity: Double = scheme == .dark ? 0.42 : 0.24
        return LinearGradient(
            colors: [base.opacity(opacity), base.opacity(opacity * 0.25), Color.clear],
            startPoint: .top,
            endPoint: .bottom)
    }
}
