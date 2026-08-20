import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Éditeur de tags, en mode simple ou par lot.
///
/// En édition multiple, un champ laissé sur « valeurs multiples » n'est pas
/// écrit : c'est la seule façon de modifier le genre de 40 pistes sans écraser
/// leurs titres respectifs.
struct TagEditorView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    let tracks: [Track]

    @State private var edit = TagEdit()
    @State private var fieldsTouched = Set<String>()
    @State private var artworkImage: NSImage?
    @State private var isWriting = false
    @State private var writeToFiles = true
    @State private var progress: Double = 0
    @State private var failures: [String] = []

    private var isBatch: Bool { tracks.count > 1 }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 18) {
                        artworkSection
                        fieldsSection
                    }
                    if !failures.isEmpty { failureList }
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(width: 620, height: 560)
        .task { await prepare() }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(isBatch ? "tags.batchTitle".localized(tracks.count) : "tags.title".localized)
                    .font(.headline)
                if !isBatch, let track = tracks.first {
                    Text(track.url.lastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
        }
        .padding(16)
    }

    // MARK: - Pochette

    private var artworkSection: some View {
        VStack(spacing: 8) {
            ZStack {
                if let artworkImage {
                    Image(nsImage: artworkImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.secondary.opacity(0.15))
                    Image(systemName: "photo")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 160, height: 160)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 6) {
                Button("tags.chooseArtwork".localized) { chooseArtwork() }
                    .controlSize(.small)
                Button {
                    artworkImage = nil
                    edit.artworkData = nil
                    edit.removeArtwork = true
                } label: {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .disabled(artworkImage == nil)
            }

            Button("tags.searchArtwork".localized) { Task { await searchArtwork() } }
                .controlSize(.small)
                .buttonStyle(.link)
        }
    }

    // MARK: - Champs

    private var fieldsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("tags.title".localized, key: "title", binding: stringBinding(\.title))
            field("tags.artist".localized, key: "artist", binding: stringBinding(\.artist))
            field("tags.albumArtist".localized, key: "albumArtist", binding: stringBinding(\.albumArtist))
            field("tags.album".localized, key: "album", binding: stringBinding(\.album))
            field("tags.composer".localized, key: "composer", binding: stringBinding(\.composer))
            field("tags.genre".localized, key: "genre", binding: stringBinding(\.genre))

            HStack(spacing: 10) {
                numberField("tags.year".localized, key: "year", binding: intBinding(\.year), width: 70)
                numberField("tags.trackNumber".localized, key: "trackNumber", binding: intBinding(\.trackNumber), width: 54)
                Text("/").foregroundStyle(.secondary).padding(.top, 16)
                numberField("tags.trackTotal".localized, key: "trackTotal", binding: intBinding(\.trackTotal), width: 54)
                numberField("tags.discNumber".localized, key: "discNumber", binding: intBinding(\.discNumber), width: 54)
                Text("/").foregroundStyle(.secondary).padding(.top, 16)
                numberField("tags.discTotal".localized, key: "discTotal", binding: intBinding(\.discTotal), width: 54)
            }

            Toggle("tags.compilation".localized, isOn: Binding(
                get: { edit.isCompilation ?? false },
                set: { edit.isCompilation = $0; fieldsTouched.insert("isCompilation") }
            ))

            VStack(alignment: .leading, spacing: 4) {
                Text("tags.comment".localized).font(.caption).foregroundStyle(.secondary)
                TextEditor(text: stringBinding(\.comment))
                    .font(.callout)
                    .frame(height: 50)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.3)))
            }

            if !isBatch {
                VStack(alignment: .leading, spacing: 4) {
                    Text("tags.lyrics".localized).font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: stringBinding(\.lyrics))
                        .font(.callout)
                        .frame(height: 90)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.3)))
                }
            }
        }
    }

    private func field(_ label: String, key: String, binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder(for: key), text: binding)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func numberField(_ label: String, key: String,
                             binding: Binding<String>, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField("", text: binding)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
        }
    }

    private func placeholder(for key: String) -> String {
        isBatch && !fieldsTouched.contains(key) ? "tags.multipleValues".localized : ""
    }

    private var failureList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("tags.writeErrors".localized(failures.count), systemImage: "exclamationmark.triangle")
                .font(.callout.weight(.medium))
                .foregroundStyle(.orange)
            ForEach(failures, id: \.self) { message in
                Text("• \(message)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Pied

    private var footer: some View {
        HStack {
            Toggle("tags.writeToFiles".localized, isOn: $writeToFiles)
                .help("tags.writeToFiles.help".localized)
            Spacer()
            if isWriting {
                ProgressView(value: progress).frame(width: 120)
            }
            Button("action.cancel".localized) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("action.save".localized) { Task { await save() } }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(isWriting)
        }
        .padding(16)
    }

    // MARK: - Liaisons

    /// Chaque champ mémorise le fait d'avoir été modifié : en édition par lot,
    /// seuls les champs touchés sont écrits.
    private func stringBinding(_ keyPath: WritableKeyPath<TagEdit, String?>) -> Binding<String> {
        let key = String(describing: keyPath)
        return Binding(
            get: { edit[keyPath: keyPath] ?? "" },
            set: { value in
                edit[keyPath: keyPath] = value
                fieldsTouched.insert(key)
            }
        )
    }

    private func intBinding(_ keyPath: WritableKeyPath<TagEdit, Int?>) -> Binding<String> {
        let key = String(describing: keyPath)
        return Binding(
            get: { edit[keyPath: keyPath].map(String.init) ?? "" },
            set: { value in
                edit[keyPath: keyPath] = Int(value.filter(\.isNumber))
                fieldsTouched.insert(key)
            }
        )
    }

    // MARK: - Chargement

    private func prepare() async {
        guard let first = tracks.first else { return }

        if isBatch {
            // Ne préremplir que les champs communs à toutes les pistes.
            edit = TagEdit()
            if tracks.allSatisfy({ $0.artist == first.artist }) { edit.artist = first.artist }
            if tracks.allSatisfy({ $0.album == first.album }) { edit.album = first.album }
            if tracks.allSatisfy({ $0.albumArtist == first.albumArtist }) { edit.albumArtist = first.albumArtist }
            if tracks.allSatisfy({ $0.genre == first.genre }) { edit.genre = first.genre }
            if tracks.allSatisfy({ $0.year == first.year }) { edit.year = first.year }
            if tracks.allSatisfy({ $0.isCompilation == first.isCompilation }) {
                edit.isCompilation = first.isCompilation
            }
        } else {
            edit = TagEdit(from: first)
        }
        artworkImage = await MetadataService.shared.artwork(for: first)
    }

    private func chooseArtwork() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let image = NSImage(contentsOf: url) else { return }
        artworkImage = image
        // Réduction avant intégration : une pochette de 8 Mio alourdirait
        // inutilement chaque fichier du lot.
        edit.artworkData = ImageUtilities.jpegData(from: image, maxDimension: 1000, quality: 0.88)
        edit.removeArtwork = false
    }

    private func searchArtwork() async {
        guard let first = tracks.first else { return }
        let image = await ArtworkService.shared.fetchArtwork(artist: first.displayAlbumArtist,
                                                             album: first.album)
        guard let image else { return }
        artworkImage = image
        edit.artworkData = ImageUtilities.jpegData(from: image, maxDimension: 1000, quality: 0.88)
        edit.removeArtwork = false
    }

    // MARK: - Enregistrement

    private func save() async {
        isWriting = true
        failures = []
        defer { isWriting = false }

        var effective = edit
        if isBatch {
            // Les champs jamais touchés restent à `nil` et ne sont pas écrits.
            if !fieldsTouched.contains(where: { $0.contains("title") }) { effective.title = nil }
            if !fieldsTouched.contains(where: { $0.contains("lyrics") }) { effective.lyrics = nil }
            if !fieldsTouched.contains(where: { $0.contains("comment") }) { effective.comment = nil }
            if !fieldsTouched.contains(where: { $0.contains("trackNumber") }) { effective.trackNumber = nil }
        }

        var updated: [Track] = []
        for (index, track) in tracks.enumerated() {
            var result = effective.applied(to: track)

            if writeToFiles, track.format.supportsTagWriting {
                do {
                    try await MetadataService.shared.write(effective, to: track)
                } catch {
                    failures.append("\(track.url.lastPathComponent) — \(error.localizedDescription)")
                }
            } else if writeToFiles {
                failures.append("\(track.url.lastPathComponent) — \("tags.formatUnsupported".localized)")
            }

            // La pochette modifiée doit rafraîchir le cache, sinon l'ancienne
            // image resterait affichée.
            if let artworkImage, effective.artworkData != nil {
                let key = ArtworkCache.key(artist: result.displayAlbumArtist, album: result.album)
                ArtworkCache.shared.store(artworkImage, forKey: key)
                result.artworkKey = key
            }

            updated.append(result)
            progress = Double(index + 1) / Double(tracks.count)
        }

        await environment.library.update(updated)
        if failures.isEmpty { dismiss() }
    }
}
