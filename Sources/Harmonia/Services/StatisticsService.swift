import Foundation

/// Un élément de classement (artiste, album ou piste).
struct RankedEntry: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let secondaryLabel: String?
    let count: Int
    let duration: TimeInterval
}

/// Répartition des écoutes sur un axe (heure, jour, mois).
struct DistributionBucket: Identifiable, Hashable, Sendable {
    let id: Int
    let label: String
    let count: Int
}

/// Instantané complet des statistiques d'écoute.
struct ListeningStatistics: Sendable {
    var totalPlays: Int = 0
    var totalListeningTime: TimeInterval = 0
    var uniqueTracksPlayed: Int = 0
    var averageCompletion: Double = 0
    var topArtists: [RankedEntry] = []
    var topAlbums: [RankedEntry] = []
    var topTracks: [RankedEntry] = []
    var topGenres: [RankedEntry] = []
    var byHour: [DistributionBucket] = []
    var byWeekday: [DistributionBucket] = []
    var last30Days: [DistributionBucket] = []
    var libraryTrackCount: Int = 0
    var libraryDuration: TimeInterval = 0
    var librarySize: Int64 = 0
    var neverPlayedCount: Int = 0

    static let empty = ListeningStatistics()
}

/// Calcul des statistiques et des recommandations.
///
/// Tout est dérivé de l'historique (`PlayEvent`) et de la bibliothèque : rien
/// n'est stocké en double. Le calcul est fait hors du thread principal car il
/// balaie l'intégralité de l'historique.
enum StatisticsService {

    /// Construit l'instantané complet.
    static func compute(tracks: [Track],
                        history: [PlayEvent],
                        calendar: Calendar = .current,
                        now: Date = Date()) -> ListeningStatistics {
        var statistics = ListeningStatistics()
        let index = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let counted = history.filter(\.counted)

        statistics.libraryTrackCount = tracks.count
        statistics.libraryDuration = tracks.reduce(0) { $0 + $1.duration }
        statistics.librarySize = tracks.reduce(0) { $0 + $1.fileSize }
        statistics.neverPlayedCount = tracks.filter { $0.playCount == 0 }.count
        statistics.totalPlays = counted.count
        statistics.uniqueTracksPlayed = Set(counted.map(\.trackID)).count
        if !history.isEmpty {
            statistics.averageCompletion = history.reduce(0) { $0 + $1.completion } / Double(history.count)
        }

        var artistCounts: [String: (label: String, count: Int, duration: TimeInterval)] = [:]
        var albumCounts: [String: (label: String, secondary: String, count: Int, duration: TimeInterval)] = [:]
        var trackCounts: [UUID: Int] = [:]
        var genreCounts: [String: (count: Int, duration: TimeInterval)] = [:]
        var hourCounts = [Int](repeating: 0, count: 24)
        var weekdayCounts = [Int](repeating: 0, count: 7)
        var dayCounts: [Int: Int] = [:]

        let startOfToday = calendar.startOfDay(for: now)

        for event in counted {
            guard let track = index[event.trackID] else { continue }
            let played = track.duration * max(0, min(1, event.completion))
            statistics.totalListeningTime += played

            let artistKey = track.artistKey
            var artist = artistCounts[artistKey] ?? (track.displayAlbumArtist, 0, 0)
            artist.count += 1
            artist.duration += played
            artistCounts[artistKey] = artist

            let albumKey = track.albumKey
            var album = albumCounts[albumKey] ?? (track.displayAlbum, track.displayAlbumArtist, 0, 0)
            album.count += 1
            album.duration += played
            albumCounts[albumKey] = album

            trackCounts[track.id, default: 0] += 1

            if let genre = track.genre, !genre.isEmpty {
                var entry = genreCounts[genre] ?? (0, 0)
                entry.count += 1
                entry.duration += played
                genreCounts[genre] = entry
            }

            let components = calendar.dateComponents([.hour, .weekday], from: event.date)
            if let hour = components.hour, hour < 24 { hourCounts[hour] += 1 }
            if let weekday = components.weekday, weekday >= 1, weekday <= 7 { weekdayCounts[weekday - 1] += 1 }

            let daysAgo = calendar.dateComponents([.day], from: calendar.startOfDay(for: event.date),
                                                  to: startOfToday).day ?? 0
            if daysAgo >= 0, daysAgo < 30 { dayCounts[daysAgo, default: 0] += 1 }
        }

        statistics.topArtists = artistCounts
            .map { RankedEntry(id: $0.key, label: $0.value.label, secondaryLabel: nil,
                               count: $0.value.count, duration: $0.value.duration) }
            .sorted { $0.count > $1.count }
            .prefix(15).map { $0 }

        statistics.topAlbums = albumCounts
            .map { RankedEntry(id: $0.key, label: $0.value.label, secondaryLabel: $0.value.secondary,
                               count: $0.value.count, duration: $0.value.duration) }
            .sorted { $0.count > $1.count }
            .prefix(15).map { $0 }

        statistics.topTracks = trackCounts
            .compactMap { id, count -> RankedEntry? in
                guard let track = index[id] else { return nil }
                return RankedEntry(id: id.uuidString, label: track.displayTitle,
                                   secondaryLabel: track.displayArtist, count: count,
                                   duration: track.duration * Double(count))
            }
            .sorted { $0.count > $1.count }
            .prefix(20).map { $0 }

        statistics.topGenres = genreCounts
            .map { RankedEntry(id: $0.key, label: $0.key, secondaryLabel: nil,
                               count: $0.value.count, duration: $0.value.duration) }
            .sorted { $0.count > $1.count }
            .prefix(10).map { $0 }

        let hourFormatter = DateFormatter()
        hourFormatter.dateFormat = "H'h'"
        statistics.byHour = (0..<24).map {
            DistributionBucket(id: $0, label: "\($0)", count: hourCounts[$0])
        }

        let symbols = calendar.shortWeekdaySymbols
        statistics.byWeekday = (0..<7).map {
            DistributionBucket(id: $0, label: symbols[$0], count: weekdayCounts[$0])
        }

        statistics.last30Days = (0..<30).reversed().map { daysAgo in
            DistributionBucket(id: daysAgo, label: "J-\(daysAgo)", count: dayCounts[daysAgo] ?? 0)
        }

        return statistics
    }

