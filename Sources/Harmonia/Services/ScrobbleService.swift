import Foundation
import CryptoKit
import AppKit

/// Une écoute en attente d'envoi.
struct PendingScrobble: Codable, Hashable, Sendable {
    let artist: String
    let track: String
    let album: String
    let albumArtist: String
    let duration: Int
    /// Horodatage Unix du **début** de l'écoute, comme l'exige l'API.
    let timestamp: Int
    var attempts: Int = 0
}

/// Envoi des écoutes à Last.fm.
///
/// ## Authentification
/// Le flux « bureau » est utilisé : l'application demande un jeton, ouvre la
/// page d'autorisation dans le navigateur, puis échange le jeton contre une
/// clé de session. **Le mot de passe de l'utilisateur ne transite jamais par
/// Harmonia.**
///
/// ## Règles d'envoi (spécification Last.fm)
/// Une piste est envoyée si elle dure au moins 30 s et qu'elle a été écoutée
/// soit à plus de la moitié, soit pendant plus de 4 minutes.
///
/// ## Hors ligne
/// Les envois échoués sont conservés dans une file persistée et rejoués au
/// prochain démarrage ou à la prochaine écoute réussie.
@MainActor
final class ScrobbleService: ObservableObject {

    enum AuthenticationState: Equatable {
        case signedOut
        case awaitingApproval(token: String)
        case signedIn(username: String)
        case failed(String)
    }

    @Published private(set) var authenticationState: AuthenticationState = .signedOut
    @Published private(set) var pendingCount: Int = 0
    @Published private(set) var lastScrobbleDate: Date?

    private let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!
    private let session: URLSession
    private let preferences: UserPreferences
    private var queue: [PendingScrobble] = []
    /// Au-delà, une écoute est abandonnée pour ne pas bloquer la file.
    private let maximumAttempts = 5

    init(preferences: UserPreferences? = nil) {
        self.preferences = preferences ?? .shared
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: configuration)

