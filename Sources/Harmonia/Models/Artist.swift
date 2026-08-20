import Foundation

/// Regroupement d'artistes, dérivé comme `Album` et jamais persisté.
struct Artist: Identifiable, Hashable, Sendable {
    /// Identifiant = `Track.artistKey`.
    let id: String
    let name: String
    let albumCount: Int
    let trackIDs: [UUID]
    let totalDuration: TimeInterval
    let genres: [String]
    let artworkKey: String?

    var trackCount: Int { trackIDs.count }
    var sortableName: String { Track.stripLeadingArticle(name) }

    var subtitle: String {
        "\("library.albumCount".localized(albumCount)) · \("library.trackCount".localized(trackCount))"
    }

    static func build(from tracks: [Track]) -> [Artist] {
        var buckets: [String: [Track]] = [:]
        for track in tracks {
            buckets[track.artistKey, default: []].append(track)
        }

        return buckets.map { key, group in
            let albums = Set(group.map(\.albumKey))
            // Genres classés par fréquence décroissante : le plus représentatif d'abord.
            var genreCounts: [String: Int] = [:]
            for genre in group.compactMap(\.genre) where !genre.isEmpty {
                genreCounts[genre, default: 0] += 1
            }
            let genres = genreCounts.sorted { $0.value > $1.value }.prefix(3).map(\.key)

            return Artist(
                id: key,
                name: group[0].displayAlbumArtist,
                albumCount: albums.count,
                trackIDs: group.sorted(by: Album.discTrackOrder).map(\.id),
                totalDuration: group.reduce(0) { $0 + $1.duration },
                genres: Array(genres),
                artworkKey: group.first(where: { $0.artworkKey != nil })?.artworkKey
            )
        }
        .sorted { $0.sortableName.localizedStandardCompare($1.sortableName) == .orderedAscending }
    }
}

/// Genre musical agrégé, pour la navigation latérale.
struct Genre: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let trackCount: Int

    static func build(from tracks: [Track]) -> [Genre] {
        var counts: [String: Int] = [:]
        for track in tracks {
            guard let genre = track.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty else { continue }
            counts[genre, default: 0] += 1
        }
        return counts.map { Genre(id: $0.key.lowercased(), name: $0.key, trackCount: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