    // MARK: - Recommandations

    /// Propose des pistes à écouter à partir des habitudes.
    ///
    /// Heuristique simple et explicable — pas d'apprentissage automatique :
    ///  * affinité d'artiste et de genre pondérée par les écoutes récentes ;
    ///  * bonus aux pistes bien notées jamais écoutées (redécouverte) ;
    ///  * pénalité aux pistes déjà écoutées récemment, pour éviter la boucle.
    ///
    /// - Important: `history` est supposé trié du plus récent au plus ancien —
    ///   c'est l'ordre que garantit `LibraryService`. Les événements portant
    ///   sur une piste absente de `tracks` (fichier retiré depuis) sont ignorés.
    static func recommendations(tracks: [Track],
                                history: [PlayEvent],
                                limit: Int = 30,
                                now: Date = Date()) -> [Track] {
        guard !tracks.isEmpty else { return [] }
        let index = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })

        var artistAffinity: [String: Double] = [:]
        var genreAffinity: [String: Double] = [:]
        var recentlyHeard = Set<UUID>()

        for event in history.prefix(500) where event.counted {
            guard let track = index[event.trackID] else { continue }
            // Décroissance exponentielle : une écoute d'hier pèse plus qu'une
            // écoute d'il y a trois mois (demi-vie ≈ 30 jours).
            let ageInDays = now.timeIntervalSince(event.date) / 86_400
            let weight = pow(0.5, ageInDays / 30)
            artistAffinity[track.artistKey, default: 0] += weight
            if let genre = track.genre { genreAffinity[genre, default: 0] += weight }
            if ageInDays < 3 { recentlyHeard.insert(track.id) }
        }

        guard !artistAffinity.isEmpty else {
            // Aucune habitude connue : proposer les mieux notées, puis au hasard.
            return tracks.sorted { $0.rating > $1.rating }.prefix(limit).map { $0 }
        }

        let scored = tracks.compactMap { track -> (Track, Double)? in
            guard !track.isMissing, !recentlyHeard.contains(track.id) else { return nil }
            var score = 0.0
            score += (artistAffinity[track.artistKey] ?? 0) * 2.0
            if let genre = track.genre { score += (genreAffinity[genre] ?? 0) * 1.0 }
            score += Double(track.rating) * 0.6
            if track.playCount == 0 { score += 1.2 }        // redécouverte
            if track.isFavorite { score += 1.5 }
            score -= Double(track.skipCount) * 0.8          // pistes souvent passées
            return score > 0 ? (track, score) : nil
        }

        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }
}
