import SwiftUI
import AppKit

/// Pochette d'album, chargée à la demande et mise en cache.
///
/// Le cache mémoire est consulté de façon **synchrone** avant toute tâche
/// asynchrone : dans une liste qui défile, passer par `await` pour une image
/// déjà en cache provoquerait un clignotement à chaque réutilisation de cellule.
struct AlbumArtView: View {
    let track: Track?
    var size: CGFloat = 48
    var cornerRadius: CGFloat = 6
    var showsShadow: Bool = false
    /// Cherche la pochette en ligne si elle est absente localement.
    var allowsNetworkFetch: Bool = false

    @State private var image: NSImage?
    @State private var isLoading = false

    private var cacheKey: String? {
        guard let track else { return nil }
        return track.artworkKey ?? ArtworkCache.key(artist: track.displayAlbumArtist, album: track.album)
    }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: showsShadow ? .black.opacity(0.28) : .clear,
                radius: showsShadow ? size * 0.06 : 0,
                y: showsShadow ? size * 0.03 : 0)
        .animation(.easeInOut(duration: 0.25), value: image != nil)
        .task(id: track?.id) { await load() }
        .accessibilityHidden(true)   // la piste porte déjà le libellé
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Color.secondary.opacity(0.18), Color.secondary.opacity(0.30)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note")
                .font(.system(size: size * 0.38, weight: .light))
                .foregroundStyle(.secondary)
        }
    }

    private func load() async {
        guard let track, let cacheKey else {
            image = nil
            return
        }
        // Cache mémoire : immédiat, sans passage par le disque.
        if let cached = ArtworkCache.shared.image(forKey: cacheKey) {
            image = cached
            return
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        var loaded = await MetadataService.shared.artwork(for: track)
        if loaded == nil, allowsNetworkFetch {
            loaded = await ArtworkService.shared.fetchArtwork(artist: track.displayAlbumArtist,
                                                              album: track.album)
        }
        guard !Task.isCancelled else { return }
        image = loaded
    }
}

/// Variante destinée à la grille d'albums : la clé de cache vient de l'album,
/// et non d'une piste particulière.
struct AlbumCoverView: View {
    let album: Album
    let representativeTrack: Track?
    var size: CGFloat = 160

    var body: some View {
        AlbumArtView(track: representativeTrack,
                     size: size,
                     cornerRadius: size * 0.045,
                     showsShadow: true,
                     allowsNetworkFetch: true)
    }
}
