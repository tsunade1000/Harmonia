import Foundation
import AppKit
import UniformTypeIdentifiers

/// Document de sauvegarde : la bibliothèque complète, sérialisée.
///
/// Le format est volontairement du JSON lisible plutôt qu'une copie du fichier
/// SQLite : il survit à un changement de modèle Core Data, se relit avec
/// n'importe quel outil, et se compare d'une version à l'autre.
struct LibraryBackup: Codable, Sendable {
    /// Incrémentée à chaque changement incompatible du format.
    static let currentVersion = 1

    var version: Int = LibraryBackup.currentVersion
    var createdAt: Date
    var applicationVersion: String
    var tracks: [Track]
    var playlists: [Playlist]
    var playHistory: [PlayEvent]

    var trackCount: Int { tracks.count }

    var summary: String {
        "backup.summary".localized(tracks.count, playlists.count)
    }
}

/// Formateur partagé : hors de la classe, il reste utilisable depuis
/// `BackupFile`, qui n'est pas isolé sur `@MainActor`.
private let backupDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter
}()

/// Métadonnées d'une sauvegarde présente sur disque.
struct BackupFile: Identifiable, Hashable, Sendable {
    let id: URL
    let url: URL
    let date: Date
    let byteSize: Int64

    var displayName: String {
        backupDateFormatter.string(from: date)
    }
}

/// Sauvegarde et restauration de la bibliothèque.
///
/// Une sauvegarde automatique est écrite au plus une fois par jour, et les
/// plus anciennes sont supprimées au-delà de `retainedBackupCount` — sans
/// quoi le dossier grossirait indéfiniment sur une grande bibliothèque.
@MainActor
final class BackupService: ObservableObject {

    @Published private(set) var backups: [BackupFile] = []
    @Published private(set) var isWorking = false
    @Published private(set) var lastBackupDate: Date?

    private let repository: LibraryRepository
    private unowned let library: LibraryService
    private unowned let playlists: PlaylistService

    /// Nombre de sauvegardes automatiques conservées.
    private let retainedBackupCount = 7
    /// Intervalle minimal entre deux sauvegardes automatiques.
    private let automaticInterval: TimeInterval = 24 * 3_600
    private static let lastBackupKey = "backup.lastDate"

    init(library: LibraryService,
         playlists: PlaylistService,
         repository: LibraryRepository = LibraryRepository()) {
        self.library = library
        self.playlists = playlists
        self.repository = repository
        self.lastBackupDate = UserDefaults.standard.object(forKey: Self.lastBackupKey) as? Date
        refreshList()
    }

    /// Dossier des sauvegardes automatiques.
    var directory: URL {
        let url = FileUtilities.applicationSupportDirectory.appendingPathComponent("Backups", isDirectory: true)
        FileUtilities.ensureDirectory(url)
        return url
    }

    // MARK: - Écriture

    /// Construit le document à partir de l'état courant.
    private func makeBackup() -> LibraryBackup {
        LibraryBackup(
            createdAt: Date(),
            applicationVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
            tracks: library.tracks,
            playlists: playlists.playlists,
            playHistory: library.playHistory)
    }

    /// Écrit une sauvegarde dans le dossier automatique.
    @discardableResult
    func createBackup() async -> URL? {
        isWorking = true
        defer { isWorking = false }

        let backup = makeBackup()
        let name = "Harmonia-\(Self.fileNameFormatter.string(from: backup.createdAt)).json"
        let url = directory.appendingPathComponent(name)

        do {
            try write(backup, to: url)
            lastBackupDate = backup.createdAt
            UserDefaults.standard.set(backup.createdAt, forKey: Self.lastBackupKey)
            pruneOldBackups()
            refreshList()
            Log.store.info("Sauvegarde écrite : \(name, privacy: .public)")
            return url
        } catch {
            ErrorHandler.shared.report(error, context: "BackupService.create")
            return nil
        }
    }

