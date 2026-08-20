import SwiftUI
import AppKit
import CoreAudio

/// Fenêtre de réglages, organisée en onglets comme le veut la convention macOS.
struct SettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment

    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("settings.general".localized, systemImage: "gearshape") }
            PlaybackSettingsView()
                .tabItem { Label("settings.playback".localized, systemImage: "play.circle") }
            LibrarySettingsView()
                .tabItem { Label("settings.library".localized, systemImage: "music.note.list") }
            ScrobbleSettingsView()
                .tabItem { Label("settings.scrobbling".localized, systemImage: "waveform") }
            AdvancedSettingsView()
                .tabItem { Label("settings.advanced".localized, systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 560, height: 430)
    }
}

// MARK: - Général

struct GeneralSettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment

    var body: some View {
        Form {
            Section {
                Picker("settings.appearance".localized,
                       selection: Binding(get: { environment.preferences.appearance },
                                          set: { environment.preferences.appearance = $0 })) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.localizedName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker("settings.accent".localized,
                       selection: Binding(get: { environment.theme.palette },
                                          set: { environment.theme.palette = $0 })) {
                    ForEach(AccentPalette.allCases) { palette in
                        HStack {
                            Circle().fill(palette.color).frame(width: 10, height: 10)
                            Text(palette.localizedName)
                        }
                        .tag(palette)
                    }
                }

                Toggle("settings.artworkTint".localized,
                       isOn: Binding(get: { environment.preferences.useArtworkTint },
                                     set: { environment.preferences.useArtworkTint = $0 }))
                Toggle("settings.reduceMotion".localized,
                       isOn: Binding(get: { environment.preferences.reduceMotion },
                                     set: { environment.preferences.reduceMotion = $0 }))
            } header: {
                Text("settings.appearance.section".localized)
            }

            Section {
                Toggle("settings.menuBarItem".localized,
                       isOn: Binding(get: { environment.preferences.showMenuBarItem },
                                     set: { environment.preferences.showMenuBarItem = $0 }))
                Toggle("settings.miniPlayerOnTop".localized,
                       isOn: Binding(get: { environment.preferences.miniPlayerAlwaysOnTop },
                                     set: { environment.preferences.miniPlayerAlwaysOnTop = $0 }))
                Picker("settings.visualizer".localized,
                       selection: Binding(get: { environment.visualizer.style },
                                          set: { environment.visualizer.style = $0 })) {
                    ForEach(VisualizerStyle.allCases) { style in
                        Text(style.localizedName).tag(style)
                    }
                }
            } header: {
                Text("settings.interface.section".localized)
            }
        }
        .padding(20)
    }
}

// MARK: - Lecture

