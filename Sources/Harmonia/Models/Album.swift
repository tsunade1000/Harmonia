import Foundation

/// Regroupement d'albums calculé à partir des pistes chargées en mémoire.
///
/// Les albums ne sont pas persistés : ils sont dérivés à chaque changement de
/// bibliothèque. Cela évite toute désynchronisation entre pistes et albums, et
/// reste peu coûteux (un seul passage sur le tableau de pistes).
struct Album: Identifiable, Hashable, Sendable {
    /// Identifiant = `Track.albumKey`, donc stable entre deux recalculs.
    let id: String
    let title: String
    let artist: String
    let year: Int?
    let genre: String?
    let isCompilation: Bool
    let trackIDs: [UUID]
    let totalDuration: TimeInterval
    let artworkKey: String?
    let dateAdded: Date
    let discCount: Int

    var trackCount: Int { trackIDs.count }

    var subtitle: String {
        var parts: [String] = [artist]
        if let year { parts.append(String(year)) }
        parts.append("library.trackCount".localized(trackCount))
        return parts.joined(separator: " · ")
    }

    var sortableTitle: String { Track.stripLeadingArticle(title) }
    var sortableArtist: String { Track.stripLeadingArticle(artist) }

    /// Construit la liste des albums à partir de pistes déjà triées ou non.
    /// Complexité linéaire, un seul dictionnaire intermédiaire.
    static func build(from tracks: [Track]) -> [Album] {
        var buckets: [String: [Track]] = [:]
        buckets.reserveCapacity(tracks.count / 8 + 1)
        for track in tracks {
            buckets[track.albumKey, default: []].append(track)
        }

        return buckets.map { key, group in
            let ordered = group.sorted(by: Album.discTrackOrder)
            let reference = ordered.first!
            let discs = Set(ordered.compactMap { $0.discNumber }).count
            return Album(
                id: key,
                title: reference.displayAlbum,
                artist: reference.isCompilation ? "library.variousArtists".localized : reference.displayAlbumArtist,
                year: ordered.compactMap(\.year).min(),
                genre: ordered.compactMap(\.genre).first,
                isCompilation: reference.isCompilation,
                trackIDs: ordered.map(\.id),
                totalDuration: ordered.reduce(0) { $0 + $1.duration },
                artworkKey: ordered.first(where: { $0.artworkKey != nil })?.artworkKey,
                dateAdded: ordered.map(\.dateAdded).min() ?? Date(),
                discCount: max(1, discs)
            )
        }
        .sorted { lhs, rhs in
            if lhs.sortableArtist.localizedStandardCompare(rhs.sortableArtist) == .orderedSame {
                return (lhs.year ?? 0) < (rhs.year ?? 0)
            }
            return lhs.sortableArtist.localizedStandardCompare(rhs.sortableArtist) == .orderedAscending
        }
    }

    /// Ordre canonique dans un album : disque, puis numéro de piste, puis titre.
    static func discTrackOrder(_ lhs: Track, _ rhs: Track) -> Bool {
        let leftDisc = lhs.discNumber ?? 1
        let rightDisc = rhs.discNumber ?? 1
        if leftDisc != rightDisc { return leftDisc < rightDisc }
        let leftTrack = lhs.trackNumber ?? Int.max
        let rightTrack = rhs.trackNumber ?? Int.max
        if leftTrack != rightTrack { return leftTrack < rightTrack }
        return lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending
    }
}
