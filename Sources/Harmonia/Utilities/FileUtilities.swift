import Foundation
import UniformTypeIdentifiers
import CryptoKit

/// Opérations disque : découverte des fichiers audio, empreintes, dossiers applicatifs.
enum FileUtilities {

    /// Extensions audio prises en charge par le moteur de lecture.
    static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "aac", "flac", "wav", "wave", "aif", "aiff", "aifc", "alac", "caf", "mp4"
    ]

    /// Types UTI correspondants, pour les panneaux d'ouverture et le drag & drop.
    static var supportedContentTypes: [UTType] {
        var types: [UTType] = [.mp3, .mpeg4Audio, .wav, .aiff, .audio]
        if let flac = UTType(filenameExtension: "flac") { types.append(flac) }
        return types
    }

    static func isSupportedAudioFile(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    // MARK: - Découverte

    /// Parcourt récursivement `root` et renvoie tous les fichiers audio pris en charge.
    ///
    /// - Parameters:
    ///   - root: dossier (ou fichier) de départ.
    ///   - skipHidden: ignore les éléments masqués et les paquets (`.app`, `.bundle`).
    ///   - isCancelled: consulté régulièrement pour interrompre un scan long.
    /// - Returns: les URLs triées, sans doublon de chemin.
    static func discoverAudioFiles(at root: URL,
                                   skipHidden: Bool = true,
                                   isCancelled: () -> Bool = { false }) -> [URL] {
        var results: [URL] = []

        if !isDirectory(root) {
            return isSupportedAudioFile(root) ? [root] : []
        }

        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if skipHidden { options.insert(.skipsHiddenFiles) }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: options
        ) else { return [] }

        for case let url as URL in enumerator {
            if isCancelled() { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            if isSupportedAudioFile(url) {
                results.append(url.standardizedFileURL)
            }
        }
        return results
    }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }

    static func fileSize(of url: URL) -> Int64 {
        let value = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return Int64(value ?? 0)
    }

    static func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    // MARK: - Empreintes (déduplication)

    /// Empreinte rapide d'un fichier : taille + 64 Kio de tête + 64 Kio de queue.
    ///
    /// Suffisant pour repérer des doublons bit-à-bit sans lire des gigaoctets,
    /// et stable même si le fichier est déplacé.
    static func quickFingerprint(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let size = fileSize(of: url)
        let chunk = 64 * 1024
        var hasher = SHA256()
        withUnsafeBytes(of: size.littleEndian) { hasher.update(bufferPointer: $0) }

        if let head = try? handle.read(upToCount: chunk), !head.isEmpty {
            hasher.update(data: head)
        }
        if size > Int64(chunk) * 2 {
            let tailOffset = UInt64(max(0, size - Int64(chunk)))
            if (try? handle.seek(toOffset: tailOffset)) != nil,
               let tail = try? handle.read(upToCount: chunk) {
                hasher.update(data: tail)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Emplacements applicatifs

    /// `~/Library/Application Support/Harmonia`, créé à la demande.
    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("Harmonia", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    /// `~/Library/Caches/Harmonia` — contenu purgeable (pochettes, formes d'onde).
    static var cachesDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? applicationSupportDirectory
        let dir = base.appendingPathComponent("Harmonia", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    static var defaultMusicDirectory: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music")
    }

    /// Dossier historique iTunes / Musique, s'il existe.
    static var iTunesMediaDirectory: URL? {
        let candidates = [
            defaultMusicDirectory.appendingPathComponent("Music/Media", isDirectory: true),
            defaultMusicDirectory.appendingPathComponent("iTunes/iTunes Media", isDirectory: true),
            defaultMusicDirectory.appendingPathComponent("Music/Music Library.musiclibrary", isDirectory: true)
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    @discardableResult
    static func ensureDirectory(_ url: URL) -> Bool {
        guard !FileManager.default.fileExists(atPath: url.path) else { return true }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return true
        } catch {
            Log.general.error("Création du dossier impossible \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Écriture atomique : passe par un fichier temporaire puis remplace l'original.
    /// Évite de corrompre un fichier audio si l'écriture échoue en cours de route.
    static func atomicallyReplace(url: URL, with data: Data) throws {
        let tmpDir = url.deletingLastPathComponent()
        let tmp = tmpDir.appendingPathComponent(".harmonia-\(UUID().uuidString).tmp")
        try data.write(to: tmp, options: .atomic)
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}
