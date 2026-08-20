import Foundation
import Combine

/// Clés typées de `UserDefaults`, regroupées pour éviter les chaînes magiques
/// dispersées dans le code.
enum DefaultsKey {
    static let volume                = "player.volume"
    static let isMuted               = "player.muted"
    static let shuffleEnabled        = "player.shuffle"
    static let repeatMode            = "player.repeatMode"
    static let crossfadeEnabled      = "player.crossfade.enabled"
    static let crossfadeDuration     = "player.crossfade.duration"
    static let gaplessEnabled        = "player.gapless"
    static let volumeNormalization   = "player.normalization"
    static let normalizationTarget   = "player.normalization.target"
    static let equalizerEnabled      = "eq.enabled"
    static let equalizerPreamp       = "eq.preamp"
    static let equalizerGains        = "eq.gains"
    static let equalizerPresetName   = "eq.presetName"
    static let equalizerCustomPresets = "eq.customPresets"
    static let watchedFolders        = "library.watchedFolders"
    static let folderBookmarks       = "library.folderBookmarks"
    static let lastSortDescriptor    = "library.sort"
    static let libraryViewStyle      = "library.viewStyle"
    static let appearance            = "ui.appearance"
    static let accentPalette         = "ui.accentPalette"
    static let useArtworkTint        = "ui.artworkTint"
    static let reduceMotion          = "ui.reduceMotion"
    static let showMenuBarItem       = "ui.menuBarItem"
    static let miniPlayerAlwaysOnTop = "ui.miniPlayer.onTop"
    static let visualizerStyle       = "ui.visualizer.style"
    static let lastFMSessionKey      = "lastfm.sessionKey"
    static let lastFMUsername        = "lastfm.username"
    static let lastFMAPIKey          = "lastfm.apiKey"
    static let lastFMSecret          = "lastfm.secret"
    static let scrobblingEnabled     = "lastfm.enabled"
    static let scrobbleQueue         = "lastfm.queue"
    static let playHistoryLimit      = "history.limit"
    static let hasCompletedFirstRun  = "app.firstRunDone"
    static let autoDownloadArtwork   = "metadata.autoArtwork"
}

/// Accès `UserDefaults` sous forme de propriété, avec valeur par défaut.
///
///     @Stored(DefaultsKey.volume, default: 0.8) var volume: Double
@propertyWrapper
struct Stored<Value> {
    let key: String
    let defaultValue: Value
    let store: UserDefaults

    init(_ key: String, default defaultValue: Value, store: UserDefaults = .standard) {
        self.key = key
        self.defaultValue = defaultValue
        self.store = store
    }

    var wrappedValue: Value {
        get { (store.object(forKey: key) as? Value) ?? defaultValue }
        nonmutating set {
            if let optional = newValue as? AnyOptional, optional.isNil {
                store.removeObject(forKey: key)
            } else {
                store.set(newValue, forKey: key)
            }
        }
    }
}

private protocol AnyOptional {
    var isNil: Bool { get }
}
extension Optional: AnyOptional {
    var isNil: Bool { self == nil }
}

/// Façade autour de `UserDefaults` pour les types composés (Codable, enums).
enum UserDefaultsManager {
    static let store = UserDefaults.standard

    static func codable<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = store.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            Log.general.error("Décodage de \(key, privacy: .public) impossible: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func setCodable<T: Encodable>(_ value: T?, forKey key: String) {
        guard let value else { store.removeObject(forKey: key); return }
        do {
            store.set(try JSONEncoder().encode(value), forKey: key)
        } catch {
            Log.general.error("Encodage de \(key, privacy: .public) impossible: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Valeurs par défaut appliquées au premier lancement.
    static func registerDefaults() {
        store.register(defaults: [
            DefaultsKey.volume: 0.7,
            DefaultsKey.isMuted: false,
            DefaultsKey.shuffleEnabled: false,
            DefaultsKey.repeatMode: "off",
            DefaultsKey.crossfadeEnabled: false,
            DefaultsKey.crossfadeDuration: 4.0,
            DefaultsKey.gaplessEnabled: true,
            DefaultsKey.volumeNormalization: false,
            DefaultsKey.normalizationTarget: -14.0,
            DefaultsKey.equalizerEnabled: false,
            DefaultsKey.equalizerPreamp: 0.0,
            DefaultsKey.equalizerPresetName: "Flat",
            DefaultsKey.appearance: "system",
            DefaultsKey.accentPalette: "harmonia",
            DefaultsKey.useArtworkTint: true,
            DefaultsKey.reduceMotion: false,
            DefaultsKey.showMenuBarItem: true,
            DefaultsKey.miniPlayerAlwaysOnTop: true,
            DefaultsKey.visualizerStyle: "bars",
            DefaultsKey.scrobblingEnabled: false,
            DefaultsKey.playHistoryLimit: 5000,
            DefaultsKey.libraryViewStyle: "list",
            DefaultsKey.autoDownloadArtwork: true
        ])
    }

    /// Remet tous les réglages Harmonia à zéro (bouton « Réinitialiser »).
    static func resetAll() {
        let keys = store.dictionaryRepresentation().keys.filter { key in
            key.hasPrefix("player.") || key.hasPrefix("eq.") || key.hasPrefix("ui.")
                || key.hasPrefix("library.") || key.hasPrefix("history.") || key.hasPrefix("metadata.")
        }
        keys.forEach { store.removeObject(forKey: $0) }
        registerDefaults()
    }
}
