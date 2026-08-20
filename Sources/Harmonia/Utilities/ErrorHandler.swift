import Foundation
import Combine

/// Erreurs métier de Harmonia, toutes traduites côté présentation.
enum HarmoniaError: LocalizedError, Equatable {
    case fileNotFound(URL)
    case unsupportedFormat(String)
    case decodingFailed(String)
    case audioEngineFailure(String)
    case metadataReadFailed(URL, String)
    case metadataWriteFailed(URL, String)
    case persistenceFailure(String)
    case networkFailure(String)
    case permissionDenied(URL)
    case invalidPlaylistFile(String)
    case scrobbleFailure(String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let url):
            return "error.fileNotFound".localized(url.lastPathComponent)
        case .unsupportedFormat(let ext):
            return "error.unsupportedFormat".localized(ext)
        case .decodingFailed(let detail):
            return "error.decodingFailed".localized(detail)
        case .audioEngineFailure(let detail):
            return "error.audioEngine".localized(detail)
        case .metadataReadFailed(let url, let detail):
            return "error.metadataRead".localized(url.lastPathComponent, detail)
        case .metadataWriteFailed(let url, let detail):
            return "error.metadataWrite".localized(url.lastPathComponent, detail)
        case .persistenceFailure(let detail):
            return "error.persistence".localized(detail)
        case .networkFailure(let detail):
            return "error.network".localized(detail)
        case .permissionDenied(let url):
            return "error.permission".localized(url.lastPathComponent)
        case .invalidPlaylistFile(let detail):
            return "error.playlistFile".localized(detail)
        case .scrobbleFailure(let detail):
            return "error.scrobble".localized(detail)
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .permissionDenied:  return "error.permission.suggestion".localized
        case .unsupportedFormat: return "error.unsupportedFormat.suggestion".localized
        case .networkFailure, .scrobbleFailure: return "error.network.suggestion".localized
        default: return nil
        }
    }
}

/// Une erreur telle qu'affichée à l'utilisateur, avec un identifiant stable
/// pour l'animation SwiftUI.
struct PresentedError: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let message: String
    let suggestion: String?
    let date: Date

    init(_ error: Error, date: Date = Date()) {
        self.date = date
        if let harmonia = error as? HarmoniaError {
            self.title = "error.title".localized
            self.message = harmonia.errorDescription ?? String(describing: error)
            self.suggestion = harmonia.recoverySuggestion
        } else {
            let ns = error as NSError
            self.title = "error.title".localized
            self.message = ns.localizedDescription
            self.suggestion = ns.localizedRecoverySuggestion
        }
    }
}

/// Collecteur d'erreurs global.
///
/// Les services signalent leurs erreurs ici plutôt que d'afficher eux-mêmes
/// des alertes : la couche vue décide de la présentation (bannière, alerte…).
/// Thread-safe : toute publication est routée sur la file principale.
/// Volontairement non isolée sur `@MainActor` : n'importe quelle file doit
/// pouvoir signaler une erreur. Toute mutation d'état publié est renvoyée sur
/// le thread principal, ce qui satisfait le contrat d'`ObservableObject`.
final class ErrorHandler: ObservableObject, @unchecked Sendable {
    static let shared = ErrorHandler()

    /// La dernière erreur non acquittée, présentée par `MainWindowView`.
    @Published private(set) var current: PresentedError?
    /// Historique borné, consultable depuis les réglages.
    @Published private(set) var history: [PresentedError] = []

    private let historyLimit = 100

    private init() {}

    /// Signale une erreur depuis n'importe quel contexte d'exécution.
    func report(_ error: Error, context: String? = nil) {
        if let context {
            Log.general.error("[\(context, privacy: .public)] \(error.localizedDescription, privacy: .public)")
        } else {
            Log.general.error("\(error.localizedDescription, privacy: .public)")
        }
        Task { @MainActor in
            let presented = PresentedError(error)
            self.current = presented
            self.history.insert(presented, at: 0)
            if self.history.count > self.historyLimit {
                self.history.removeLast(self.history.count - self.historyLimit)
            }
        }
    }

    func dismiss() {
        onMain { self.current = nil }
    }

    func clearHistory() {
        onMain { self.history.removeAll() }
    }

    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.async(execute: body) }
    }
}
