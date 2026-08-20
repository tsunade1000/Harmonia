import SwiftUI

/// Barre de lecture ancrée en bas de la fenêtre principale.
///
/// Disposition en trois zones de largeur égale (piste / transport / options),
/// afin que les boutons de transport restent centrés dans la fenêtre quelle
/// que soit la longueur du titre.
struct PlayerControlsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var player: PlayerViewModel
    /// Seule cette vue s'abonne à l'horloge, qui avance dix fois par seconde.
    @ObservedObject private var clock: PlaybackClock

    init(player: PlayerViewModel) {
        self.player = player
        self.clock = player.clock
    }

    @State private var isHoveringArtwork = false

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 16) {
                trackSection
                    .frame(maxWidth: .infinity, alignment: .leading)
                transportSection
                    .frame(maxWidth: 460)
                optionsSection
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(.bar)
    }

    // MARK: - Piste courante

    private var trackSection: some View {
        HStack(spacing: 10) {
            ZStack {
                AlbumArtView(track: player.currentTrack, size: 48, cornerRadius: 6)
                if isHoveringArtwork, player.currentTrack != nil {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.45))
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .foregroundStyle(.white)
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .frame(width: 48, height: 48)
            .onHover { isHoveringArtwork = $0 }
            .onTapGesture { environment.showsDetailPanel.toggle() }
            .help("player.toggleDetail".localized)

            VStack(alignment: .leading, spacing: 2) {
                Text(player.currentTrack?.displayTitle ?? "player.nothingPlaying".localized)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(player.currentTrack?.displayArtist ?? "—")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let track = player.currentTrack {
                Button {
                    player.commandToggleFavorite()
                } label: {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(track.isFavorite ? .pink : .secondary)
                }
                .buttonStyle(.plain)
                .help(track.isFavorite ? "track.unfavorite".localized : "track.favorite".localized)
            }
        }
        .frame(minWidth: 180)
    }

    // MARK: - Transport

    private var transportSection: some View {
        VStack(spacing: 4) {
            HStack(spacing: 18) {
                Button(action: player.toggleShuffle) {
                    Image(systemName: "shuffle")
                        .foregroundStyle(player.queue.isShuffled ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("player.shuffle".localized)
                .accessibilityLabel("player.shuffle".localized)
                .accessibilityValue(player.queue.isShuffled ? "state.on".localized : "state.off".localized)

                Button(action: player.previous) {
                    Image(systemName: "backward.fill").font(.system(size: 15))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .help("player.previous".localized)

                Button(action: player.togglePlayPause) {
                    ZStack {
                        Circle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 34, height: 34)
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15))
                    }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.space, modifiers: [])
                .help(player.isPlaying ? "player.pause".localized : "player.play".localized)
                .accessibilityLabel(player.isPlaying ? "player.pause".localized : "player.play".localized)

                Button(action: player.next) {
                    Image(systemName: "forward.fill").font(.system(size: 15))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .help("player.next".localized)

                Button(action: player.cycleRepeatMode) {
                    Image(systemName: player.queue.repeatMode.symbolName)
                        .foregroundStyle(player.queue.repeatMode == .off ? .secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("player.repeat".localized)
                .accessibilityLabel("player.repeat".localized)
                .accessibilityValue(player.queue.repeatMode.localizedName)
            }
            .disabled(player.currentTrack == nil && player.queue.isEmpty)

            HStack(spacing: 8) {
                Text(TimeUtilities.formatDuration(clock.elapsed))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)

                ScrubberSlider(value: progressBinding,
                               onEditingChanged: { player.isScrubbing = $0 })

                Text("-" + TimeUtilities.formatDuration(clock.remaining))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .leading)
            }
        }
    }

    private var progressBinding: Binding<Double> {
        Binding(
            get: { clock.progress },
            set: { player.seek(toProgress: $0) }
        )
    }

    // MARK: - Options

    private var optionsSection: some View {
        HStack(spacing: 14) {
            toggleButton(symbol: "text.quote",
                         isActive: environment.showsLyrics,
                         help: "player.lyrics".localized) {
                environment.showsLyrics.toggle()
                if environment.showsLyrics { environment.showsDetailPanel = true }
            }

            toggleButton(symbol: "slider.vertical.3",
                         isActive: environment.showsEqualizer,
                         help: "player.equalizer".localized) {
                environment.showsEqualizer.toggle()
            }

            toggleButton(symbol: "list.bullet.indent",
                         isActive: environment.showsQueue,
                         help: "player.queue".localized) {
                environment.showsQueue.toggle()
            }

            Divider().frame(height: 18)

            HStack(spacing: 6) {
                Button {
                    player.isMuted.toggle()
                } label: {
                    Image(systemName: volumeSymbol)
                        .frame(width: 16)
                }
                .buttonStyle(.plain)
                .help("player.mute".localized)

                Slider(value: volumeBinding, in: 0...1)
                    .frame(width: 90)
                    .controlSize(.small)
                    .accessibilityLabel("player.volume".localized)
                    .accessibilityValue("\(Int(player.volume * 100)) %")
            }
        }
    }

    private func toggleButton(symbol: String,
                              isActive: Bool,
                              help: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { Double(player.volume) },
            set: { value in
                player.volume = Float(value)
                if player.isMuted, value > 0 { player.isMuted = false }
            }
        )
    }

    private var volumeSymbol: String {
        if player.isMuted || player.volume <= 0.001 { return "speaker.slash.fill" }
        if player.volume < 0.33 { return "speaker.fill" }
        if player.volume < 0.66 { return "speaker.wave.1.fill" }
        return "speaker.wave.2.fill"
    }
}
