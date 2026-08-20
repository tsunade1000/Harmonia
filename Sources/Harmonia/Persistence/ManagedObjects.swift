import Foundation
import CoreData

// MARK: - Entités Core Data
//
// Le modèle est décrit dans le code plutôt que dans un `.xcdatamodeld` :
//  * il reste identique que la cible soit compilée par Xcode ou par SwiftPM
//    (le compilateur de modèles `momc` n'est pas nécessaire) ;
//  * les migrations légères restent possibles, la version du modèle étant
//    déterminée par sa structure ;
//  * le modèle est testable unitairement, sans bundle.

@objc(CDTrack)
final class CDTrack: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var path: String
    @NSManaged var securityScopeRoot: String?

    @NSManaged var title: String
    @NSManaged var artist: String
    @NSManaged var albumArtist: String
    @NSManaged var album: String
    @NSManaged var composer: String?
    @NSManaged var genre: String?
    @NSManaged var comment: String?
    @NSManaged var lyrics: String?

    @NSManaged var year: Int64
    @NSManaged var trackNumber: Int64
    @NSManaged var trackTotal: Int64
    @NSManaged var discNumber: Int64
    @NSManaged var discTotal: Int64
    @NSManaged var isCompilation: Bool

    @NSManaged var duration: Double
    @NSManaged var sampleRate: Double
    @NSManaged var channelCount: Int64
    @NSManaged var bitRate: Int64
    @NSManaged var formatRaw: String
    @NSManaged var fileSize: Int64

    @NSManaged var dateAdded: Date
    @NSManaged var dateModified: Date?
    @NSManaged var lastPlayed: Date?
    @NSManaged var playCount: Int64
    @NSManaged var skipCount: Int64
    @NSManaged var rating: Int64
    @NSManaged var isFavorite: Bool

    @NSManaged var replayGain: Float
    @NSManaged var replayGainPeak: Float
    @NSManaged var fingerprint: String?
    @NSManaged var artworkKey: String?
    @NSManaged var hasEmbeddedArtwork: Bool
    @NSManaged var isMissing: Bool

    @NSManaged var playlistItems: NSSet?
    @NSManaged var playEvents: NSSet?

    static func fetchRequest() -> NSFetchRequest<CDTrack> {
        NSFetchRequest<CDTrack>(entityName: "CDTrack")
    }
}

@objc(CDPlaylist)
final class CDPlaylist: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var name: String
    @NSManaged var kindRaw: String
    @NSManaged var smartDefinition: Data?
    @NSManaged var dateCreated: Date
    @NSManaged var dateModified: Date
    @NSManaged var isPinned: Bool
    @NSManaged var symbolName: String
    @NSManaged var descriptionText: String?
    @NSManaged var items: NSSet?

    static func fetchRequest() -> NSFetchRequest<CDPlaylist> {
        NSFetchRequest<CDPlaylist>(entityName: "CDPlaylist")
    }
}

/// Appartenance ordonnée d'une piste à une liste.
///
/// Une entité de jointure explicite (plutôt qu'une relation ordonnée) permet
/// de conserver une piste plusieurs fois dans la même liste et rend l'ordre
/// interrogeable directement par `NSSortDescriptor`.
@objc(CDPlaylistItem)
final class CDPlaylistItem: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var position: Int64
    @NSManaged var playlist: CDPlaylist?
    @NSManaged var track: CDTrack?

    static func fetchRequest() -> NSFetchRequest<CDPlaylistItem> {
        NSFetchRequest<CDPlaylistItem>(entityName: "CDPlaylistItem")
    }
}

@objc(CDPlayEvent)
final class CDPlayEvent: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var date: Date
    @NSManaged var completion: Double
    @NSManaged var counted: Bool
    @NSManaged var track: CDTrack?

    static func fetchRequest() -> NSFetchRequest<CDPlayEvent> {
        NSFetchRequest<CDPlayEvent>(entityName: "CDPlayEvent")
    }
}

// MARK: - Construction du modèle

enum HarmoniaModel {

    /// Construit le `NSManagedObjectModel` complet.
    static func make() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()

