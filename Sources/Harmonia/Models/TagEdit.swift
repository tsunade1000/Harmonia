import Foundation

/// Champs modifiables par l'éditeur de tags.
///
/// Un champ à `nil` est laissé inchangé ; un champ à `""` efface la valeur.
/// Cette distinction est nécessaire pour l'édition par lot, où l'on ne veut
/// modifier que les champs saisis.
struct TagEdit: Sendable, Equatable {
    var title: String?
    var artist: String?
    var albumArtist: String?
    var album: String?
    var composer: String?
    var genre: String?
    var comment: String?
    var lyrics: String?
    var year: Int?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var discTotal: Int?
    var isCompilation: Bool?
    /// Nouvelle pochette (JPEG ou PNG). `nil` = inchangée.
    var artworkData: Data?
    /// Retire la pochette existante.
    var removeArtwork: Bool = false

    var isEmpty: Bool { self == TagEdit() }

    /// Construit une édition à partir d'une piste, tous champs renseignés.
    init(from track: Track? = nil) {
        guard let track else { return }
        title = track.title
        artist = track.artist
        albumArtist = track.albumArtist
        album = track.album
        composer = track.composer
        genre = track.genre
        comment = track.comment
        lyrics = track.lyrics
        year = track.year
        trackNumber = track.trackNumber
        trackTotal = track.trackTotal
        discNumber = track.discNumber
        discTotal = track.discTotal
        isCompilation = track.isCompilation
    }

    /// Applique l'édition à une piste en mémoire.
    func applied(to track: Track) -> Track {
        var updated = track
        if let title { updated.title = title }
        if let artist { updated.artist = artist }
        if let albumArtist { updated.albumArtist = albumArtist }
        if let album { updated.album = album }
        if let composer { updated.composer = composer.isEmpty ? nil : composer }
        if let genre { updated.genre = genre.isEmpty ? nil : genre }
        if let comment { updated.comment = comment.isEmpty ? nil : comment }
        if let lyrics { updated.lyrics = lyrics.isEmpty ? nil : lyrics }
        if let year { updated.year = year == 0 ? nil : year }
        if let trackNumber { updated.trackNumber = trackNumber == 0 ? nil : trackNumber }
        if let trackTotal { updated.trackTotal = trackTotal == 0 ? nil : trackTotal }
        if let discNumber { updated.discNumber = discNumber == 0 ? nil : discNumber }
        if let discTotal { updated.discTotal = discTotal == 0 ? nil : discTotal }
        if let isCompilation { updated.isCompilation = isCompilation }
        if artworkData != nil { updated.hasEmbeddedArtwork = true }
        if removeArtwork { updated.hasEmbeddedArtwork = false }
        return updated
    }
}
