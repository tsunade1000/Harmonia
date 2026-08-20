import SwiftUI
import AppKit

/// Mini-lecteur flottant.
///
/// Le contenu s'adapte à la hauteur de la fenêtre : compacte, elle n'affiche
/// qu'une ligne de commandes ; agrandie, elle révèle la pochette en grand puis
/// le visualiseur. Redimensionner devient ainsi un vrai réglage d'affichage
/// plutôt qu'un simple étirement.
struct MiniPlayerView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var player: PlayerViewModel
    /// Position de lecture, publiée à part pour ne rafraîchir que la barre.
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        GeometryReader { geometry in
            let isExpanded = geometry.size.height > 190
            let showsVisualizer = geometry.size.height > 300

            VStack(spacing: 0) {
                if isExpanded {
                    AlbumArtView(track: player.currentTrack,
                                 size: min(geometry.size.width - 24, geometry.size.height - 130),
                                 cornerRadius: 10,
                                 showsShadow: true,
                                 allowsNetworkFetch: true)
                        .padding(.top, 14)
                        .frame(maxWidth: .infinity)
                }

                if showsVisualizer, environment.preferences.visualizerStyle != .off {
                    VisualizerView(model: environment.visualizer,
                                   accent: environment.theme.accentColor,
                                   isCompact: true)
                        .frame(height: 40)
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                }

                Spacer(minLength: 0)
                compactControls(isExpanded: isExpanded)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                ZStack {
                    VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                    if environment.preferences.useArtworkTint, let tint = environment.theme.artworkTint {
                        LinearGradient(colors: [tint.opacity(0.42), tint.opacity(0.08)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                }
                .ignoresSafeArea()
            )
        }
        .frame(minWidth: 240, minHeight: 108)
    }

    private func compactControls(isExpanded: Bool) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                if !isExpanded {
                    AlbumArtView(track: player.currentTrack, size: 38, cornerRadius: 5)
                }
                VStack(alignment: isExpanded ? .center : .leading, spacing: 1) {
                    Text(player.currentTrack?.displayTitle ?? "player.nothingPlaying".localized)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(player.currentTrack?.displayArtist ?? "—")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: isExpanded ? .center : .leading)
            }
            .padding(.horizontal, 12)

            HStack(spacing: 8) {
                Text(TimeUtilities.formatDuration(clock.elapsed))
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
                ScrubberSlider(value: Binding(get: { clock.progress },
                                              set: { player.seek(toProgress: $0) }),
                               onEditingChanged: { player.isScrubbing = $0 },
                               height: 3, activeHeight: 5)
                Text(TimeUtilities.formatDuration(clock.duration))
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)

            HStack(spacing: 20) {
                Button(action: player.toggleShuffle) {
                    Image(systemName: "shuffle")
                        .foregroundStyle(player.queue.isShuffled ? Color.accentColor : .secondary)
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)

                Button(action: player.previous) {
                    Image(systemName: "backward.fill")
                }
                .buttonStyle(.plain)

                Button(action: player.togglePlayPause) {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 26))
                }
                .buttonStyle(.plain)

                Button(action: player.next) {
                    Image(systemName: "forward.fill")
                }
                .buttonStyle(.plain)

                Button(action: player.cycleRepeatMode) {
                    Image(systemName: player.queue.repeatMode.symbolName)
                        .foregroundStyle(player.queue.repeatMode == .off ? .secondary : Color.accentColor)
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 10)
        }
    }
}

/// Fenêtre du mini-lecteur : sans barre de titre, flottante, redimensionnable.
@MainActor
final class MiniPlayerWindowController: NSWindowController, NSWindowDelegate {

    private static let frameKey = "MiniPlayerFrame"

    convenience init(environment: AppEnvironment) {
        let hosting = NSHostingController(
            rootView: MiniPlayerView(player: environment.player,
                                     clock: environment.player.clock)
                .environmentObject(environment))

        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.setContentSize(NSSize(width: 300, height: 132))
        window.minSize = NSSize(width: 240, height: 108)
        window.maxSize = NSSize(width: 560, height: 720)
        // Se comporte comme un panneau utilitaire : reste au-dessus sans voler
        // le focus clavier à l'application active.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.setFrameAutosaveName(Self.frameKey)

        self.init(window: window)
        window.delegate = self
        applyFloatingPreference(environment.preferences.miniPlayerAlwaysOnTop)
    }

    func applyFloatingPreference(_ isFloating: Bool) {
        window?.level = isFloating ? .floating : .normal
    }

    func toggle() {
        guard let window else { return }
        if window.isVisible {
            window.orderOut(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    var isVisible: Bool { window?.isVisible ?? false }
}
