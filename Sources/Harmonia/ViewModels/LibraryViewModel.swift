import Foundation
import Combine
import SwiftUI

/// État de présentation de la bibliothèque : section choisie, tri, filtres,
/// sélection. Le contenu vient de `LibraryService` ; ce modèle ne fait que le
/// projeter pour l'affichage.
@MainActor
final class LibraryViewModel: ObservableObject {

    @Published var section: LibrarySection = .songs
    @Published var sortDescriptor: SortDescriptor = .default
    @Published var filter = LibraryFilter()
    @Published var viewStyle: LibraryViewStyle
    @Published var selection = Set<UUID>()
    /// Album ouvert dans la vue détaillée, le cas échéant.
    @Published var focusedAlbumID: String?
    @Published var focusedArtistID: String?
    @Published var showsFilterPopover = false

    /// Pistes réellement affichées, après filtrage, recherche et tri.
    @Published private(set) var displayedTracks: [Track] = []

    private let library: LibraryService
    private let playlists: PlaylistService
    private let preferences: UserPreferences
    private var cancellables = Set<AnyCancellable>()
    private var recomputeTask: Task<Void, Never>?

    init(library: LibraryService, playlists: PlaylistService, preferences: UserPreferences) {
        self.library = library
        self.playlists = playlists
        self.preferences = preferences
        self.viewStyle = preferences.libraryViewStyle

        // Toute modification d'un de ces éléments relance le calcul, avec un
        // léger amorti pour absorber la frappe au clavier.
        Publishers.Merge3(
            library.$tracks.map { _ in () }.eraseToAnyPublisher(),
            $section.map { _ in () }.eraseToAnyPublisher(),
            $sortDescriptor.map { _ in () }.eraseToAnyPublisher()
        )
        .merge(with: $filter.map { _ in () }.eraseToAnyPublisher())
        .debounce(for: .milliseconds(80), scheduler: RunLoop.main)
        .sink { [weak self] in self?.recompute() }
        .store(in: &cancellables)

        $viewStyle
            .sink { [weak self] style in self?.preferences.libraryViewStyle = style }
            .store(in: &cancellables)

        playlists.$playlists
            .sink { [weak self] _ in
                guard case .playlist = self?.section else { return }
                self?.recompute()
            }
            .store(in: &cancellables)

        recompute()
    }

    // MARK: - Calcul

    /// Recalcule la liste affichée.
    ///
    /// Le tri d'un grand tableau est renvoyé hors du thread principal : sur
    /// 50 000 pistes, il coûte plusieurs dizaines de millisecondes, largement
    /// de quoi faire tomber le défilement sous les 60 images par seconde.
    func recompute() {
        recomputeTask?.cancel()
        let base = baseTracks()
        let filter = self.filter
        let descriptor = self.sortDescriptor
        let searchService = library.searchService

        recomputeTask = Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> [Track] in
                var tracks = base.filter(filter.matchesFacets)
                if !filter.searchText.isEmpty {
                    tracks = searchService.search(filter.searchText, in: tracks)
                    // La recherche impose déjà un ordre par pertinence.
                    return tracks
                }
                return tracks.sorted(by: descriptor.comparator())
            }.value
            guard !Task.isCancelled else { return }
            self?.displayedTracks = result
        }
    }

    /// Pistes de la section courante, avant filtrage.
    private func baseTracks() -> [Track] {
        switch section {
        case .songs, .albums, .artists, .genres:
            return library.tracks
        case .favorites:
            return library.favoriteTracks
        case .recentlyAdded:
            return library.recentlyAddedTracks()
        case .recentlyPlayed:
            return library.recentlyPlayedTracks()
        case .playlist(let id):
            guard let playlist = playlists.playlist(id: id) else { return [] }
            return playlists.tracks(in: playlist)
        }
    }

    /// Les listes manuelles conservent leur ordre : le tri par colonne est
    /// alors désactivé, comme dans la plupart des lecteurs.
    var respectsManualOrder: Bool {
        guard case .playlist(let id) = section, let playlist = playlists.playlist(id: id) else { return false }
        return !playlist.isSmart && filter.searchText.isEmpty
    }

    // MARK: - Collections dérivées

    var albums: [Album] {
        guard filter.isActive else { return library.albums }
        let allowed = Set(displayedTracks.map(\.id))
        return library.albums.filter { album in album.trackIDs.contains { allowed.contains($0) } }
    }

    var artists: [Artist] {
        guard filter.isActive else { return library.artists }
        let allowed = Set(displayedTracks.map(\.id))
        return library.artists.filter { artist in artist.trackIDs.contains { allowed.contains($0) } }
    }

    var genres: [Genre] { library.genres }

    var focusedAlbum: Album? {
        focusedAlbumID.flatMap { id in library.albums.first { $0.id == id } }
    }

    var focusedArtist: Artist? {
        focusedArtistID.flatMap { id in library.artists.first { $0.id == id } }
    }

    // MARK: - Sélection

    var selectedTracks: [Track] {
        displayedTracks.filter { selection.contains($0.id) }
    }

    func selectAll() {
        selection = Set(displayedTracks.map(\.id))
    }

    func clearSelection() {
        selection.removeAll()
    }

    /// Index de la piste dans la liste affichée, pour démarrer la lecture au
    /// bon endroit.
    func index(of trackID: UUID) -> Int? {
        displayedTracks.firstIndex { $0.id == trackID }
    }

    // MARK: - Tri

    /// Bascule le tri sur une colonne : même colonne ⇒ inversion du sens.
    func toggleSort(_ field: SortField) {
        if sortDescriptor.field == field {
            sortDescriptor.ascending.toggle()
        } else {
            sortDescriptor = SortDescriptor(field: field, ascending: true)
        }
    }

    // MARK: - Titre et sous-titre

    var title: String {
        switch section {
        case .playlist(let id):
            return playlists.playlist(id: id)?.name ?? "sidebar.playlist".localized
        default:
            return section.localizedTitle
        }
    }

    var subtitle: String {
        let count = displayedTracks.count
        let duration = displayedTracks.reduce(0) { $0 + $1.duration }
        return "\("library.trackCount".localized(count)) · \(TimeUtilities.formatLongDuration(duration))"
    }
}
