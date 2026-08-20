import Foundation

/// Format de conteneur/codec, déduit de l'extension et confirmé à la lecture.
enum AudioFormat: String, Codable, CaseIterable, Sendable {
    case mp3, aac, alac, flac, wav, aiff, caf, unknown

    init(fileExtension ext: String) {
        switch ext.lowercased() {
        case "mp3":                       self = .mp3
        case "m4a", "m4b", "aac", "mp4":  self = .aac
        case "alac":                      self = .alac
        case "flac":                      self = .flac
        case "wav", "wave":               self = .wav
        case "aif", "aiff", "aifc":       self = .aiff
        case "caf":                       self = .caf
        default:                          self = .unknown
        }
    }

    var displayName: String {
        switch self {
        case .mp3: return "MP3"
        case .aac: return "AAC"
        case .alac: return "Apple Lossless"
        case .flac: return "FLAC"
        case .wav: return "WAV"
        case .aiff: return "AIFF"
        case .caf: return "CAF"
        case .unknown: return "—"
        }
    }

    /// Vrai pour les formats sans perte : affiché comme badge dans la liste.
    var isLossless: Bool {
        switch self {
        case .flac, .wav, .aiff, .alac: return true
        default: return false
        }
    }

    /// Les tags peuvent-ils être réécrits en place par `MetadataService` ?
    ///
    /// Le FLAC a rejoint la liste avec l'extraction des analyseurs dans le
    /// paquet `AudioTags`, qui sait écrire les Vorbis comments.
    var supportsTagWriting: Bool {
        switch self {
        case .mp3, .aac, .alac, .flac: return true
        default: return false
        }
    }
}

/// Une piste de la bibliothèque.
///
/// C'est un type valeur : l'interface manipule des copies immuables, ce qui
/// évite tout accès concurrent au store Core Data depuis les vues. La
/// persistance est assurée par `LibraryRepository`, qui projette ce modèle
/// vers l'entité `CDTrack` et inversement.
struct Track: Identifiable, Hashable, Codable, Sendable {

    // MARK: Identité
    let id: UUID
    /// Emplacement du fichier. Peut devenir obsolète si l'utilisateur déplace
    /// ses fichiers hors de l'application ; `isMissing` le signale alors.
    var url: URL
    /// Racine surveillée dont dépend l'accès sandbox de ce fichier.
    var securityScopeRoot: String?

    // MARK: Tags
    var title: String
    var artist: String
    var albumArtist: String
    var album: String
    var composer: String?
    var genre: String?
    var year: Int?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var discTotal: Int?
    var comment: String?
    var lyrics: String?
    var isCompilation: Bool

    // MARK: Caractéristiques techniques
    var duration: TimeInterval
    var sampleRate: Double
    var channelCount: Int
    var bitRate: Int?
    var format: AudioFormat
    var fileSize: Int64

    // MARK: Usage
    var dateAdded: Date
    var dateModified: Date?
    var lastPlayed: Date?
    var playCount: Int
    var skipCount: Int
    /// Note de 0 (non noté) à 5.
    var rating: Int
    var isFavorite: Bool

    // MARK: Technique interne
    /// Gain ReplayGain de la piste, en dB, si le fichier le déclare.
    var replayGain: Float?
    /// Crête ReplayGain (linéaire), pour éviter l'écrêtage à la normalisation.
    var replayGainPeak: Float?
    /// Empreinte rapide servant à la déduplication.
    var fingerprint: String?
    /// Clé du cache de pochettes.
    var artworkKey: String?
    var hasEmbeddedArtwork: Bool
    /// Le fichier était introuvable au dernier accès.
    var isMissing: Bool

