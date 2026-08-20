import SwiftUI

/// Grille d'albums, avec ouverture en vue détaillée.
struct AlbumGridView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var model: LibraryViewModel
    /// Voir `TrackListView` : transmise en valeur pour forcer la réévaluation.
    let currentTrackID: UUID?
    let isPlayingNow: Bool

    private let minimumCellWidth: CGFloat = 150

    var body: some View {
        if let album = model.focusedAlbum {
            AlbumDetailView(album: album, model: model,
                            currentTrackID: currentTrackID, isPlayingNow: isPlayingNow)
        } else if model.albums.isEmpty {
            EmptyStateView(symbol: "square.stack",
                           title: "library.empty.albums.title".localized,
                           message: "library.empty.message".localized,
                           actionTitle: "library.empty.action".localized) {
                Task { await environment.presentImportPanel() }
            }
        } else {
            grid
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumCellWidth), spacing: 20)],
                      spacing: 22) {
                ForEach(model.albums) { album in
                    AlbumCell(album: album,
                              representative: environment.library.track(id: album.trackIDs.first ?? UUID()))
                    .onTapGesture(count: 2) { play(album) }
                    .onTapGesture { model.focusedAlbumID = album.id }
                    .contextMenu { albumMenu(album) }
                }
            }
            .padding(20)
        }
    }

    private func play(_ album: Album) {
        environment.player.playAlbum(album)
    }

    @ViewBuilder
    private func albumMenu(_ album: Album) -> some View {
        Button("album.play".localized) { play(album) }
        Button("album.shuffle".localized) {
            let tracks = environment.library.tracks(inAlbum: album).shuffled()
            environment.player.play(tracks: tracks, source: .album(album.title))
        }
        Button("track.playNext".localized) {
            environment.player.playNext(trackIDs: album.trackIDs)
        }
        Button("track.enqueue".localized) {
            environment.player.enqueue(trackIDs: album.trackIDs)
        }
        Divider()
        Button("album.open".localized) { model.focusedAlbumID = album.id }
    }
}

/// Vignette d'un album dans la grille.
private struct AlbumCell: View {
    let album: Album
    let representative: Track?

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                AlbumCoverView(album: album, representativeTrack: representative, size: 160)
                if isHovering {
                    Circle()
                        .fill(.thinMaterial)
                        .frame(width: 42, height: 42)
                        .overlay(Image(systemName: "play.fill").font(.system(size: 16)))
                        .shadow(radius: 6)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .scaleEffect(isHovering ? 1.02 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(album.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(album.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let year = album.year {
                    Text(String(year))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: 160, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.18)) { isHovering = hovering }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(album.title), \(album.artist)")
    }
}

/// Détail d'un album : en-tête, liste des pistes groupées par disque.
struct AlbumDetailView: View {
    @EnvironmentObject private var environment: AppEnvironment
    let album: Album
    @ObservedObject var model: LibraryViewModel
    let currentTrackID: UUID?
    let isPlayingNow: Bool

    private var tracks: [Track] { environment.library.tracks(inAlbum: album) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                Divider()
                trackList
            }
            .padding(24)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.focusedAlbumID = nil
                } label: {
                    Label("action.back".localized, systemImage: "chevron.left")
                }
                .help("action.back".localized)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 22) {
            AlbumCoverView(album: album,
                           representativeTrack: tracks.first,
                           size: 190)

            VStack(alignment: .leading, spacing: 8) {
                Text(album.title)
                    .font(.system(size: 26, weight: .semibold))
                    .lineLimit(2)
                Text(album.artist)
                    .font(.title3)
                    .foregroundStyle(.secondary)

                Text(metadataLine)
                    .font(.callout)
                    .foregroundStyle(.tertiary)

                HStack(spacing: 10) {
                    Button {
                        environment.player.playAlbum(album)
                    } label: {
                        Label("album.play".localized, systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        environment.player.play(tracks: tracks.shuffled(), source: .album(album.title))
                    } label: {
                        Label("album.shuffle".localized, systemImage: "shuffle")
                    }

                    Menu {
                        Button("track.playNext".localized) {
                            environment.player.playNext(trackIDs: album.trackIDs)
                        }
                        Button("track.enqueue".localized) {
                            environment.player.enqueue(trackIDs: album.trackIDs)
                        }
                        Divider()
                        Button("track.editTags".localized) {
                            environment.tagEditorTargets = tracks
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .padding(.top, 6)
            }
            Spacer()
        }
    }

    private var metadataLine: String {
        var parts: [String] = []
        if let year = album.year { parts.append(String(year)) }
        if let genre = album.genre { parts.append(genre) }
        parts.append("library.trackCount".localized(album.trackCount))
        parts.append(TimeUtilities.formatLongDuration(album.totalDuration))
        return parts.joined(separator: " · ")
    }

    /// Les albums multi-disques sont présentés disque par disque, comme sur la
    /// pochette physique.
    private var trackList: some View {
        let grouped = Dictionary(grouping: tracks) { $0.discNumber ?? 1 }
        let discs = grouped.keys.sorted()

        return VStack(alignment: .leading, spacing: 18) {
            ForEach(discs, id: \.self) { disc in
                VStack(alignment: .leading, spacing: 4) {
                    if discs.count > 1 {
                        Text("album.disc".localized(disc))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 4)
                    }
                    ForEach(grouped[disc] ?? []) { track in
                        AlbumTrackRow(track: track,
                                      isPlaying: currentTrackID == track.id,
                                      isPlayingNow: isPlayingNow)
                        .onTapGesture(count: 2) {
                            environment.player.playAlbum(album, startingAt: track.id)
                        }
                    }
                }
            }
        }
    }
}

private struct AlbumTrackRow: View {
    @EnvironmentObject private var environment: AppEnvironment
    let track: Track
    let isPlaying: Bool
    let isPlayingNow: Bool

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if isPlaying {
                    NowPlayingIndicator(isAnimating: isPlayingNow)
                } else if isHovering {
                    Image(systemName: "play.fill").font(.system(size: 10))
                } else {
                    Text("\(track.trackNumber ?? 0)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 26, alignment: .center)

            Text(track.displayTitle)
                .lineLimit(1)
            Spacer()
            if track.isFavorite {
                Image(systemName: "heart.fill").font(.system(size: 9)).foregroundStyle(.pink)
            }
            RatingControl(rating: Binding(
                get: { track.rating },
                set: { value in Task { await environment.library.setRating(value, for: track.id) } }
            ), size: 10)
            Text(TimeUtilities.formatDuration(track.duration))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isHovering ? Color.primary.opacity(0.05) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}
