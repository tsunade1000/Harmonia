import Foundation
import Combine

/// Recherche globale, indépendante de la section affichée.
///
/// Alimente le champ de recherche de la barre d'outils et propose des
/// résultats regroupés par type, à la manière de Spotlight.
@MainActor
final class SearchViewModel: ObservableObject {

    @Published var query: String = ""
    @Published private(set) var trackResults: [Track] = []
    @Published private(set) var albumResults: [Album] = []
    @Published private(set) var artistResults: [Artist] = []
    @Published private(set) var isSearching = false
    /// Requêtes récentes, proposées quand le champ est vide.
    @Published private(set) var recentQueries: [String] = []

    private let library: LibraryService
    private var cancellables = Set<AnyCancellable>()
    private var searchTask: Task<Void, Never>?
    private let recentKey = "search.recentQueries"
    private let maximumResults = 60

    init(library: LibraryService) {
        self.library = library
        recentQueries = UserDefaults.standard.stringArray(forKey: recentKey) ?? []

        $query
            .removeDuplicates()
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] value in self?.performSearch(value) }
            .store(in: &cancellables)
    }

    var hasResults: Bool {
        !trackResults.isEmpty || !albumResults.isEmpty || !artistResults.isEmpty
    }

    var isActive: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private func performSearch(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()

        guard !trimmed.isEmpty else {
            trackResults = []; albumResults = []; artistResults = []
            isSearching = false
            return
        }

        isSearching = true
        let tracks = library.tracks
        let service = library.searchService
        let limit = maximumResults

        searchTask = Task { @MainActor [weak self] in
            let matches = await Task.detached(priority: .userInitiated) { () -> [Track] in
                Array(service.search(trimmed, in: tracks).prefix(limit))
            }.value
            guard !Task.isCancelled, let self else { return }

            self.trackResults = matches
            // Les albums et artistes sont dérivés des pistes trouvées : un
            // album apparaît dès qu'une de ses pistes correspond.
            let albumKeys = Set(matches.map(\.albumKey))
            let artistKeys = Set(matches.map(\.artistKey))
            self.albumResults = self.library.albums.filter { albumKeys.contains($0.id) }.prefix(12).map { $0 }
            self.artistResults = self.library.artists.filter { artistKeys.contains($0.id) }.prefix(12).map { $0 }
            self.isSearching = false
        }
    }

    /// Mémorise une requête validée par l'utilisateur.
    func commitQuery() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        recentQueries.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        recentQueries.insert(trimmed, at: 0)
        if recentQueries.count > 8 { recentQueries.removeLast() }
        UserDefaults.standard.set(recentQueries, forKey: recentKey)
    }

    func clear() {
        query = ""
    }

    func clearRecentQueries() {
        recentQueries = []
        UserDefaults.standard.removeObject(forKey: recentKey)
    }
}