        queue = UserDefaultsManager.codable([PendingScrobble].self, forKey: DefaultsKey.scrobbleQueue) ?? []
        pendingCount = queue.count
        if let username = UserDefaults.standard.string(forKey: DefaultsKey.lastFMUsername),
           !username.isEmpty,
           UserDefaults.standard.string(forKey: DefaultsKey.lastFMSessionKey)?.isEmpty == false {
            authenticationState = .signedIn(username: username)
        }
    }

    // MARK: - Configuration

    private var apiKey: String { preferences.lastFMAPIKey.trimmingCharacters(in: .whitespaces) }
    private var apiSecret: String { preferences.lastFMSecret.trimmingCharacters(in: .whitespaces) }
    private var sessionKey: String? {
        let value = UserDefaults.standard.string(forKey: DefaultsKey.lastFMSessionKey)
        return (value?.isEmpty ?? true) ? nil : value
    }

    var isConfigured: Bool { !apiKey.isEmpty && !apiSecret.isEmpty }
    var isReady: Bool { isConfigured && sessionKey != nil && preferences.scrobblingEnabled }

    // MARK: - Authentification

    /// Étape 1 : obtient un jeton et ouvre la page d'autorisation.
    func beginAuthentication() async {
        guard isConfigured else {
            authenticationState = .failed("scrobble.error.missingKeys".localized)
            return
        }
        do {
            let response = try await call(method: "auth.getToken", parameters: [:], signed: true, post: false)
            guard let token = response["token"] as? String else {
                authenticationState = .failed("scrobble.error.noToken".localized)
                return
            }
            authenticationState = .awaitingApproval(token: token)

            var components = URLComponents(string: "https://www.last.fm/api/auth/")
            components?.queryItems = [
                URLQueryItem(name: "api_key", value: apiKey),
                URLQueryItem(name: "token", value: token)
            ]
            if let url = components?.url {
                NSWorkspace.shared.open(url)
            }
        } catch {
            authenticationState = .failed(error.localizedDescription)
        }
    }

    /// Étape 2 : à appeler après que l'utilisateur a validé dans le navigateur.
    func completeAuthentication() async {
        guard case .awaitingApproval(let token) = authenticationState else { return }
        do {
            let response = try await call(method: "auth.getSession",
                                          parameters: ["token": token],
                                          signed: true, post: false)
            guard let sessionDictionary = response["session"] as? [String: Any],
                  let key = sessionDictionary["key"] as? String,
                  let name = sessionDictionary["name"] as? String else {
                authenticationState = .failed("scrobble.error.noSession".localized)
                return
            }
            UserDefaults.standard.set(key, forKey: DefaultsKey.lastFMSessionKey)
            preferences.lastFMUsername = name
            authenticationState = .signedIn(username: name)
            Log.network.info("Session Last.fm ouverte pour \(name, privacy: .public)")
            await flushQueue()
        } catch {
            authenticationState = .failed(error.localizedDescription)
        }
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: DefaultsKey.lastFMSessionKey)
        preferences.lastFMUsername = ""
        authenticationState = .signedOut
    }

    // MARK: - Envoi

    /// Signale la piste en cours (« Now playing »). Sans effet si non configuré.
    func updateNowPlaying(track: Track) async {
        guard isReady, let sessionKey else { return }
        var parameters = [
            "artist": track.displayArtist,
            "track": track.displayTitle,
            "album": track.displayAlbum,
            "albumArtist": track.displayAlbumArtist,
            "duration": String(Int(track.duration)),
            "sk": sessionKey
        ]
        parameters = parameters.filter { !$0.value.isEmpty }
        _ = try? await call(method: "track.updateNowPlaying", parameters: parameters, signed: true, post: true)
    }

    /// Détermine si une écoute est éligible, selon les règles de Last.fm.
    /// Règle pure, utilisable depuis le moteur comme depuis les tests.
    nonisolated static func qualifies(duration: TimeInterval, played: TimeInterval) -> Bool {
        guard duration >= 30 else { return false }
        return played >= min(duration / 2, 240)
    }

    /// Met une écoute en file et tente immédiatement l'envoi.
    func scrobble(track: Track, startedAt: Date, played: TimeInterval) async {
        guard preferences.scrobblingEnabled else { return }
        guard Self.qualifies(duration: track.duration, played: played) else { return }

        let pending = PendingScrobble(artist: track.displayArtist,
                                      track: track.displayTitle,
                                      album: track.displayAlbum,
                                      albumArtist: track.displayAlbumArtist,
                                      duration: Int(track.duration),
                                      timestamp: Int(startedAt.timeIntervalSince1970))
        queue.append(pending)
        persistQueue()
        await flushQueue()
    }

    /// Tente d'envoyer toute la file, par lots de 50 (limite de l'API).
    func flushQueue() async {
        guard isReady, let sessionKey, !queue.isEmpty else { return }

        while !queue.isEmpty {
            let batch = Array(queue.prefix(50))
            var parameters: [String: String] = ["sk": sessionKey]
            for (offset, item) in batch.enumerated() {
                parameters["artist[\(offset)]"] = item.artist
                parameters["track[\(offset)]"] = item.track
                parameters["timestamp[\(offset)]"] = String(item.timestamp)
                if !item.album.isEmpty { parameters["album[\(offset)]"] = item.album }
                if item.duration > 0 { parameters["duration[\(offset)]"] = String(item.duration) }
            }

            do {
                _ = try await call(method: "track.scrobble", parameters: parameters, signed: true, post: true)
                queue.removeFirst(batch.count)
                lastScrobbleDate = Date()
                persistQueue()
            } catch {
                // Échec réseau : on incrémente le compteur et on réessaiera.
                for index in queue.indices.prefix(batch.count) {
                    queue[index].attempts += 1
                }
                queue.removeAll { $0.attempts >= maximumAttempts }
                persistQueue()
                Log.network.notice("Scrobble reporté : \(error.localizedDescription, privacy: .public)")
                return
            }
        }
    }

    private func persistQueue() {
        UserDefaultsManager.setCodable(queue, forKey: DefaultsKey.scrobbleQueue)
        pendingCount = queue.count
    }

    // MARK: - Transport

    /// Exécute un appel d'API, signé si nécessaire.
    ///
    /// La signature Last.fm est le MD5 de la concaténation des paires
    /// `nom+valeur` triées par nom, suivie du secret partagé. `format` et
    /// `api_sig` en sont exclus.
    @discardableResult
    private func call(method: String,
                      parameters: [String: String],
                      signed: Bool,
                      post: Bool) async throws -> [String: Any] {
        guard isConfigured else { throw HarmoniaError.scrobbleFailure("scrobble.error.missingKeys".localized) }

        var all = parameters
        all["method"] = method
        all["api_key"] = apiKey
        if signed { all["api_sig"] = Self.signature(for: all, secret: apiSecret) }
        all["format"] = "json"

        var request: URLRequest
        if post {
            request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.formEncoded(all).data(using: .utf8)
        } else {
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
            components?.queryItems = all.map { URLQueryItem(name: $0.key, value: $0.value) }
            guard let url = components?.url else {
                throw HarmoniaError.scrobbleFailure("URL invalide")
            }
            request = URLRequest(url: url)
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HarmoniaError.networkFailure("réponse invalide")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HarmoniaError.networkFailure("réponse illisible (HTTP \(http.statusCode))")
        }
        if let message = json["message"] as? String, json["error"] != nil {
            throw HarmoniaError.scrobbleFailure(message)
        }
        return json
    }

    nonisolated static func signature(for parameters: [String: String], secret: String) -> String {
        let concatenated = parameters
            .filter { $0.key != "format" && $0.key != "api_sig" }
            .sorted { $0.key < $1.key }
            .map { $0.key + $0.value }
            .joined()
        let digest = Insecure.MD5.hash(data: Data((concatenated + secret).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func formEncoded(_ parameters: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return parameters.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
    }
}
