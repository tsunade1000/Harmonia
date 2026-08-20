import AppKit
import SwiftUI
import Combine

/// Délégué d'application : intégrations AppKit que SwiftUI ne couvre pas
/// (menu du Dock, élément de barre des menus, mini-lecteur, Touch Bar,
/// sauvegarde à la fermeture).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {

    private var environment: AppEnvironment?
    private let menuBar = MenuBarController()
    private var miniPlayer: MiniPlayerWindowController?
    private var touchBarController: TouchBarController?
    private var cancellables = Set<AnyCancellable>()

    /// Reçoit le conteneur une fois SwiftUI initialisé.
    func attach(environment: AppEnvironment) {
        guard self.environment == nil else { return }
        self.environment = environment

        menuBar.attach(to: environment)
        menuBar.onActivate = { [weak self] in self?.activateMainWindow() }
        menuBar.onToggleMiniPlayer = { [weak self] in self?.toggleMiniPlayer() }

        touchBarController = TouchBarController(environment: environment)

        environment.preferences.$miniPlayerAlwaysOnTop
            .sink { [weak self] isFloating in
                self?.miniPlayer?.applyFloatingPreference(isFloating)
            }
            .store(in: &cancellables)

        // Le badge du Dock affiche l'avancement de l'import.
        environment.library.$importProgress
            .sink { progress in
                NSApp.dockTile.badgeLabel = progress.map { "\(Int($0.fraction * 100)) %" }
                NSApp.dockTile.display()
            }
            .store(in: &cancellables)
    }

    // MARK: - Cycle de vie

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaultsManager.registerDefaults()
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// L'application reste active sans fenêtre : le mini-lecteur ou l'élément
    /// de barre des menus suffisent à contrôler la lecture.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard let environment else { return true }
        let hasAlternativeUI = environment.preferences.showMenuBarItem || (miniPlayer?.isVisible ?? false)
        return !hasAlternativeUI
    }

    func applicationWillTerminate(_ notification: Notification) {
        environment?.flushBeforeTermination()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { activateMainWindow() }
        return true
    }

    /// Ouverture de fichiers depuis le Finder (double-clic, glisser sur le Dock).
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let environment else { return }
        let audioFiles = urls.filter { FileUtilities.isSupportedAudioFile($0) || FileUtilities.isDirectory($0) }
        let playlists = urls.filter { ["m3u", "m3u8", "xml"].contains($0.pathExtension.lowercased()) }

        Task {
            if !audioFiles.isEmpty {
                await environment.library.importItems(at: audioFiles)
                // Lecture immédiate du premier fichier ouvert.
                if let first = audioFiles.first(where: { FileUtilities.isSupportedAudioFile($0) }),
                   let track = environment.library.tracks.first(where: { $0.url.path == first.standardizedFileURL.path }) {
                    environment.player.play(track: track)
                }
            }
            for playlist in playlists {
                _ = await environment.playlists.importPlaylist(from: playlist)
            }
        }
    }

    // MARK: - Continuité (Handoff)

    /// Le système annonce qu'une activité venue d'un autre appareil peut être
    /// reprise. Répondre `true` évite l'alerte « impossible de continuer ».
    func application(_ application: NSApplication,
                     willContinueUserActivityWithType userActivityType: String) -> Bool {
        userActivityType == HandoffPublisher.activityType
    }

    func application(_ application: NSApplication,
                     continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard let environment else { return false }
        activateMainWindow()
        let resumed = environment.player.resume(from: userActivity)
        if !resumed {
            // La piste n'existe pas ici : on le dit plutôt que d'échouer en silence.
            ErrorHandler.shared.report(
                HarmoniaError.fileNotFound(URL(fileURLWithPath: userActivity.title ?? "?")),
                context: "Handoff")
        }
        return resumed
    }

    func application(_ application: NSApplication,
                     didFailToContinueUserActivityWithType userActivityType: String,
                     error: any Error) {
        Log.general.notice("Continuité interrompue : \(error.localizedDescription, privacy: .public)")
    }

    // MARK: - Menu du Dock

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let environment else { return nil }
        let menu = NSMenu()

        if let track = environment.player.currentTrack {
            let item = NSMenuItem(title: "\(track.displayTitle) — \(track.displayArtist)",
                                  action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            menu.addItem(.separator())
        }

        menu.addItem(dockItem(environment.player.isPlaying ? "player.pause".localized
                                                           : "player.play".localized) {
            environment.player.togglePlayPause()
        })
        menu.addItem(dockItem("player.next".localized) { environment.player.next() })
        menu.addItem(dockItem("player.previous".localized) { environment.player.previous() })
        menu.addItem(.separator())
        menu.addItem(dockItem("menubar.miniPlayer".localized) { [weak self] in self?.toggleMiniPlayer() })
        return menu
    }

    private func dockItem(_ title: String, action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(DockAction.invoke), keyEquivalent: "")
        let target = DockAction(action: action)
        item.target = target
        item.representedObject = target
        return item
    }

    // MARK: - Fenêtres

    func activateMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        // La fenêtre principale est celle créée par le `WindowGroup` ; on la
        // reconnaît à son contenu hébergé, les panneaux étant exclus.
        if let window = NSApp.windows.first(where: { $0.contentViewController is NSHostingController<AnyView> })
            ?? NSApp.windows.first(where: { $0.styleMask.contains(.titled) && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    func toggleMiniPlayer() {
        guard let environment else { return }
        if miniPlayer == nil {
            miniPlayer = MiniPlayerWindowController(environment: environment)
        }
        miniPlayer?.toggle()
    }
}

/// Cible Objective-C pour les éléments du menu du Dock.
private final class DockAction: NSObject {
    private let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
}
