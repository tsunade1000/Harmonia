import Foundation

/// Recherche plein texte dans la bibliothèque.
///
/// ## Pourquoi un index
/// Filtrer 50 000 pistes avec `contains` à chaque frappe coûte plusieurs
/// dizaines de millisecondes et fait « sauter » la saisie. Un index inversé
/// jeton → pistes ramène la recherche à une intersection d'ensembles, soit
/// quelques dizaines de microsecondes.
///
/// ## Structure
/// - `postings` : jeton normalisé → identifiants de pistes.
/// - `sortedTokens` : les mêmes jetons triés, pour retrouver par dichotomie
///   la plage des jetons commençant par un préfixe donné (recherche « au fil
///   de la frappe »).
///
/// Les jetons sont repliés sans accent ni casse : « ete » trouve « Été ».
final class SearchService: @unchecked Sendable {

    private var postings: [String: Set<UUID>] = [:]
    private var sortedTokens: [String] = []
    /// Index par champ, pour les recherches qualifiées (`artiste:chopin`).
    private var fieldPostings: [Field: [String: Set<UUID>]] = [:]
    private let lock = NSLock()

    enum Field: String, CaseIterable {
        case title, artist, album, genre, composer, year

        /// Préfixes acceptés dans la barre de recherche, en trois langues.
        var prefixes: [String] {
            switch self {
            case .title:    return ["titre:", "title:", "titulo:"]
            case .artist:   return ["artiste:", "artist:", "artista:"]
            case .album:    return ["album:", "álbum:"]
            case .genre:    return ["genre:", "genero:", "género:"]
            case .composer: return ["compositeur:", "composer:", "compositor:"]
            case .year:     return ["annee:", "année:", "year:", "año:", "ano:"]
            }
        }
    }

    // MARK: - Construction

    /// Reconstruit l'index complet. Coût O(n · mots) — appelé après un import
    /// ou au chargement, jamais pendant la frappe.
    func rebuild(with tracks: [Track]) {
        var newPostings: [String: Set<UUID>] = [:]
        var newFieldPostings: [Field: [String: Set<UUID>]] = [:]
        newPostings.reserveCapacity(tracks.count * 4)

        for track in tracks {
            for token in Self.tokenize(track.searchCorpus) {
                newPostings[token, default: []].insert(track.id)
            }
            index(&newFieldPostings, .title, track.displayTitle, track.id)
            index(&newFieldPostings, .artist, track.artist, track.id)
            index(&newFieldPostings, .artist, track.albumArtist, track.id)
            index(&newFieldPostings, .album, track.album, track.id)
            index(&newFieldPostings, .genre, track.genre ?? "", track.id)
            index(&newFieldPostings, .composer, track.composer ?? "", track.id)
            if let year = track.year { index(&newFieldPostings, .year, String(year), track.id) }
        }

        let tokens = newPostings.keys.sorted()
        lock.lock()
        postings = newPostings
        fieldPostings = newFieldPostings
        sortedTokens = tokens
        lock.unlock()
        Log.library.debug("Index de recherche reconstruit : \(tokens.count) jetons")
    }

    private func index(_ storage: inout [Field: [String: Set<UUID>]],
                       _ field: Field, _ value: String, _ id: UUID) {
        guard !value.isEmpty else { return }
        for token in Self.tokenize(value) {
            storage[field, default: [:]][token, default: []].insert(id)
        }
    }

