import Foundation

/// Une liste de lecture, manuelle ou intelligente.
struct Playlist: Identifiable, Hashable, Codable, Sendable {

    enum Kind: String, Codable, Sendable {
        case manual   // pistes ajoutées à la main, ordre libre
        case smart    // contenu recalculé à partir de règles
    }

    let id: UUID
    var name: String
    var kind: Kind
    /// Ordre explicite des pistes (listes manuelles uniquement).
    var trackIDs: [UUID]
    /// Règles, pour `kind == .smart`.
    var smartDefinition: SmartPlaylistDefinition?
    var dateCreated: Date
    var dateModified: Date
    /// Épinglée en haut de la barre latérale.
    var isPinned: Bool
    /// Nom de symbole SF affiché dans la barre latérale.
    var symbolName: String
    var descriptionText: String?

    init(id: UUID = UUID(),
         name: String,
         kind: Kind = .manual,
         trackIDs: [UUID] = [],
         smartDefinition: SmartPlaylistDefinition? = nil,
         dateCreated: Date = Date(),
         dateModified: Date = Date(),
         isPinned: Bool = false,
         symbolName: String? = nil,
         descriptionText: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.trackIDs = trackIDs
        self.smartDefinition = smartDefinition
        self.dateCreated = dateCreated
        self.dateModified = dateModified
        self.isPinned = isPinned
        self.symbolName = symbolName ?? (kind == .smart ? "gearshape.2" : "music.note.list")
        self.descriptionText = descriptionText
    }

    var isSmart: Bool { kind == .smart }

    /// Nombre de pistes connu sans consulter la bibliothèque (listes manuelles).
    var manualTrackCount: Int { trackIDs.count }

    static func == (lhs: Playlist, rhs: Playlist) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Crée une liste intelligente à partir d'un modèle prédéfini.
    static func smart(named name: String,
                      definition: SmartPlaylistDefinition,
                      symbol: String = "gearshape.2") -> Playlist {
        Playlist(name: name, kind: .smart, smartDefinition: definition, symbolName: symbol)
    }
}

/// Entrée de l'historique de lecture, conservée pour les statistiques.
struct PlayEvent: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let trackID: UUID
    let date: Date
    /// Fraction de la piste réellement écoutée (0…1).
    let completion: Double
    /// `true` si l'écoute a dépassé le seuil de scrobble.
    let counted: Bool

    init(id: UUID = UUID(), trackID: UUID, date: Date = Date(), completion: Double, counted: Bool) {
        self.id = id
        self.trackID = trackID
        self.date = date
        self.completion = completion
        self.counted = counted
    }
}