    /// Sauvegarde automatique au lancement, si la précédente date de plus d'un jour.
    func performAutomaticBackupIfNeeded() async {
        guard !library.tracks.isEmpty else { return }
        if let lastBackupDate, Date().timeIntervalSince(lastBackupDate) < automaticInterval { return }
        await createBackup()
    }

    /// Propose l'enregistrement d'une sauvegarde à l'emplacement choisi.
    func presentExportPanel() async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Harmonia-\(Self.fileNameFormatter.string(from: Date())).json"
        panel.message = "backup.export.message".localized
        if let type = UTTypeJSON { panel.allowedContentTypes = [type] }

        guard panel.runModal() == .OK, let url = panel.url else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try write(makeBackup(), to: url)
        } catch {
            ErrorHandler.shared.report(error, context: "BackupService.export")
        }
    }

    private func write(_ backup: LibraryBackup, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Lecture

    /// Relit un document de sauvegarde sans l'appliquer.
    func load(from url: URL) throws -> LibraryBackup {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw HarmoniaError.fileNotFound(url)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup: LibraryBackup
        do {
            backup = try decoder.decode(LibraryBackup.self, from: data)
        } catch {
            throw HarmoniaError.decodingFailed(error.localizedDescription)
        }
        guard backup.version <= LibraryBackup.currentVersion else {
            throw HarmoniaError.decodingFailed("backup.error.tooRecent".localized)
        }
        return backup
    }

    /// Restaure une sauvegarde.
    ///
    /// - Parameter replacingExisting: `true` efface la bibliothèque courante ;
    ///   `false` fusionne, en conservant la piste déjà présente en cas de
    ///   conflit sur le chemin de fichier.
    func restore(from url: URL, replacingExisting: Bool) async {
        isWorking = true
        defer { isWorking = false }

        do {
            let backup = try load(from: url)

            if replacingExisting {
                await library.resetLibrary()
                for playlist in playlists.playlists {
                    await playlists.delete(id: playlist.id)
                }
                try await repository.upsert(backup.tracks)
            } else {
                let existing = Set(library.tracks.map(\.url.path))
                let additions = backup.tracks.filter { !existing.contains($0.url.path) }
                try await repository.upsert(additions)
            }

            for playlist in backup.playlists {
                await playlists.save(playlist)
            }

            await library.load()
            await playlists.load()
            Log.store.info("Sauvegarde restaurée : \(backup.trackCount) piste(s)")
        } catch {
            ErrorHandler.shared.report(error, context: "BackupService.restore")
        }
    }

    /// Ouvre un sélecteur puis restaure le fichier choisi.
    func presentRestorePanel(replacingExisting: Bool) async {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "backup.restore.message".localized
        if let type = UTTypeJSON { panel.allowedContentTypes = [type] }
        panel.directoryURL = directory

        guard panel.runModal() == .OK, let url = panel.url else { return }
        await restore(from: url, replacingExisting: replacingExisting)
    }

    // MARK: - Entretien

    func refreshList() {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else {
            backups = []
            return
        }
        backups = contents
            .filter { $0.pathExtension.lowercased() == "json" }
            .map { url in
                BackupFile(id: url,
                           url: url,
                           date: FileUtilities.modificationDate(of: url) ?? .distantPast,
                           byteSize: FileUtilities.fileSize(of: url))
            }
            .sorted { $0.date > $1.date }
    }

    /// Supprime les sauvegardes excédentaires, les plus anciennes d'abord.
    private func pruneOldBackups() {
        refreshList()
        guard backups.count > retainedBackupCount else { return }
        for backup in backups.dropFirst(retainedBackupCount) {
            try? FileManager.default.removeItem(at: backup.url)
        }
    }

    func delete(_ backup: BackupFile) {
        try? FileManager.default.removeItem(at: backup.url)
        refreshList()
    }

    var totalDiskUsage: Int64 {
        backups.reduce(0) { $0 + $1.byteSize }
    }

    private static let fileNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
}

/// Type JSON pour les panneaux ; résolu par extension afin de rester
/// fonctionnel même si l'identifiant système venait à changer.
private var UTTypeJSON: UTType? {
    UTType(filenameExtension: "json")
}
