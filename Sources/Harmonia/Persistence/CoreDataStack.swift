import Foundation
import CoreData
import Combine

/// Pile Core Data de l'application.
///
/// Un seul `NSPersistentContainer` alimente :
///  * `viewContext` — lecture par l'interface, sur le thread principal ;
///  * des contextes d'arrière-plan éphémères pour les écritures lourdes
///    (import, scan, mise à jour des compteurs), afin que le défilement de la
///    liste ne soit jamais bloqué par une transaction disque.
final class CoreDataStack: @unchecked Sendable {

    static let shared = CoreDataStack()

    let container: NSPersistentContainer
    /// Émet à chaque enregistrement afin que les services rechargent leur cache.
    let didSaveSubject = PassthroughSubject<Void, Never>()

    private(set) var loadError: Error?

    /// - Parameter inMemory: utilisé par les tests pour repartir d'un store vierge.
    init(inMemory: Bool = false) {
        let model = HarmoniaModel.make()
        container = NSPersistentContainer(name: "Harmonia", managedObjectModel: model)

        let description: NSPersistentStoreDescription
        if inMemory {
            description = NSPersistentStoreDescription()
            description.type = NSInMemoryStoreType
        } else {
            let url = FileUtilities.applicationSupportDirectory.appendingPathComponent("Harmonia.sqlite")
            description = NSPersistentStoreDescription(url: url)
            description.type = NSSQLiteStoreType
            // Migration légère : l'ajout d'un attribut ne doit pas exiger de
            // migration manuelle ni faire perdre la bibliothèque.
            description.shouldMigrateStoreAutomatically = true
            description.shouldInferMappingModelAutomatically = true
            // WAL : lectures concurrentes pendant les écritures d'import.
            description.setOption(["journal_mode": "WAL"] as NSDictionary,
                                  forKey: NSSQLitePragmasOption)
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        }
        container.persistentStoreDescriptions = [description]

        container.loadPersistentStores { [weak self] _, error in
            if let error {
                self?.loadError = error
                Log.store.fault("Chargement du store impossible : \(error.localizedDescription, privacy: .public)")
                ErrorHandler.shared.report(
                    HarmoniaError.persistenceFailure(error.localizedDescription), context: "CoreDataStack")
            }
        }

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        container.viewContext.undoManager = nil          // inutile ici, coûteux en mémoire
        container.viewContext.shouldDeleteInaccessibleFaults = true
    }

    var viewContext: NSManagedObjectContext { container.viewContext }

    /// Contexte d'arrière-plan prêt à l'emploi.
    func newBackgroundContext() -> NSManagedObjectContext {
        let context = container.newBackgroundContext()
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        context.undoManager = nil
        return context
    }

    /// Exécute un bloc d'écriture en arrière-plan et enregistre si nécessaire.
    ///
    /// La signature `async throws` évite la pyramide de fermetures et permet
    /// d'enchaîner naturellement les étapes d'un import.
    @discardableResult
    func performWrite<T>(_ body: @escaping (NSManagedObjectContext) throws -> T) async throws -> T {
        let context = newBackgroundContext()
        return try await withCheckedThrowingContinuation { continuation in
            context.perform {
                do {
                    let result = try body(context)
                    if context.hasChanges { try context.save() }
                    let subject = self.didSaveSubject
                    DispatchQueue.main.async { subject.send() }
                    continuation.resume(returning: result)
                } catch {
                    context.rollback()
                    Log.store.error("Écriture annulée : \(error.localizedDescription, privacy: .public)")
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Lecture en arrière-plan, sans enregistrement.
    func performRead<T>(_ body: @escaping (NSManagedObjectContext) throws -> T) async throws -> T {
        let context = newBackgroundContext()
        return try await withCheckedThrowingContinuation { continuation in
            context.perform {
                do { continuation.resume(returning: try body(context)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// Enregistrement synchrone du contexte principal, tolérant à l'absence de
    /// changement. Utilisé à la fermeture de l'application.
    func saveViewContext() {
        guard viewContext.hasChanges else { return }
        do {
            try viewContext.save()
            didSaveSubject.send()
        } catch {
            ErrorHandler.shared.report(
                HarmoniaError.persistenceFailure(error.localizedDescription), context: "saveViewContext")
        }
    }

    /// Supprime toutes les données (bouton « Réinitialiser la bibliothèque »).
    func wipeAllData() async throws {
        try await performWrite { context in
            for entity in ["CDPlayEvent", "CDPlaylistItem", "CDPlaylist", "CDTrack"] {
                let request = NSFetchRequest<NSFetchRequestResult>(entityName: entity)
                let delete = NSBatchDeleteRequest(fetchRequest: request)
                delete.resultType = .resultTypeObjectIDs
                let result = try context.execute(delete) as? NSBatchDeleteResult
                if let ids = result?.result as? [NSManagedObjectID], !ids.isEmpty {
                    // Une suppression par lot court-circuite le contexte : il
                    // faut fusionner les changements à la main.
                    NSManagedObjectContext.mergeChanges(
                        fromRemoteContextSave: [NSDeletedObjectsKey: ids],
                        into: [CoreDataStack.shared.viewContext, context])
                }
            }
        }
    }

    /// Taille du fichier de base, affichée dans les réglages.
    func storeSizeOnDisk() -> Int64 {
        guard let url = container.persistentStoreDescriptions.first?.url else { return 0 }
        let files = [url,
                     url.appendingPathExtension("shm" ),
                     url.appendingPathExtension("wal")]
        return files.reduce(0) { $0 + FileUtilities.fileSize(of: $1) }
    }
}
