import SwiftUI
import UniformTypeIdentifiers

/// Liste principale des pistes, avec colonnes triables, sélection multiple,
/// menu contextuel et glisser-déposer vers les listes de lecture.
///
/// `List` est préféré à `Table` (macOS 12 l'a introduit mais sans tri intégré
/// ni menus contextuels riches) : on garde ainsi la maîtrise du rendu des
/// lignes tout en conservant la virtualisation.
struct TrackListView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var model: LibraryViewModel
    /// Piste en cours, transmise **en valeur**.
    ///
    /// Lire `environment.player.currentTrack` ici ne suffirait pas : les
    /// propriétés stockées de cette vue resteraient identiques d'un
    /// rafraîchissement du parent à l'autre, et SwiftUI sauterait la
    /// réévaluation — l'indicateur de lecture restait figé sur l'ancienne piste.
    let currentTrackID: UUID?
    let isPlayingNow: Bool

    var body: some View {
        // La mesure porte sur le **conteneur**, pas sur le contenu. Mesurer le
        // contenu créait une boucle de rétroaction : des colonnes à largeur
        // fixe faisaient déborder la pile, la largeur relevée augmentait, ce
        // qui affichait encore plus de colonnes — et l'ensemble finissait
        // décalé sous la barre latérale.
        GeometryReader { geometry in
            layout(for: TrackColumns(width: geometry.size.width))
        }
    }

    private func layout(for columns: TrackColumns) -> some View {
        VStack(spacing: 0) {
            header(columns)
            Divider()
            content(columns)
        }
    }

    // MARK: - En-tête de colonnes

    private func header(_ columns: TrackColumns) -> some View {
        HStack(spacing: 12) {
            // `Color` sans hauteur définie s'étire verticalement sans limite et
            // gonflerait la bande d'en-tête ; `Spacer` reste plat.
            Spacer().frame(width: 40)
            columnButton("sort.title".localized, field: .title)
                .frame(maxWidth: .infinity, alignment: .leading)
            columnButton("sort.artist".localized, field: .artist)
                .frame(width: columns.artist, alignment: .leading)
            if columns.showsAlbum {
                columnButton("sort.album".localized, field: .album)
                    .frame(width: columns.album, alignment: .leading)
            }
            if columns.showsGenre {
                columnButton("sort.genre".localized, field: .genre)
                    .frame(width: columns.genre, alignment: .leading)
            }
            if columns.showsRating {
                columnButton("sort.rating".localized, field: .rating)
                    .frame(width: columns.rating, alignment: .leading)
            }
            columnButton("sort.duration".localized, field: .duration)
                .frame(width: 60, alignment: .trailing)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.thinMaterial)
    }

    private func columnButton(_ title: String, field: SortField) -> some View {
        Button {
            model.toggleSort(field)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if model.sortDescriptor.field == field, !model.respectsManualOrder {
                    Image(systemName: model.sortDescriptor.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.respectsManualOrder)
        .help(model.respectsManualOrder ? "sort.manualOrder".localized : "sort.help".localized(title))
    }

    // MARK: - Contenu

    @ViewBuilder
    private func content(_ columns: TrackColumns) -> some View {
        if model.displayedTracks.isEmpty {
            emptyState
        } else {
            List(selection: $model.selection) {
                ForEach(Array(model.displayedTracks.enumerated()), id: \.element.id) { index, track in
                    TrackRow(track: track,
                             index: index + 1,
                             isPlaying: currentTrackID == track.id,
                             isPlayingNow: isPlayingNow,
                             columns: columns)
                    .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { play(from: index) }
                    .contextMenu { contextMenu(for: track) }
                    .onDrag { dragItem(for: track) }
                }
                .onMove { offsets, destination in move(offsets, destination) }
            }
            .listStyle(.inset)
            .environment(\.defaultMinListRowHeight, 34)
        }
    }

    private var emptyState: some View {
        Group {
            if model.filter.isActive {
                EmptyStateView(symbol: "magnifyingglass",
                               title: "library.empty.filtered.title".localized,
                               message: "library.empty.filtered.message".localized,
                               actionTitle: "library.empty.filtered.action".localized) {
                    model.filter.reset()
                    environment.searchViewModel.clear()
                }
            } else {
                EmptyStateView(symbol: "music.note.list",
                               title: "library.empty.title".localized,
                               message: "library.empty.message".localized,
                               actionTitle: "library.empty.action".localized) {
                    Task { await environment.presentImportPanel() }
                }
            }
        }
    }

    // MARK: - Actions

    private func play(from index: Int) {
        environment.player.play(tracks: model.displayedTracks,
                                startingAt: index,
                                source: source(for: model.section))
    }

    private func source(for section: LibrarySection) -> QueueSource {
        switch section {
        case .playlist(let id):
            return .playlist(id, environment.playlists.playlist(id: id)?.name ?? "")
        default:
            return model.filter.searchText.isEmpty ? .library : .search
        }
    }

    private func move(_ offsets: IndexSet, _ destination: Int) {
        guard case .playlist(let id) = model.section, model.respectsManualOrder else { return }
        Task { await environment.playlists.move(from: offsets, to: destination, in: id) }
    }

    /// Un glisser transporte les identifiants pour le dépôt sur une liste.
    private func dragItem(for track: Track) -> NSItemProvider {
        let ids = model.selection.contains(track.id) ? Array(model.selection) : [track.id]
        let payload = ids.map(\.uuidString).joined(separator: "\n")
        return NSItemProvider(object: payload as NSString)
    }

    @ViewBuilder
    private func contextMenu(for track: Track) -> some View {
        let targets = model.selection.contains(track.id) && model.selection.count > 1
            ? model.selectedTracks
            : [track]

        Button("track.play".localized) {
            if let index = model.index(of: track.id) { play(from: index) }
        }
        Button("track.playNext".localized) {
            environment.player.playNext(trackIDs: targets.map(\.id))
        }
        Button("track.enqueue".localized) {
            environment.player.enqueue(trackIDs: targets.map(\.id))
        }

        Divider()

        Menu("track.addToPlaylist".localized) {
            ForEach(environment.playlists.playlists.filter { !$0.isSmart }) { playlist in
                Button(playlist.name) {
                    Task { await environment.playlists.addTracks(targets.map(\.id), to: playlist.id) }
                }
            }
            Divider()
            Button("playlist.new".localized) {
                Task {
                    let created = await environment.playlists.create(name: "playlist.newName".localized,
                                                                     trackIDs: targets.map(\.id))
                    model.section = .playlist(created.id)
                }
            }
        }

        Button(track.isFavorite ? "track.unfavorite".localized : "track.favorite".localized) {
            Task { for item in targets { await environment.library.toggleFavorite(item.id) } }
        }

        Menu("track.rate".localized) {
            ForEach(0...5, id: \.self) { value in
                Button(value == 0 ? "rating.none".localized : "rating.stars".localized(value)) {
                    Task { for item in targets { await environment.library.setRating(value, for: item.id) } }
                }
            }
        }

        Divider()

        Button("track.editTags".localized) {
            environment.tagEditorTargets = targets
        }
        Button("track.revealInFinder".localized) {
            NSWorkspace.shared.activateFileViewerSelecting(targets.map(\.url))
        }

        Menu("track.share".localized) {
            Button("track.copyInfo".localized) {
                SharingService.copyToPasteboard(track)
            }
            Button("track.shareSheet".localized) {
                SharingService.present(for: track, artwork: nil, relativeTo: nil)
            }
            Divider()
            ForEach(SharingService.OnlineService.allCases) { service in
                Button("track.searchOn".localized(service.displayName)) {
                    SharingService.openSearch(for: track, on: service)
                }
            }
        }

        Divider()

        Button("track.removeFromLibrary".localized, role: .destructive) {
            Task { await environment.library.removeTracks(ids: targets.map(\.id)) }
        }
        if case .playlist(let id) = model.section, model.respectsManualOrder {
            Button("track.removeFromPlaylist".localized, role: .destructive) {
                Task { await environment.playlists.removeTracks(ids: targets.map(\.id), from: id) }
            }
        }
    }
}

/// Largeurs de colonnes dérivées de la place réellement disponible.
///
/// Les colonnes secondaires disparaissent quand la fenêtre se resserre, et les
/// colonnes texte se compriment au lieu de forcer un débordement.
struct TrackColumns {
    let artist: CGFloat
    let album: CGFloat
    let genre: CGFloat = 110
    let rating: CGFloat = 80
    let showsAlbum: Bool
    let showsGenre: Bool
    let showsRating: Bool

    init(width: CGFloat) {
        showsAlbum = width > 640
        showsRating = width > 780
        showsGenre = width > 900
        artist = min(180, max(90, width * 0.22))
        album = min(180, max(90, width * 0.22))
    }
}

// MARK: - Ligne

/// Une ligne de la liste des pistes.
private struct TrackRow: View {
    @EnvironmentObject private var environment: AppEnvironment
    let track: Track
    let index: Int
    let isPlaying: Bool
    let isPlayingNow: Bool
    let columns: TrackColumns

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            leadingIndicator
                .frame(width: 40, alignment: .center)

            VStack(alignment: .leading, spacing: 1) {
                Text(track.displayTitle)
                    .lineLimit(1)
                    .foregroundStyle(track.isMissing ? .secondary : .primary)
                if track.isMissing {
                    Text("track.missing".localized)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(track.displayArtist)
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .frame(width: columns.artist, alignment: .leading)

            if columns.showsAlbum {
                Text(track.displayAlbum)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .frame(width: columns.album, alignment: .leading)
            }
            if columns.showsGenre {
                Text(track.genre ?? "—")
                    .lineLimit(1)
                    .foregroundStyle(.tertiary)
                    .frame(width: columns.genre, alignment: .leading)
            }
            if columns.showsRating {
                RatingControl(rating: ratingBinding, size: 10)
                    .frame(width: columns.rating, alignment: .leading)
            }

            HStack(spacing: 6) {
                if track.isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.pink)
                }
                Text(TimeUtilities.formatDuration(track.duration))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 60, alignment: .trailing)
        }
        .font(.callout)
        .padding(.vertical, 3)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isPlaying ? [.isSelected] : [])
    }

    /// Numéro de piste au repos, bouton de lecture au survol, indicateur animé
    /// pendant la lecture : le même espace sert trois usages.
    @ViewBuilder
    private var leadingIndicator: some View {
        if isPlaying {
            NowPlayingIndicator(isAnimating: isPlayingNow)
        } else if isHovering {
            Image(systemName: "play.fill")
                .font(.system(size: 11))
                .foregroundStyle(.primary)
        } else {
            Text("\(index)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    private var ratingBinding: Binding<Int> {
        Binding(
            get: { track.rating },
            set: { value in
                Task { await environment.library.setRating(value, for: track.id) }
            }
        )
    }

    private var accessibilityLabel: String {
        var parts = [track.displayTitle, track.displayArtist, track.displayAlbum]
        parts.append(TimeUtilities.formatDuration(track.duration))
        if track.rating > 0 { parts.append("rating.stars".localized(track.rating)) }
        if track.isFavorite { parts.append("track.favorite".localized) }
        return parts.joined(separator: ", ")
    }
}

/// Trois barres animées signalant la piste en cours.
struct NowPlayingIndicator: View {
    var isAnimating: Bool
    var color: Color = .accentColor

    @State private var phase: Double = 0

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 2.5, height: height(for: index))
            }
        }
        .frame(height: 14)
        .onAppear { start() }
        .onChange(of: isAnimating) { _ in start() }
        .accessibilityHidden(true)
    }

    /// Décalage de phase par barre pour éviter un mouvement synchrone,
    /// qui se lit mal à cette taille.
    private func height(for index: Int) -> CGFloat {
        guard isAnimating else { return 4 }
        let offset = Double(index) * 0.7
        return 4 + 8 * abs(sin(phase + offset))
    }

    private func start() {
        guard isAnimating else { return }
        withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
            phase = .pi
        }
    }
}