    init(id: UUID = UUID(),
         url: URL,
         securityScopeRoot: String? = nil,
         title: String,
         artist: String = "",
         albumArtist: String = "",
         album: String = "",
         composer: String? = nil,
         genre: String? = nil,
         year: Int? = nil,
         trackNumber: Int? = nil,
         trackTotal: Int? = nil,
         discNumber: Int? = nil,
         discTotal: Int? = nil,
         comment: String? = nil,
         lyrics: String? = nil,
         isCompilation: Bool = false,
         duration: TimeInterval = 0,
         sampleRate: Double = 44_100,
         channelCount: Int = 2,
         bitRate: Int? = nil,
         format: AudioFormat = .unknown,
         fileSize: Int64 = 0,
         dateAdded: Date = Date(),
         dateModified: Date? = nil,
         lastPlayed: Date? = nil,
         playCount: Int = 0,
         skipCount: Int = 0,
         rating: Int = 0,
         isFavorite: Bool = false,
         replayGain: Float? = nil,
         replayGainPeak: Float? = nil,
         fingerprint: String? = nil,
         artworkKey: String? = nil,
         hasEmbeddedArtwork: Bool = false,
         isMissing: Bool = false) {
        self.id = id
        self.url = url
        self.securityScopeRoot = securityScopeRoot
        self.title = title
        self.artist = artist
        self.albumArtist = albumArtist.isEmpty ? artist : albumArtist
        self.album = album
        self.composer = composer
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.trackTotal = trackTotal
        self.discNumber = discNumber
        self.discTotal = discTotal
        self.comment = comment
        self.lyrics = lyrics
        self.isCompilation = isCompilation
        self.duration = duration
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.bitRate = bitRate
        self.format = format
        self.fileSize = fileSize
        self.dateAdded = dateAdded
        self.dateModified = dateModified
        self.lastPlayed = lastPlayed
        self.playCount = playCount
        self.skipCount = skipCount
        self.rating = rating
        self.isFavorite = isFavorite
        self.replayGain = replayGain
        self.replayGainPeak = replayGainPeak
        self.fingerprint = fingerprint
        self.artworkKey = artworkKey
        self.hasEmbeddedArtwork = hasEmbeddedArtwork
        self.isMissing = isMissing
    }

    // MARK: - Valeurs dérivées

    /// Titre affichable : repli sur le nom de fichier si le tag est vide.
    var displayTitle: String {
        title.isEmpty ? url.deletingPathExtension().lastPathComponent : title
    }

    var displayArtist: String {
        artist.isEmpty ? "library.unknownArtist".localized : artist
    }

    var displayAlbum: String {
        album.isEmpty ? "library.unknownAlbum".localized : album
    }

    var displayAlbumArtist: String {
        let candidate = albumArtist.isEmpty ? artist : albumArtist
        return candidate.isEmpty ? "library.unknownArtist".localized : candidate
    }

    /// Identité d'album : un même album réparti sur plusieurs dossiers doit
    /// se regrouper, d'où la clé « artiste d'album + titre d'album » normalisée.
    var albumKey: String {
        let artistPart = isCompilation ? "__compilation__" : displayAlbumArtist.lowercased()
        return "\(artistPart)|\(displayAlbum.lowercased())"
    }

    var artistKey: String { displayAlbumArtist.lowercased() }

    /// Clé de tri ignorant les articles usuels (« The Beatles » trie sous B).
    var sortableArtist: String { Track.stripLeadingArticle(displayAlbumArtist) }
    var sortableTitle: String { Track.stripLeadingArticle(displayTitle) }
    var sortableAlbum: String { Track.stripLeadingArticle(displayAlbum) }

    static func stripLeadingArticle(_ value: String) -> String {
        let lower = value.lowercased()
        for article in ["the ", "le ", "la ", "les ", "el ", "los ", "las ", "a ", "an ", "un ", "une "] {
            if lower.hasPrefix(article) {
                return String(value.dropFirst(article.count))
            }
        }
        return value
    }

    /// Débit affichable, calculé à partir de la taille si le tag est absent.
    var effectiveBitRate: Int? {
        if let bitRate, bitRate > 0 { return bitRate / 1000 }
        guard duration > 1, fileSize > 0 else { return nil }
        return Int((Double(fileSize) * 8.0 / duration) / 1000)
    }

    var technicalSummary: String {
        var parts: [String] = [format.displayName]
        if let kbps = effectiveBitRate { parts.append("\(kbps) kbps") }
        parts.append(String(format: "%.1f kHz", sampleRate / 1000))
        parts.append(channelCount >= 2 ? "Stéréo" : "Mono")
        return parts.joined(separator: " · ")
    }

    /// Chaîne agrégée utilisée par l'index de recherche.
    var searchCorpus: String {
        [title, artist, albumArtist, album, genre ?? "", composer ?? "", comment ?? "", String(year ?? 0)]
            .joined(separator: " ")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    // MARK: Hashable — l'identité suffit, les autres champs évoluent.
    static func == (lhs: Track, rhs: Track) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension Track {
    /// Piste factice utilisée par les aperçus SwiftUI et les tests.
    static func preview(title: String = "Nocturne op. 9 no 2",
                        artist: String = "Frédéric Chopin",
                        album: String = "Nocturnes",
                        duration: TimeInterval = 272) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/preview.flac"),
              title: title,
              artist: artist,
              albumArtist: artist,
              album: album,
              genre: "Classique",
              year: 1832,
              trackNumber: 2,
              duration: duration,
              sampleRate: 96_000,
              format: .flac,
              fileSize: 42_000_000,
              rating: 4)
    }
}
