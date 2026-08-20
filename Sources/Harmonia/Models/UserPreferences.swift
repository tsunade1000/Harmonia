import Foundation
import Combine
import SwiftUI

/// Apparence de l'application.
enum AppearanceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var localizedName: String { "settings.appearance.\(rawValue)".localized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

/// Style de rendu du visualiseur temps réel.
enum VisualizerStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case bars, mirror, wave, circle, off
    var id: String { rawValue }
    var localizedName: String { "visualizer.style.\(rawValue)".localized }
}

/// Présentation de la bibliothèque.
enum LibraryViewStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case list, grid
    var id: String { rawValue }
    var symbolName: String { self == .list ? "list.bullet" : "square.grid.2x2" }
    var localizedName: String { "library.view.\(rawValue)".localized }
}

/// Réglages persistants, exposés à SwiftUI.
///
/// Chaque propriété se réplique dans `UserDefaults` via `didSet` : les
/// changements sont donc immédiats et survivent au redémarrage, sans code de
/// sauvegarde explicite ailleurs dans l'application.
@MainActor
final class UserPreferences: ObservableObject {
    static let shared = UserPreferences()

    private let defaults = UserDefaults.standard
    /// Supprime l'écriture pendant le chargement initial.
    private var isLoading = true

    // MARK: Lecture
    @Published var volume: Float                { didSet { write(volume, DefaultsKey.volume) } }
    @Published var isMuted: Bool                { didSet { write(isMuted, DefaultsKey.isMuted) } }
    @Published var gaplessEnabled: Bool         { didSet { write(gaplessEnabled, DefaultsKey.gaplessEnabled) } }
    @Published var crossfadeEnabled: Bool       { didSet { write(crossfadeEnabled, DefaultsKey.crossfadeEnabled) } }
    @Published var crossfadeDuration: Double    { didSet { write(crossfadeDuration, DefaultsKey.crossfadeDuration) } }
    @Published var volumeNormalization: Bool    { didSet { write(volumeNormalization, DefaultsKey.volumeNormalization) } }
    @Published var normalizationTarget: Double  { didSet { write(normalizationTarget, DefaultsKey.normalizationTarget) } }

    // MARK: Interface
    @Published var appearance: AppearanceMode   { didSet { write(appearance.rawValue, DefaultsKey.appearance) } }
    @Published var useArtworkTint: Bool         { didSet { write(useArtworkTint, DefaultsKey.useArtworkTint) } }
    @Published var reduceMotion: Bool           { didSet { write(reduceMotion, DefaultsKey.reduceMotion) } }
    @Published var showMenuBarItem: Bool        { didSet { write(showMenuBarItem, DefaultsKey.showMenuBarItem) } }
    @Published var miniPlayerAlwaysOnTop: Bool  { didSet { write(miniPlayerAlwaysOnTop, DefaultsKey.miniPlayerAlwaysOnTop) } }
    @Published var visualizerStyle: VisualizerStyle { didSet { write(visualizerStyle.rawValue, DefaultsKey.visualizerStyle) } }
    @Published var libraryViewStyle: LibraryViewStyle { didSet { write(libraryViewStyle.rawValue, DefaultsKey.libraryViewStyle) } }

    // MARK: Bibliothèque
    @Published var watchedFolders: [String]     { didSet { write(watchedFolders, DefaultsKey.watchedFolders) } }
    @Published var autoDownloadArtwork: Bool    { didSet { write(autoDownloadArtwork, DefaultsKey.autoDownloadArtwork) } }

    // MARK: Last.fm
    @Published var scrobblingEnabled: Bool      { didSet { write(scrobblingEnabled, DefaultsKey.scrobblingEnabled) } }
    @Published var lastFMUsername: String       { didSet { write(lastFMUsername, DefaultsKey.lastFMUsername) } }
    @Published var lastFMAPIKey: String         { didSet { write(lastFMAPIKey, DefaultsKey.lastFMAPIKey) } }
    @Published var lastFMSecret: String         { didSet { write(lastFMSecret, DefaultsKey.lastFMSecret) } }

    private init() {
        UserDefaultsManager.registerDefaults()
        let d = UserDefaults.standard

        volume              = d.object(forKey: DefaultsKey.volume) as? Float ?? 0.7
        isMuted             = d.bool(forKey: DefaultsKey.isMuted)
        gaplessEnabled      = d.bool(forKey: DefaultsKey.gaplessEnabled)
        crossfadeEnabled    = d.bool(forKey: DefaultsKey.crossfadeEnabled)
        crossfadeDuration   = d.double(forKey: DefaultsKey.crossfadeDuration)
        volumeNormalization = d.bool(forKey: DefaultsKey.volumeNormalization)
        normalizationTarget = d.double(forKey: DefaultsKey.normalizationTarget)

        appearance          = AppearanceMode(rawValue: d.string(forKey: DefaultsKey.appearance) ?? "system") ?? .system
        useArtworkTint      = d.bool(forKey: DefaultsKey.useArtworkTint)
        reduceMotion        = d.bool(forKey: DefaultsKey.reduceMotion)
        showMenuBarItem     = d.bool(forKey: DefaultsKey.showMenuBarItem)
        miniPlayerAlwaysOnTop = d.bool(forKey: DefaultsKey.miniPlayerAlwaysOnTop)
        visualizerStyle     = VisualizerStyle(rawValue: d.string(forKey: DefaultsKey.visualizerStyle) ?? "bars") ?? .bars
        libraryViewStyle    = LibraryViewStyle(rawValue: d.string(forKey: DefaultsKey.libraryViewStyle) ?? "list") ?? .list

        watchedFolders      = d.stringArray(forKey: DefaultsKey.watchedFolders) ?? []
        autoDownloadArtwork = d.bool(forKey: DefaultsKey.autoDownloadArtwork)

        scrobblingEnabled   = d.bool(forKey: DefaultsKey.scrobblingEnabled)
        lastFMUsername      = d.string(forKey: DefaultsKey.lastFMUsername) ?? ""
        lastFMAPIKey        = d.string(forKey: DefaultsKey.lastFMAPIKey) ?? ""
        lastFMSecret        = d.string(forKey: DefaultsKey.lastFMSecret) ?? ""

        isLoading = false
    }

    private func write(_ value: Any, _ key: String) {
        guard !isLoading else { return }
        defaults.set(value, forKey: key)
    }

    /// Durée d'animation effective : 0 si l'utilisateur (ou le système) a
    /// demandé la réduction des animations.
    var animationDuration: Double {
        let systemReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        return (reduceMotion || systemReduced) ? 0 : 0.28
    }

    func resetToDefaults() {
        UserDefaultsManager.resetAll()
        isLoading = true
        volume = 0.7
        isMuted = false
        gaplessEnabled = true
        crossfadeEnabled = false
        crossfadeDuration = 4
        volumeNormalization = false
        normalizationTarget = -14
        appearance = .system
        useArtworkTint = true
        reduceMotion = false
        showMenuBarItem = true
        miniPlayerAlwaysOnTop = true
        visualizerStyle = .bars
        libraryViewStyle = .list
        autoDownloadArtwork = true
        isLoading = false
        objectWillChange.send()
    }
}

#if canImport(AppKit)
import AppKit
#endif