        let track = NSEntityDescription()
        track.name = "CDTrack"
        track.managedObjectClassName = NSStringFromClass(CDTrack.self)

        let playlist = NSEntityDescription()
        playlist.name = "CDPlaylist"
        playlist.managedObjectClassName = NSStringFromClass(CDPlaylist.self)

        let item = NSEntityDescription()
        item.name = "CDPlaylistItem"
        item.managedObjectClassName = NSStringFromClass(CDPlaylistItem.self)

        let event = NSEntityDescription()
        event.name = "CDPlayEvent"
        event.managedObjectClassName = NSStringFromClass(CDPlayEvent.self)

        // --- Attributs -------------------------------------------------
        var trackProperties: [NSPropertyDescription] = [
            attribute("id", .UUIDAttributeType, optional: false),
            attribute("path", .stringAttributeType, optional: false, defaultValue: ""),
            attribute("securityScopeRoot", .stringAttributeType),
            attribute("title", .stringAttributeType, optional: false, defaultValue: ""),
            attribute("artist", .stringAttributeType, optional: false, defaultValue: ""),
            attribute("albumArtist", .stringAttributeType, optional: false, defaultValue: ""),
            attribute("album", .stringAttributeType, optional: false, defaultValue: ""),
            attribute("composer", .stringAttributeType),
            attribute("genre", .stringAttributeType),
            attribute("comment", .stringAttributeType),
            attribute("lyrics", .stringAttributeType),
            attribute("year", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("trackNumber", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("trackTotal", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("discNumber", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("discTotal", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("isCompilation", .booleanAttributeType, optional: false, defaultValue: false),
            attribute("duration", .doubleAttributeType, optional: false, defaultValue: 0.0),
            attribute("sampleRate", .doubleAttributeType, optional: false, defaultValue: 44100.0),
            attribute("channelCount", .integer64AttributeType, optional: false, defaultValue: 2),
            attribute("bitRate", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("formatRaw", .stringAttributeType, optional: false, defaultValue: "unknown"),
            attribute("fileSize", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("dateAdded", .dateAttributeType, optional: false),
            attribute("dateModified", .dateAttributeType),
            attribute("lastPlayed", .dateAttributeType),
            attribute("playCount", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("skipCount", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("rating", .integer64AttributeType, optional: false, defaultValue: 0),
            attribute("isFavorite", .booleanAttributeType, optional: false, defaultValue: false),
            attribute("replayGain", .floatAttributeType, optional: false, defaultValue: 0.0),
            attribute("replayGainPeak", .floatAttributeType, optional: false, defaultValue: 0.0),
            attribute("fingerprint", .stringAttributeType),
            attribute("artworkKey", .stringAttributeType),
            attribute("hasEmbeddedArtwork", .booleanAttributeType, optional: false, defaultValue: false),
            attribute("isMissing", .booleanAttributeType, optional: false, defaultValue: false)
        ]

        var playlistProperties: [NSPropertyDescription] = [
            attribute("id", .UUIDAttributeType, optional: false),
            attribute("name", .stringAttributeType, optional: false, defaultValue: ""),
            attribute("kindRaw", .stringAttributeType, optional: false, defaultValue: "manual"),
            attribute("smartDefinition", .binaryDataAttributeType),
            attribute("dateCreated", .dateAttributeType, optional: false),
            attribute("dateModified", .dateAttributeType, optional: false),
            attribute("isPinned", .booleanAttributeType, optional: false, defaultValue: false),
            attribute("symbolName", .stringAttributeType, optional: false, defaultValue: "music.note.list"),
            attribute("descriptionText", .stringAttributeType)
        ]

        var itemProperties: [NSPropertyDescription] = [
            attribute("id", .UUIDAttributeType, optional: false),
            attribute("position", .integer64AttributeType, optional: false, defaultValue: 0)
        ]

        var eventProperties: [NSPropertyDescription] = [
            attribute("id", .UUIDAttributeType, optional: false),
            attribute("date", .dateAttributeType, optional: false),
            attribute("completion", .doubleAttributeType, optional: false, defaultValue: 0.0),
            attribute("counted", .booleanAttributeType, optional: false, defaultValue: false)
        ]

        // --- Relations -------------------------------------------------
        // Piste ↔ éléments de liste : la suppression d'une piste retire
        // automatiquement ses occurrences dans toutes les listes.
        let (trackToItems, itemToTrack) = relationshipPair(
            name: "playlistItems", inverseName: "track",
            entity: track, inverseEntity: item,
            toMany: true, inverseToMany: false,
            deleteRule: .cascadeDeleteRule, inverseDeleteRule: .nullifyDeleteRule)

        let (playlistToItems, itemToPlaylist) = relationshipPair(
            name: "items", inverseName: "playlist",
            entity: playlist, inverseEntity: item,
            toMany: true, inverseToMany: false,
            deleteRule: .cascadeDeleteRule, inverseDeleteRule: .nullifyDeleteRule)

        let (trackToEvents, eventToTrack) = relationshipPair(
            name: "playEvents", inverseName: "track",
            entity: track, inverseEntity: event,
            toMany: true, inverseToMany: false,
            deleteRule: .cascadeDeleteRule, inverseDeleteRule: .nullifyDeleteRule)

        trackProperties += [trackToItems, trackToEvents]
        playlistProperties += [playlistToItems]
        itemProperties += [itemToTrack, itemToPlaylist]
        eventProperties += [eventToTrack]

        track.properties = trackProperties
        playlist.properties = playlistProperties
        item.properties = itemProperties
        event.properties = eventProperties

        // --- Index et contraintes -------------------------------------
        // `path` et `fingerprint` sont interrogés à chaque import ;
        // `dateAdded` sert au tri par défaut.
        track.indexes = [
            index(named: "byPath", on: track, properties: ["path"]),
            index(named: "byFingerprint", on: track, properties: ["fingerprint"]),
            index(named: "byDateAdded", on: track, properties: ["dateAdded"]),
            index(named: "byAlbum", on: track, properties: ["albumArtist", "album"])
        ]
        event.indexes = [index(named: "byDate", on: event, properties: ["date"])]

        // Un même identifiant ne peut exister deux fois : indispensable pour
        // que les mises à jour par lot puissent fusionner sans doublon.
        track.uniquenessConstraints = [["id"]]
        playlist.uniquenessConstraints = [["id"]]

        model.entities = [track, playlist, item, event]
        return model
    }

    // MARK: Fabriques internes

    private static func attribute(_ name: String,
                                  _ type: NSAttributeType,
                                  optional: Bool = true,
                                  defaultValue: Any? = nil) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = optional
        attribute.defaultValue = defaultValue
        return attribute
    }

    private static func relationshipPair(name: String,
                                         inverseName: String,
                                         entity: NSEntityDescription,
                                         inverseEntity: NSEntityDescription,
                                         toMany: Bool,
                                         inverseToMany: Bool,
                                         deleteRule: NSDeleteRule,
                                         inverseDeleteRule: NSDeleteRule)
    -> (NSRelationshipDescription, NSRelationshipDescription) {
        let forward = NSRelationshipDescription()
        forward.name = name
        forward.destinationEntity = inverseEntity
        forward.minCount = 0
        forward.maxCount = toMany ? 0 : 1
        forward.deleteRule = deleteRule
        forward.isOptional = true

        let backward = NSRelationshipDescription()
        backward.name = inverseName
        backward.destinationEntity = entity
        backward.minCount = 0
        backward.maxCount = inverseToMany ? 0 : 1
        backward.deleteRule = inverseDeleteRule
        backward.isOptional = true

        forward.inverseRelationship = backward
        backward.inverseRelationship = forward
        return (forward, backward)
    }

    private static func index(named name: String,
                              on entity: NSEntityDescription,
                              properties: [String]) -> NSFetchIndexDescription {
        let elements = properties.compactMap { propertyName -> NSFetchIndexElementDescription? in
            guard let property = entity.properties.first(where: { $0.name == propertyName }) else { return nil }
            return NSFetchIndexElementDescription(property: property, collationType: .binary)
        }
        return NSFetchIndexDescription(name: name, elements: elements)
    }
}
