import Foundation
import AppKit

/// Partage d'une écoute vers les services du système (Messages, Mail, Notes,
/// AirDrop…) et continuité entre appareils Apple.
///
/// Aucun réseau social n'est intégré en dur : on passe par
/// `NSSharingServicePicker`, si bien que la liste des destinations suit ce que
/// l'utilisateur a activé dans les Réglages Système. C'est aussi la seule
/// approche qui reste valable quand un service change d'API.
@MainActor
enum SharingService {

    /// Éléments proposés au partage pour une piste.
    ///
    /// Le texte est privilégié à l'URL : un fichier local n'a pas d'adresse
    /// publique, et coller un chemin chez le destinataire n'aurait aucun sens.
    static func items(for track: Track, artwork: NSImage?) -> [Any] {
        var items: [Any] = [shareText(for: track)]
        if let artwork { items.append(artwork) }
        return items
    }

    /// Fonction pure : utilisable hors du thread principal (tests, journalisation).
    nonisolated static func shareText(for track: Track) -> String {
        var parts = ["♪ \(track.displayTitle) — \(track.displayArtist)"]
        if !track.album.isEmpty {
            parts.append("share.fromAlbum".localized(track.displayAlbum))
        }
        if let year = track.year { parts.append("(\(year))") }
        return parts.joined(separator: " ")
    }

    /// Présente le sélecteur de partage ancré sur une vue.
    static func present(for track: Track, artwork: NSImage?, relativeTo view: NSView?) {
        let picker = NSSharingServicePicker(items: items(for: track, artwork: artwork))
        let anchor = view ?? NSApp.keyWindow?.contentView
        guard let anchor else { return }
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    /// Copie le descriptif de la piste dans le presse-papiers.
    static func copyToPasteboard(_ track: Track) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(shareText(for: track), forType: .string)
    }

    /// Recherche la piste sur un service en ligne, dans le navigateur.
    ///
    /// Volontairement limité à une recherche : aucune donnée n'est envoyée à
    /// un service tiers sans une action explicite de l'utilisateur.
    static func openSearch(for track: Track, on service: OnlineService) {
        let query = "\(track.displayArtist) \(track.displayTitle)"
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: service.searchURLPrefix + encoded) else { return }
        NSWorkspace.shared.open(url)
    }

    enum OnlineService: String, CaseIterable, Identifiable {
        case appleMusic, lastFM, discogs, musicBrainz

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .appleMusic:  return "Apple Music"
            case .lastFM:      return "Last.fm"
            case .discogs:     return "Discogs"
            case .musicBrainz: return "MusicBrainz"
            }
        }

        var searchURLPrefix: String {
            switch self {
            case .appleMusic:  return "https://music.apple.com/search?term="
            case .lastFM:      return "https://www.last.fm/search?q="
            case .discogs:     return "https://www.discogs.com/search/?q="
            case .musicBrainz: return "https://musicbrainz.org/search?type=recording&query="
            }
        }
    }
}

/// Publication de l'écoute en cours pour la continuité (Handoff).
///
/// L'activité décrit la piste ; un appareil voisin exécutant Harmonia peut la
/// reprendre. Le type d'activité doit être déclaré dans `NSUserActivityTypes`
/// (voir Support/Info.plist), faute de quoi le système l'ignore silencieusement.
@MainActor
final class HandoffPublisher {

    static let activityType = "com.harmonia.app.nowPlaying"

    private var activity: NSUserActivity?

    /// Publie la piste courante. Passer `nil` invalide l'activité.
    func publish(track: Track?, elapsed: TimeInterval) {
        guard let track else {
            activity?.invalidate()
            activity = nil
            return
        }

        let activity = self.activity ?? NSUserActivity(activityType: Self.activityType)
        activity.title = "\(track.displayTitle) — \(track.displayArtist)"
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false          // rien à indexer publiquement
        activity.isEligibleForPublicIndexing = false
        activity.userInfo = [
            "title": track.displayTitle,
            "artist": track.displayArtist,
            "album": track.displayAlbum,
            "elapsed": elapsed,
            "trackID": track.id.uuidString
        ]
        activity.needsSave = true
        activity.becomeCurrent()
        self.activity = activity
    }

    /// Reprend une activité reçue d'un autre appareil.
    /// - Returns: l'identifiant de piste et la position, si l'activité est reconnue.
    static func decode(_ activity: NSUserActivity) -> (trackID: UUID, elapsed: TimeInterval)? {
        guard activity.activityType == activityType,
              let info = activity.userInfo,
              let raw = info["trackID"] as? String,
              let id = UUID(uuidString: raw) else { return nil }
        return (id, info["elapsed"] as? TimeInterval ?? 0)
    }

    func invalidate() {
        activity?.invalidate()
        activity = nil
    }
}
