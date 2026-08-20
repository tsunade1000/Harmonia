import SwiftUI

/// Navigation par artiste : liste à gauche, albums de l'artiste à droite.
struct ArtistsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var model: LibraryViewModel

    var body: some View {
        HSplitView {
            artistList
                .frame(minWidth: 200, idealWidth: 240, maxWidth: 340)
            detail
                .frame(minWidth: 340, maxWidth: .infinity)
        }
    }

    private var artistList: some View {
        List(model.artists, selection: artistBinding) { artist in
            HStack(spacing: 10) {
                AlbumArtView(track: environment.library.track(id: artist.trackIDs.first ?? UUID()),
                             size: 34, cornerRadius: 17)
                VStack(alignment: .leading, spacing: 1) {
                    Text(artist.name).lineLimit(1)
                    Text(artist.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .tag(artist.id)
            .contextMenu {
                Button("artist.play".localized) {
                    environment.player.play(tracks: environment.library.tracks(byArtist: artist),
                                            source: .artist(artist.name))
                }
                Button("album.shuffle".localized) {
                    environment.player.play(tracks: environment.library.tracks(byArtist: artist).shuffled(),
                                            source: .artist(artist.name))
                }
            }
        }
        .listStyle(.inset)
    }

    private var artistBinding: Binding<String?> {
        Binding(get: { model.focusedArtistID }, set: { model.focusedArtistID = $0 })
    }

    @ViewBuilder
    private var detail: some View {
        if let artist = model.focusedArtist {
            ArtistDetailView(artist: artist, model: model)
        } else {
            EmptyStateView(symbol: "music.mic",
                           title: "artist.selectPrompt".localized,
                           message: nil)
        }
    }
}

/// Détail d'un artiste : ses albums, puis ses pistes les plus écoutées.
struct ArtistDetailView: View {
    @EnvironmentObject private var environment: AppEnvironment
    let artist: Artist
    @ObservedObject var model: LibraryViewModel

    private var albums: [Album] {
        let ids = Set(artist.trackIDs)
        return environment.library.albums.filter { album in
            album.trackIDs.contains { ids.contains($0) }
        }
        .sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    private var topTracks: [Track] {
        environment.library.tracks(byArtist: artist)
            .sorted { $0.playCount > $1.playCount }
            .prefix(8)
            .map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                if !topTracks.isEmpty, topTracks.first?.playCount ?? 0 > 0 {
                    section(title: "artist.topTracks".localized) {
                        VStack(spacing: 2) {
                            ForEach(topTracks) { track in
                                HStack(spacing: 10) {
                                    AlbumArtView(track: track, size: 30, cornerRadius: 4)
                                    Text(track.displayTitle).lineLimit(1)
                                    Spacer()
                                    Text("stats.playCount".localized(track.playCount))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) {
                                    environment.player.play(track: track, source: .artist(artist.name))
                                }
                            }
                        }
                    }
                }

                section(title: "artist.albums".localized) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 18)], spacing: 20) {
                        ForEach(albums) { album in
                            VStack(alignment: .leading, spacing: 6) {
                                AlbumCoverView(album: album,
                                               representativeTrack: environment.library.track(id: album.trackIDs.first ?? UUID()),
                                               size: 140)
                                Text(album.title).font(.callout).lineLimit(1)
                                if let year = album.year {
                                    Text(String(year)).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 140, alignment: .leading)
                            .onTapGesture(count: 2) { environment.player.playAlbum(album) }
                            .onTapGesture {
                                model.section = .albums
                                model.focusedAlbumID = album.id
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private var header: some View {
        HStack(spacing: 18) {
            AlbumArtView(track: environment.library.track(id: artist.trackIDs.first ?? UUID()),
                         size: 96, cornerRadius: 48, showsShadow: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(artist.name).font(.system(size: 24, weight: .semibold))
                Text(artist.subtitle).foregroundStyle(.secondary)
                if !artist.genres.isEmpty {
                    Text(artist.genres.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Button {
                    environment.player.play(tracks: environment.library.tracks(byArtist: artist),
                                            source: .artist(artist.name))
                } label: {
                    Label("artist.play".localized, systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
            }
            Spacer()
        }
    }

    private func section<Content: View>(title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
    }
}

/// Navigation par genre.
struct GenresView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var model: LibraryViewModel

    @State private var selectedGenre: String?

    private var tracks: [Track] {
        guard let selectedGenre else { return [] }
        return environment.library.tracks.filter {
            $0.genre?.lowercased() == selectedGenre
        }
    }

    var body: some View {
        HSplitView {
            List(model.genres, selection: $selectedGenre) { genre in
                HStack {
                    Label(genre.name, systemImage: "guitars")
                    Spacer()
                    Text("\(genre.trackCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .tag(genre.id)
            }
            .listStyle(.inset)
            .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)

            if selectedGenre == nil {
                EmptyStateView(symbol: "guitars", title: "genre.selectPrompt".localized, message: nil)
            } else {
                GenreTrackList(tracks: tracks)
            }
        }
    }
}

private struct GenreTrackList: View {
    @EnvironmentObject private var environment: AppEnvironment
    let tracks: [Track]

    var body: some View {
        List {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                HStack(spacing: 10) {
                    AlbumArtView(track: track, size: 32, cornerRadius: 4)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.displayTitle).lineLimit(1)
                        Text(track.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(TimeUtilities.formatDuration(track.duration))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    environment.player.play(tracks: tracks, startingAt: index, source: .library)
                }
            }
        }
        .listStyle(.inset)
    }
}