struct PlaybackSettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment

    private var preferences: UserPreferences { environment.preferences }

    /// Sélection de la sortie : `nil` signifie « suivre le système ».
    private var outputBinding: Binding<AudioDeviceID?> {
        Binding(
            get: { environment.audioDevices.selectedDeviceID },
            set: { identifier in
                let device = environment.audioDevices.devices.first { $0.id == identifier }
                environment.audioDevices.select(device)
            })
    }

    var body: some View {
        Form {
            Section {
                Toggle("settings.gapless".localized,
                       isOn: Binding(get: { preferences.gaplessEnabled },
                                     set: { preferences.gaplessEnabled = $0 }))
                    .help("settings.gapless.help".localized)

                Toggle("settings.crossfade".localized,
                       isOn: Binding(get: { preferences.crossfadeEnabled },
                                     set: { preferences.crossfadeEnabled = $0 }))

                if preferences.crossfadeEnabled {
                    HStack {
                        Text("settings.crossfadeDuration".localized)
                        Slider(value: Binding(get: { preferences.crossfadeDuration },
                                              set: { preferences.crossfadeDuration = $0 }),
                               in: 1...12, step: 0.5)
                        Text(String(format: "%.1f s", preferences.crossfadeDuration))
                            .font(.callout.monospacedDigit())
                            .frame(width: 48, alignment: .trailing)
                    }
                    Text("settings.crossfade.help".localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("settings.transitions".localized)
            }

            Section {
                Toggle("settings.normalization".localized,
                       isOn: Binding(get: { preferences.volumeNormalization },
                                     set: { preferences.volumeNormalization = $0 }))
                if preferences.volumeNormalization {
                    HStack {
                        Text("settings.normalizationTarget".localized)
                        Slider(value: Binding(get: { preferences.normalizationTarget },
                                              set: { preferences.normalizationTarget = $0 }),
                               in: -24...(-6), step: 1)
                        Text("\(Int(preferences.normalizationTarget)) dB")
                            .font(.callout.monospacedDigit())
                            .frame(width: 56, alignment: .trailing)
                    }
                    Text("settings.normalization.help".localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("settings.volume".localized)
            }

            Section {
                Toggle("eq.enabled".localized,
                       isOn: Binding(get: { environment.equalizer.isEnabled },
                                     set: { environment.equalizer.isEnabled = $0 }))
                Button("settings.openEqualizer".localized) {
                    environment.showsEqualizer = true
                }
            } header: {
                Text("player.equalizer".localized)
            }

            Section {
                Picker("settings.outputDevice".localized, selection: outputBinding) {
                    Text("settings.outputSystemDefault".localized).tag(AudioDeviceID?.none)
                    ForEach(environment.audioDevices.devices) { device in
                        Label(device.name, systemImage: device.transport.symbolName)
                            .tag(AudioDeviceID?.some(device.id))
                    }
                }
                Button("settings.refreshDevices".localized) {
                    environment.audioDevices.refresh()
                }
                Text("settings.output.help".localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("settings.output".localized)
            }
        }
        .padding(20)
    }
}

// MARK: - Bibliothèque

struct LibrarySettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @State private var isRescanning = false

    var body: some View {
        Form {
            Section {
                if environment.preferences.watchedFolders.isEmpty {
                    Text("settings.noFolders".localized)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(environment.preferences.watchedFolders, id: \.self) { path in
                        HStack {
                            Image(systemName: "folder")
                                .foregroundStyle(.secondary)
                            Text((path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                environment.removeWatchedFolder(path)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack {
                    Button("settings.addFolder".localized) {
                        Task { await environment.presentAddFolderPanel() }
                    }
                    Button(isRescanning ? "settings.rescanning".localized : "settings.rescan".localized) {
                        Task {
                            isRescanning = true
                            await environment.library.rescanWatchedFolders()
                            isRescanning = false
                        }
                    }
                    .disabled(isRescanning || environment.preferences.watchedFolders.isEmpty)
                }
            } header: {
                Text("settings.watchedFolders".localized)
            } footer: {
                Text("settings.watchedFolders.help".localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("settings.autoArtwork".localized,
                       isOn: Binding(get: { environment.preferences.autoDownloadArtwork },
                                     set: { environment.preferences.autoDownloadArtwork = $0 }))
                Text("settings.autoArtwork.help".localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("settings.metadata".localized)
            }

            Section {
                settingsRow("settings.trackCount".localized,
                            value: "\(environment.library.tracks.count)")
                settingsRow("settings.totalDuration".localized,
                            value: TimeUtilities.formatLongDuration(environment.library.totalDuration))
                settingsRow("settings.storeSize".localized,
                            value: ByteCountFormatter.string(fromByteCount: CoreDataStack.shared.storeSizeOnDisk(),
                                                             countStyle: .file))
            } header: {
                Text("settings.statistics".localized)
            }
        }
        .padding(20)
    }
}

// MARK: - Last.fm

struct ScrobbleSettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment

    private var scrobbler: ScrobbleService { environment.scrobbler }

    var body: some View {
        Form {
            Section {
                Toggle("settings.scrobblingEnabled".localized,
                       isOn: Binding(get: { environment.preferences.scrobblingEnabled },
                                     set: { environment.preferences.scrobblingEnabled = $0 }))

                TextField("settings.apiKey".localized,
                          text: Binding(get: { environment.preferences.lastFMAPIKey },
                                        set: { environment.preferences.lastFMAPIKey = $0 }))
                SecureField("settings.apiSecret".localized,
                            text: Binding(get: { environment.preferences.lastFMSecret },
                                          set: { environment.preferences.lastFMSecret = $0 }))

                Text("settings.apiKey.help".localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("settings.apiKey.link".localized,
                     destination: URL(string: "https://www.last.fm/api/account/create")!)
                    .font(.caption)
            } header: {
                Text("settings.credentials".localized)
            }

            Section {
                switch scrobbler.authenticationState {
                case .signedOut:
                    HStack {
                        Text("settings.notConnected".localized).foregroundStyle(.secondary)
                        Spacer()
                        Button("settings.connect".localized) {
                            Task { await scrobbler.beginAuthentication() }
                        }
                        .disabled(!scrobbler.isConfigured)
                    }
                case .awaitingApproval:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("settings.awaitingApproval".localized)
                            .font(.callout)
                        Button("settings.completeConnection".localized) {
                            Task { await scrobbler.completeAuthentication() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                case .signedIn(let username):
                    HStack {
                        Label(username, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("settings.disconnect".localized) { scrobbler.signOut() }
                    }
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 6) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .font(.callout)
                        Button("settings.retry".localized) {
                            Task { await scrobbler.beginAuthentication() }
                        }
                    }
                }

                if scrobbler.pendingCount > 0 {
                    HStack {
                        Text("settings.pendingScrobbles".localized(scrobbler.pendingCount))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("settings.sendNow".localized) {
                            Task { await scrobbler.flushQueue() }
                        }
                    }
                }
            } header: {
                Text("settings.account".localized)
            }
        }
        .padding(20)
    }
}

// MARK: - Avancé

struct AdvancedSettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @State private var isConfirmingReset = false
    @State private var duplicateGroups: [[Track]] = []

    var body: some View {
        Form {
            Section {
                settingsRow("settings.artworkCache".localized,
                            value: ByteCountFormatter.string(fromByteCount: ArtworkCache.shared.diskUsage(),
                                                             countStyle: .file))
                Button("settings.purgeArtworkCache".localized) {
                    ArtworkCache.shared.purge()
                    ArtworkService.shared.clearAttemptCache()
                }
            } header: {
                Text("settings.cache".localized)
            }

            Section {
                Button("settings.findDuplicates".localized) {
                    duplicateGroups = environment.library.findDuplicateGroups()
                }
                if !duplicateGroups.isEmpty {
                    Text("settings.duplicatesFound".localized(duplicateGroups.count))
                        .font(.callout)
                        .foregroundStyle(.orange)
                    ForEach(Array(duplicateGroups.prefix(5).enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.first?.displayTitle ?? "")
                                .font(.callout.weight(.medium))
                            ForEach(group) { track in
                                Text(track.url.path)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }

                Button("settings.removeMissing".localized) {
                    Task { await environment.library.removeMissingTracks() }
                }
                Button("settings.verifyFiles".localized) {
                    Task { await environment.library.verifyFileAvailability() }
                }
            } header: {
                Text("settings.maintenance".localized)
            }

            Section {
                if let last = environment.backups.lastBackupDate {
                    settingsRow("settings.lastBackup".localized,
                                value: TimeUtilities.relativeDate(last))
                } else {
                    Text("settings.noBackups".localized)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("settings.backupNow".localized) {
                        Task { await environment.backups.createBackup() }
                    }
                    .disabled(environment.backups.isWorking)

                    Button("settings.exportBackup".localized) {
                        Task { await environment.backups.presentExportPanel() }
                    }
                    Button("settings.restoreBackup".localized) {
                        Task { await environment.backups.presentRestorePanel(replacingExisting: false) }
                    }
                }

                if !environment.backups.backups.isEmpty {
                    ForEach(environment.backups.backups.prefix(5)) { backup in
                        HStack {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.secondary)
                            Text(backup.displayName)
                                .font(.callout)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: backup.byteSize, countStyle: .file))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Button {
                                Task { await environment.backups.restore(from: backup.url,
                                                                         replacingExisting: false) }
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                            }
                            .buttonStyle(.plain)
                            .help("settings.restoreThis".localized)

                            Button {
                                environment.backups.delete(backup)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                Text("settings.backup.help".localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("settings.backup".localized)
            }

            Section {
                Button("settings.resetPreferences".localized) {
                    environment.preferences.resetToDefaults()
                }
                Button("settings.resetLibrary".localized, role: .destructive) {
                    isConfirmingReset = true
                }
                .confirmationDialog("settings.resetLibrary.confirm".localized,
                                    isPresented: $isConfirmingReset) {
                    Button("settings.resetLibrary.action".localized, role: .destructive) {
                        Task { await environment.library.resetLibrary() }
                    }
                    Button("action.cancel".localized, role: .cancel) {}
                } message: {
                    Text("settings.resetLibrary.message".localized)
                }
            } header: {
                Text("settings.danger".localized)
            }
        }
        .padding(20)
    }
}


// MARK: - Composants partagés

extension View {
    /// Ligne « libellé — valeur ».
    ///
    /// Remplace `LabeledContent`, introduit seulement avec macOS 13 alors que
    /// la cible minimale du projet est macOS 12.
    func settingsRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
