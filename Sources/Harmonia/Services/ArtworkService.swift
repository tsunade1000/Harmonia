import Foundation
import AppKit

/// Recherche de pochettes manquantes sur le service public de recherche Apple
/// Music / iTunes.
///
/// Ce service ne demande **aucune clé d'API** et ne transmet que le couple
/// artiste + album. Il n'est sollicité que si l'utilisateur a laissé l'option
/// « Télécharger les pochettes manquantes » active, et jamais pour une piste
/// dont la pochette est déjà connue.
final class ArtworkService: @unchecked Sendable {

    static let shared = ArtworkService()

    private let session: URLSession
    /// Requêtes déjà tentées, pour ne pas réinterroger en boucle un album
    /// dont la pochette est introuvable.
    private var attempted = Set<String>()
    private let lock = UnfairLock()
    /// Espacement minimal entre deux requêtes réseau, en secondes.
    private let minimumInterval: TimeInterval = 0.35
    private var lastRequestDate = Date.distantPast

    private init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 12
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 64 << 20)
        session = URLSession(configuration: configuration)
    }

    /// Réponse partielle de l'API de recherche.
    private struct SearchResponse: Decodable {
        struct Item: Decodable {
            let artistName: String?
            let collectionName: String?
            let artworkUrl100: String?
        }
        let results: [Item]
    }

    /// Cherche et met en cache la pochette d'un album.
    /// - Returns: l'image trouvée, ou `nil` si aucune correspondance fiable.
    func fetchArtwork(artist: String, album: String) async -> NSImage? {
        let key = ArtworkCache.key(artist: artist, album: album)
        if let cached = ArtworkCache.shared.image(forKey: key) { return cached }

        let alreadyTried = lock.withLock { () -> Bool in
            let seen = attempted.contains(key)
            if !seen { attempted.insert(key) }
            return seen
        }
        guard !alreadyTried else { return nil }

        guard !album.isEmpty, !artist.isEmpty else { return nil }
        await throttle()

        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(album)"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = components?.url else { return nil }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)

            guard let match = Self.bestMatch(in: decoded.results, artist: artist, album: album),
                  let artworkURL = match.artworkUrl100 else { return nil }

            // L'URL renvoyée pointe une vignette 100×100 ; le service accepte
            // la substitution de la taille dans le chemin.
            let highResolution = artworkURL.replacingOccurrences(of: "100x100bb", with: "600x600bb")
            guard let imageURL = URL(string: highResolution) else { return nil }

            let (imageData, imageResponse) = try await session.data(from: imageURL)
            guard let httpImage = imageResponse as? HTTPURLResponse, httpImage.statusCode == 200,
                  let image = NSImage(data: imageData) else { return nil }

            ArtworkCache.shared.store(image, forKey: key)
            Log.network.info("Pochette trouvée pour \(album, privacy: .public)")
            return image
        } catch {
            Log.network.notice("Recherche de pochette échouée : \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Retient le résultat dont le titre d'album correspond le mieux.
    ///
    /// Une recherche « Miles Davis Kind of Blue » peut renvoyer des rééditions
    /// ou des compilations ; on privilégie une correspondance exacte du titre,
    /// puis un préfixe, plutôt que le premier résultat.
    private static func bestMatch(in items: [SearchResponse.Item],
                                  artist: String,
                                  album: String) -> SearchResponse.Item? {
        func fold(_ value: String) -> String {
            value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                 .trimmingCharacters(in: .whitespaces)
        }
        let targetAlbum = fold(album)
        let targetArtist = fold(artist)

        return items.max { lhs, rhs in
            Self.score(lhs, targetArtist, targetAlbum) < Self.score(rhs, targetArtist, targetAlbum)
        }.flatMap { Self.score($0, targetArtist, targetAlbum) > 0 ? $0 : nil }
    }

    private static func score(_ item: SearchResponse.Item, _ artist: String, _ album: String) -> Int {
        func fold(_ value: String?) -> String {
            (value ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        }
        var score = 0
        let candidateAlbum = fold(item.collectionName)
        let candidateArtist = fold(item.artistName)

        if candidateAlbum == album { score += 10 }
        else if candidateAlbum.hasPrefix(album) || album.hasPrefix(candidateAlbum) { score += 6 }
        else if candidateAlbum.contains(album) { score += 3 }

        if candidateArtist == artist { score += 6 }
        else if candidateArtist.contains(artist) || artist.contains(candidateArtist) { score += 3 }

        return score
    }

    /// Espace les requêtes pour rester courtois envers le service public.
    private func throttle() async {
        let wait = lock.withLock { () -> TimeInterval in
            let elapsed = Date().timeIntervalSince(lastRequestDate)
            let delay = max(0, minimumInterval - elapsed)
            lastRequestDate = Date().addingTimeInterval(delay)
            return delay
        }
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    /// Oublie les échecs précédents (bouton « Réessayer »).
    func clearAttemptCache() {
        lock.withLock { attempted.removeAll() }
    }
}