    /// Découpe et normalise une chaîne en jetons indexables.
    static func tokenize(_ value: String) -> [String] {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 1 }
    }

    // MARK: - Interrogation

    /// Renvoie les identifiants correspondant à la requête.
    ///
    /// Sémantique : tous les termes doivent correspondre (ET), le dernier terme
    /// étant traité comme un préfixe pour que les résultats s'affinent à
    /// mesure que l'utilisateur tape.
    func matchingIDs(for query: String) -> Set<UUID>? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        lock.lock()
        let postings = self.postings
        let fieldPostings = self.fieldPostings
        let sortedTokens = self.sortedTokens
        lock.unlock()

        var result: Set<UUID>?
        let terms = Self.splitTerms(trimmed)

        for (index, term) in terms.enumerated() {
            let isLast = index == terms.count - 1
            let matches: Set<UUID>

            if let (field, value) = Self.parseQualified(term) {
                let table = fieldPostings[field] ?? [:]
                matches = Self.lookup(value, in: table,
                                      tokens: table.keys.sorted(), allowPrefix: true)
            } else {
                matches = Self.lookup(term, in: postings, tokens: sortedTokens, allowPrefix: isLast)
            }

            result = result.map { $0.intersection(matches) } ?? matches
            if result?.isEmpty == true { return [] }
        }
        return result
    }

    /// Filtre et ordonne des pistes selon la pertinence.
    ///
    /// Les correspondances de titre passent devant celles d'artiste, elles-mêmes
    /// devant les correspondances d'album : c'est l'ordre attendu quand on tape
    /// le nom d'une chanson.
    func search(_ query: String, in tracks: [Track]) -> [Track] {
        guard let ids = matchingIDs(for: query) else { return tracks }
        guard !ids.isEmpty else { return [] }

        let needle = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return tracks
            .filter { ids.contains($0.id) }
            .sorted { lhs, rhs in
                let leftScore = Self.relevance(of: lhs, needle: needle)
                let rightScore = Self.relevance(of: rhs, needle: needle)
                if leftScore != rightScore { return leftScore > rightScore }
                return lhs.sortableTitle.localizedStandardCompare(rhs.sortableTitle) == .orderedAscending
            }
    }

    private static func relevance(of track: Track, needle: String) -> Int {
        func fold(_ value: String) -> String {
            value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        }
        var score = 0
        let title = fold(track.displayTitle)
        if title == needle { score += 100 }
        else if title.hasPrefix(needle) { score += 60 }
        else if title.contains(needle) { score += 35 }

        let artist = fold(track.displayArtist)
        if artist.hasPrefix(needle) { score += 25 }
        else if artist.contains(needle) { score += 15 }

        if fold(track.displayAlbum).contains(needle) { score += 8 }
        // Un léger bonus aux pistes appréciées départage les homonymes.
        score += track.rating
        return score
    }

    // MARK: - Utilitaires

    /// Découpe la requête en termes, en respectant les guillemets.
    static func splitTerms(_ query: String) -> [String] {
        var terms: [String] = []
        var current = ""
        var inQuotes = false

        for character in query {
            if character == "\"" {
                inQuotes.toggle()
            } else if character == " " && !inQuotes {
                if !current.isEmpty { terms.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { terms.append(current) }
        return terms.map { $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) }
    }

    /// Reconnaît `artiste:chopin` et renvoie le champ ciblé.
    static func parseQualified(_ term: String) -> (Field, String)? {
        for field in Field.allCases {
            for prefix in field.prefixes {
                let folded = prefix.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                if term.hasPrefix(folded) {
                    let value = String(term.dropFirst(folded.count))
                    return value.isEmpty ? nil : (field, value)
                }
            }
        }
        return nil
    }

    /// Cherche un jeton exact, puis en préfixe si autorisé.
    private static func lookup(_ term: String,
                               in table: [String: Set<UUID>],
                               tokens: [String],
                               allowPrefix: Bool) -> Set<UUID> {
        var result = table[term] ?? []
        guard allowPrefix else { return result }

        var lower = lowerBound(of: term, in: tokens)
        while lower < tokens.count, tokens[lower].hasPrefix(term) {
            if tokens[lower] != term, let ids = table[tokens[lower]] {
                result.formUnion(ids)
            }
            lower += 1
        }
        return result
    }

    /// Première position dont le jeton est ≥ `value` (dichotomie).
    private static func lowerBound(of value: String, in tokens: [String]) -> Int {
        var low = 0
        var high = tokens.count
        while low < high {
            let mid = (low + high) / 2
            if tokens[mid] < value { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
