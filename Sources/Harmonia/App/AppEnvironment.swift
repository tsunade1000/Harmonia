import Foundation
import SwiftUI
import Combine
import AppKit

/// Conteneur de dépendances de l'application.
///
/// Un unique objet est injecté dans l'environnement SwiftUI ; les vues y
/// puisent le service ou la vue-modèle dont elles ont besoin. Cela évite
/// d'empiler une dizaine d'`@EnvironmentObject` et rend l'ordre de
/// construction explicite : les services d'abord, les vues-modèles ensuite.
@MainActor
final class AppEnvironment: ObservableObject {

    // Services
    let preferences: UserPreferences
    let library: LibraryService
    let playlists: PlaylistService
    let scrobbler: ScrobbleService
    let nowPlaying: NowPlayingService
    let theme: ThemeService
    let errors: ErrorHandler
    let audioDevices: AudioDeviceService
    let backups: BackupService

    // Vues-modèles
    let player: PlayerViewModel
    let libraryViewModel: LibraryViewModel
    let playlistViewModel: PlaylistViewModel
    let searchViewModel: SearchViewModel
    let equalizer: EqualizerViewModel
    let visualizer: VisualizerViewModel

    /// Statistiques recalculées à la demande (onglet dédié).
    @Published private(set) var statistics: ListeningStatistics = .empty
    @Published private(set) var isReady = false
    /// Panneau latéral droit visible.
    @Published var showsDetailPanel = true
    @Published var showsQueue = false
    @Published var showsEqualizer = false
    @Published var showsLyrics = false
    @Published var showsStatistics = false
    /// Pistes ouvertes dans l'éditeur de tags ; vide = éditeur fermé.
    @Published var tagEditorTargets: [Track] = []
    /// Écran d'accueil du premier lancement.
    @Published var showsWelcome = false

    private var cancellables = Set<AnyCancellable>()

    init(inMemoryStore: Bool = false) {
        let preferences = UserPreferences.shared
        let repository = LibraryRepository(stack: inMemoryStore ? CoreDataStack(inMemory: true) : .shared)

        self.preferences = preferences
        self.errors = .shared
        self.library = LibraryService(repository: repository, preferences: preferences)
        self.playlists = PlaylistService(library: library, repository: repository)
        self.scrobbler = ScrobbleService(preferences: preferences)
        self.nowPlaying = NowPlayingService()
        self.theme = ThemeService(preferences: preferences)

        let engine = AudioEngineService()
        self.audioDevices = AudioDeviceService(engine: engine)
        self.backups = BackupService(library: library, playlists: playlists, repository: repository)
        self.player = PlayerViewModel(library: library,
                                      preferences: preferences,
                                      scrobbler: scrobbler,
                                      nowPlaying: nowPlaying,
                                      theme: theme,
                                      engine: engine)
        self.libraryViewModel = LibraryViewModel(library: library,
                                                 playlists: playlists,
                                                 preferences: preferences)
        self.playlistViewModel = PlaylistViewModel(service: playlists, library: library)
        self.searchViewModel = SearchViewModel(library: library)
        self.equalizer = EqualizerViewModel(engine: engine)
        self.visualizer = VisualizerViewModel(engine: engine, preferences: preferences)

        // La barre de recherche de la fenêtre pilote le filtre de la liste.
        searchViewModel.$query
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] query in
                self?.libraryViewModel.filter.searchText = query
            }
            .store(in: &cancellables)
    }

    /// Chargement initial, appelé une seule fois au lancement.
    func bootstrap() async {
        BookmarkStore.shared.restoreAllAccess()
        await library.load()
        await playlists.load()
        player.restoreCurrentTrackIfPossible()
        nowPlaying.requestNotificationAuthorization()
        await scrobbler.flushQueue()
        isReady = true

        // Entretien différé : ne retarde pas l'affichage de la fenêtre.
        Task.detached(priority: .background) { [weak self] in
            guard let self else { return }
            await self.playlists.pruneDeletedTracks()
            try? await LibraryRepository().trimPlayHistory(to: 20_000)
            await self.backups.performAutomaticBackupIfNeeded()
        }
    }

    /// Recalcule les statistiques (onglet « Statistiques »).
    func refreshStatistics() async {
        let tracks = library.tracks
        let history = library.playHistory
        let computed = await Task.detached(priority: .userInitiated) {
            StatisticsService.compute(tracks: tracks, history: history)
        }.value
        statistics = computed
    }

    /// Pistes recommandées, recalculées à la demande.
    func recommendations(limit: Int = 30) -> [Track] {
        StatisticsService.recommendations(tracks: library.tracks,
                                          history: library.playHistory,
                                          limit: limit)
    }

    // MARK: - Panneaux système

    /// Ouvre un sélecteur de fichiers et importe la sélection.
    /// - Parameter watch: surveille les dossiers choisis lors des rescans.
    func presentImportPanel(watch: Bool = true) async {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = "import.panel.message".localized
        panel.prompt = "import.panel.prompt".localized
        // `.folder` est indispensable : `allowedContentTypes` restreint aussi
        // ce qui est *sélectionnable*, et son absence neutralisait
        // `canChooseDirectories` — le bouton restait grisé sur un dossier.
        panel.allowedContentTypes = FileUtilities.supportedContentTypes + [.folder]

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        await library.importItems(at: panel.urls, watch: watch)
    }

    /// Ajoute un dossier à surveiller.
    func presentAddFolderPanel() async {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "import.folder.message".localized
        panel.prompt = "import.folder.prompt".localized

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        await library.importItems(at: panel.urls, watch: true)
    }

    /// Retire un dossier surveillé (les pistes déjà importées restent).
    func removeWatchedFolder(_ path: String) {
        preferences.watchedFolders.removeAll { $0 == path }
        BookmarkStore.shared.forget(url: URL(fileURLWithPath: path))
    }

    /// Enregistre tout ce qui doit l'être avant la fermeture.
    func flushBeforeTermination() {
        CoreDataStack.shared.saveViewContext()
    }
}
