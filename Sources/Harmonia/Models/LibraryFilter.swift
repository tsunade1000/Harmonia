import Foundation

/// Colonne de tri de la liste des pistes.
enum SortField: String, Codable, CaseIterable, Sendable, Identifiable {
    case title, artist, album, genre, year, duration, dateAdded, lastPlayed, playCount, rating, trackNumber

    var id: String { rawValue }
    var localizedName: String { "sort.\(rawValue)".localized }
}

/// Tri appliqué à une liste de pistes.
struct SortDescriptor: Codable, Hashable, Sendable {
    var field: SortField = .artist
    var ascending: Bool = true

    static let `default` = SortDescriptor()

    /// Comparateur total et *stable* : en cas d'égalité sur le champ principal,
    /// on retombe sur album → disque → piste → titre, pour que l'ordre affiché
    /// ne change jamais d'un rafraîchissement à l'autre.
    func comparator() -> (Track, Track) -> Bool {
        let ascending = self.ascending
        let field = self.field

        return { lhs, rhs in
            let result = SortDescriptor.compare(lhs, rhs, by: field)
            if result != .orderedSame {
                return ascending ? result == .orderedAscending : result == .orderedDescending
            }
            // Départage déterministe.
            let albumOrder = lhs.sortableAlbum.localizedStandardCompare(rhs.sortableAlbum)
            if albumOrder != .orderedSame { return albumOrder == .orderedAscending }
            if (lhs.discNumber ?? 1) != (rhs.discNumber ?? 1) {
                return (lhs.discNumber ?? 1) < (rhs.discNumber ?? 1)
            }
            if (lhs.trackNumber ?? Int.max) != (rhs.trackNumber ?? Int.max) {
                return (lhs.trackNumber ?? Int.max) < (rhs.trackNumber ?? Int.max)
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private static func compare(_ lhs: Track, _ rhs: Track, by field: SortField) -> ComparisonResult {
        switch field {
        case .title:       return lhs.sortableTitle.localizedStandardCompare(rhs.sortableTitle)
        case .artist:      return lhs.sortableArtist.localizedStandardCompare(rhs.sortableArtist)
        case .album:       return lhs.sortableAlbum.localizedStandardCompare(rhs.sortableAlbum)
        case .genre:       return (lhs.genre ?? "").localizedStandardCompare(rhs.genre ?? "")
        case .year:        return numeric(Double(lhs.year ?? 0), Double(rhs.year ?? 0))
        case .duration:    return numeric(lhs.duration, rhs.duration)
        case .dateAdded:   return numeric(lhs.dateAdded.timeIntervalSince1970, rhs.dateAdded.timeIntervalSince1970)
        case .lastPlayed:  return numeric(lhs.lastPlayed?.timeIntervalSince1970 ?? 0, rhs.lastPlayed?.timeIntervalSince1970 ?? 0)
        case .playCount:   return numeric(Double(lhs.playCount), Double(rhs.playCount))
        case .rating:      return numeric(Double(lhs.rating), Double(rhs.rating))
        case .trackNumber: return numeric(Double(lhs.trackNumber ?? 0), Double(rhs.trackNumber ?? 0))
        }
    }

    private static func numeric(_ lhs: Double, _ rhs: Double) -> ComparisonResult {
        if lhs < rhs { return .orderedAscending }
        if lhs > rhs { return .orderedDescending }
        return .orderedSame
    }
}

/// Section actuellement sélectionnée dans la barre latérale.
enum LibrarySection: Hashable, Codable, Sendable {
    case songs
    case albums
    case artists
    case genres
    case favorites
    case recentlyAdded
    case recentlyPlayed
    case playlist(UUID)

    var localizedTitle: String {
        switch self {
        case .songs:          return "sidebar.songs".localized
        case .albums:         return "sidebar.albums".localized
        case .artists:        return "sidebar.artists".localized
        case .genres:         return "sidebar.genres".localized
        case .favorites:      return "sidebar.favorites".localized
        case .recentlyAdded:  return "sidebar.recentlyAdded".localized
        case .recentlyPlayed: return "sidebar.recentlyPlayed".localized
        case .playlist:       return "sidebar.playlist".localized
        }
    }

    var symbolName: String {
        switch self {
        case .songs:          return "music.note"
        case .albums:         return "square.stack"
        case .artists:        return "music.mic"
        case .genres:         return "guitars"
        case .favorites:      return "heart"
        case .recentlyAdded:  return "clock.badge.checkmark"
        case .recentlyPlayed: return "clock.arrow.circlepath"
        case .playlist:       return "music.note.list"
        }
    }
}

/// Filtres cumulatifs appliqués à la bibliothèque affichée.
struct LibraryFilter: Equatable, Sendable {
    var searchText: String = ""
    /// Restreindre aux pistes de ces genres (vide = tous).
    var genres: Set<String> = []
    var formats: Set<AudioFormat> = []
    var minimumRating: Int = 0
    var favoritesOnly: Bool = false
    var yearRange: ClosedRange<Int>?
    var hideMissingFiles: Bool = true

    var isActive: Bool {
        !searchText.isEmpty || !genres.isEmpty || !formats.isEmpty
            || minimumRating > 0 || favoritesOnly || yearRange != nil
    }

    /// Nombre de critères actifs, affiché sur le badge du bouton « Filtres ».
    var activeCriteriaCount: Int {
        var count = 0
        if !genres.isEmpty { count += 1 }
        if !formats.isEmpty { count += 1 }
        if minimumRating > 0 { count += 1 }
        if favoritesOnly { count += 1 }
        if yearRange != nil { count += 1 }
        return count
    }

    mutating func reset() {
        self = LibraryFilter(searchText: searchText)
    }

    /// Applique les critères non textuels. La recherche plein texte est traitée
    /// séparément par `SearchService`, qui exploite son index inversé.
    func matchesFacets(_ track: Track) -> Bool {
        if hideMissingFiles && track.isMissing { return false }
        if favoritesOnly && !track.isFavorite { return false }
        if minimumRating > 0 && track.rating < minimumRating { return false }
        if !formats.isEmpty && !formats.contains(track.format) { return false }
        if !genres.isEmpty {
            guard let genre = track.genre?.lowercased(), genres.contains(genre) else { return false }
        }
        if let yearRange {
            guard let year = track.year, yearRange.contains(year) else { return false }
        }
        return true
    }
}
