import SwiftUI
import UniformTypeIdentifiers

/// Barre latérale : navigation dans la bibliothèque et les listes de lecture.
struct SidebarView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var model: LibraryViewModel
    @ObservedObject var playlistModel: PlaylistViewModel
    /// Observée pour le compteur de favoris et la barre de progression d'import.
    @ObservedObject var library: LibraryService

    @State private var dropTargetID: UUID?

    var body: some View {
        List(selection: sectionBinding) {
            Section("sidebar.library".localized) {
                row(.songs)
                row(.albums)
                row(.artists)
                row(.genres)
            }

            Section("sidebar.collections".localized) {
                row(.favorites, badge: library.favoriteTracks.count)
                row(.recentlyAdded)
                row(.recentlyPlayed)
            }

            let groups = playlistModel.sortedPlaylists
            if !groups.pinned.isEmpty {
                Section("sidebar.pinned".localized) {
                    ForEach(groups.pinned) { playlistRow($0) }
                }
            }

            Section {
                ForEach(groups.others) { playlistRow($0) }
            } header: {
                HStack {
                    Text("sidebar.playlists".localized)
                    Spacer()
                    Menu {
                        Button("playlist.new".localized) { playlistModel.beginCreate() }
                        Button("playlist.newSmart".localized) { playlistModel.beginCreateSmart() }
                        Divider()
                        Button("playlist.import".localized) {
                            Task { await playlistModel.presentImportPanel() }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("playlist.new.help".localized)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { importProgressBar }
    }

    // MARK: - Lignes

    /// La sélection de `List` travaille sur un type unique ; `LibrarySection`
    /// étant un enum avec valeur associée, il fait office de tag directement.
    private var sectionBinding: Binding<LibrarySection?> {
        Binding(
            get: { model.section },
            set: { newValue in
                guard let newValue else { return }
                model.section = newValue
                model.clearSelection()
                model.focusedAlbumID = nil
                model.focusedArtistID = nil
            }
        )
    }

    private func row(_ section: LibrarySection, badge: Int? = nil) -> some View {
        Label {
            HStack {
                Text(section.localizedTitle)
                if let badge, badge > 0 {
                    Spacer()
                    Text("\(badge)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: section.symbolName)
        }
        .tag(section)
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        Label {
            HStack(spacing: 6) {
                Text(playlist.name)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(playlistModel.trackCount(of: playlist))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: playlist.symbolName)
                .foregroundStyle(playlist.isSmart ? Color.accentColor : Color.secondary)
        }
        .tag(LibrarySection.playlist(playlist.id))
        .contextMenu { playlistMenu(playlist) }
        .listRowBackground(
            dropTargetID == playlist.id
                ? RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.22))
                : nil
        )
        .onDrop(of: [.text], isTargeted: targetBinding(for: playlist)) { providers in
            handleDrop(providers, into: playlist)
        }
    }

    @ViewBuilder
    private func playlistMenu(_ playlist: Playlist) -> some View {
        Button("playlist.play".localized) {
            let tracks = environment.playlists.tracks(in: playlist)
            environment.player.play(tracks: tracks, source: .playlist(playlist.id, playlist.name))
        }
        Button("playlist.shufflePlay".localized) {
            let tracks = environment.playlists.tracks(in: playlist).shuffled()
            environment.player.play(tracks: tracks, source: .playlist(playlist.id, playlist.name))
        }
        Divider()
        Button(playlist.isPinned ? "playlist.unpin".localized : "playlist.pin".localized) {
            Task { await playlistModel.togglePin(playlist) }
        }
        Button("playlist.rename".localized) { playlistModel.beginRename(playlist) }
        if playlist.isSmart {
            Button("playlist.editRules".localized) { playlistModel.beginEditSmart(playlist) }
        }
        Button("playlist.duplicate".localized) {
            Task { await playlistModel.duplicate(playlist) }
        }
        Divider()
        Button("playlist.exportM3U".localized) {
            playlistModel.presentExportPanel(for: playlist, asXML: false)
        }
        Button("playlist.exportXML".localized) {
            playlistModel.presentExportPanel(for: playlist, asXML: true)
        }
        Divider()
        Button("playlist.delete".localized, role: .destructive) {
            Task { await playlistModel.delete(playlist) }
        }
    }

    // MARK: - Glisser-déposer

    private func targetBinding(for playlist: Playlist) -> Binding<Bool> {
        Binding(
            get: { dropTargetID == playlist.id },
            set: { isTargeted in
                // Les listes intelligentes ne reçoivent pas de dépôt : leur
                // contenu découle des règles.
                dropTargetID = (isTargeted && !playlist.isSmart) ? playlist.id : nil
            }
        )
    }

    private func handleDrop(_ providers: [NSItemProvider], into playlist: Playlist) -> Bool {
        guard !playlist.isSmart, let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let payload = object as? String else { return }
            let ids = payload.split(separator: "\n").compactMap { UUID(uuidString: String($0)) }
            guard !ids.isEmpty else { return }
            Task { @MainActor in
                await environment.playlists.addTracks(ids, to: playlist.id)
            }
        }
        return true
    }

    // MARK: - Import en cours

    @ViewBuilder
    private var importProgressBar: some View {
        if let progress = library.importProgress {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("import.inProgress".localized)
                        .font(.caption.weight(.medium))
                    Spacer()
                    Button {
                        library.cancelImport()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("import.cancel".localized)
                }
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
                Text("import.progressDetail".localized(progress.processed, progress.total))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .background(.thinMaterial)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
