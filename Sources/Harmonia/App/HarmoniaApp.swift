import SwiftUI
import AppKit

/// Point d'entrée de l'application.
@main
struct HarmoniaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var environment = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            MainWindowView()
                .environmentObject(environment)
                .preferredColorScheme(environment.preferences.appearance.colorScheme)
                .accentColor(environment.theme.accentColor)
                .task {
                    appDelegate.attach(environment: environment)
                    await environment.bootstrap()
                }
        }
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands { HarmoniaCommands(environment: environment, delegate: appDelegate) }

        Settings {
            SettingsView()
                .environmentObject(environment)
                .accentColor(environment.theme.accentColor)
        }
    }
}

/// Menus de l'application.
///
/// Les raccourcis reprennent les conventions établies par les lecteurs macOS :
/// espace pour lire/suspendre, ⌘→ / ⌘← pour changer de piste, ⌘⌥→ / ⌘⌥← pour
/// se déplacer dans la piste.
struct HarmoniaCommands: Commands {
    @ObservedObject var environment: AppEnvironment
    let delegate: AppDelegate

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("playlist.new".localized) {
                environment.playlistViewModel.beginCreate()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("playlist.newSmart".localized) {
                environment.playlistViewModel.beginCreateSmart()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("import.panel.prompt".localized) {
                Task { await environment.presentImportPanel() }
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("settings.addFolder".localized) {
                Task { await environment.presentAddFolderPanel() }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Button("playlist.import".localized) {
                Task { await environment.playlistViewModel.presentImportPanel() }
            }
        }

        CommandMenu("menu.playback".localized) {
            Button(environment.player.isPlaying ? "player.pause".localized : "player.play".localized) {
                environment.player.togglePlayPause()
            }
            .keyboardShortcut(.space, modifiers: [])

            Button("player.next".localized) { environment.player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("player.previous".localized) { environment.player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)

            Divider()

            Button("player.skipForward".localized) { environment.player.skip(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("player.skipBackward".localized) { environment.player.skip(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

            Divider()

            Button("player.shuffle".localized) { environment.player.toggleShuffle() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("player.repeat".localized) { environment.player.cycleRepeatMode() }
                .keyboardShortcut("r", modifiers: [.command, .option])

            Divider()

            Button("player.volumeUp".localized) {
                environment.player.volume = min(1, environment.player.volume + 0.05)
            }
            .keyboardShortcut(.upArrow, modifiers: .command)

            Button("player.volumeDown".localized) {
                environment.player.volume = max(0, environment.player.volume - 0.05)
            }
            .keyboardShortcut(.downArrow, modifiers: .command)

            Button("player.mute".localized) { environment.player.isMuted.toggle() }
                .keyboardShortcut("m", modifiers: [.command, .control])
        }

        CommandGroup(after: .sidebar) {
            Button("menubar.miniPlayer".localized) { delegate.toggleMiniPlayer() }
                .keyboardShortcut("m", modifiers: [.command, .option])

            Button("player.queue".localized) { environment.showsQueue.toggle() }
                .keyboardShortcut("u", modifiers: .command)

            Button("player.equalizer".localized) { environment.showsEqualizer.toggle() }
                .keyboardShortcut("e", modifiers: [.command, .option])

            Button("player.lyrics".localized) { environment.showsLyrics.toggle() }
                .keyboardShortcut("l", modifiers: [.command, .option])

            Button("player.toggleDetail".localized) { environment.showsDetailPanel.toggle() }
                .keyboardShortcut("i", modifiers: .command)

            Divider()

            Button("stats.title".localized) { environment.showsStatistics = true }
                .keyboardShortcut("t", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .help) {
            Button("menu.help".localized) {
                if let url = URL(string: "https://github.com/") { NSWorkspace.shared.open(url) }
            }
        }
    }
}
