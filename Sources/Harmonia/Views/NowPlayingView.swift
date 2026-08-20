import SwiftUI

/// Panneau latéral droit : pochette, informations, visualiseur, paroles.
struct NowPlayingView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.colorScheme) private var colorScheme
    /// Observé explicitement : un `ObservableObject` atteint via
    /// `AppEnvironment` ne déclenche aucun rafraîchissement.
    @ObservedObject var player: PlayerViewModel

    var body: some View {
        ZStack(alignment: .top) {
            environment.theme.nowPlayingGradient(for: colorScheme)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            if let track = player.currentTrack {
                content(for: track)
            } else {
                EmptyStateView(symbol: "music.note",
                               title: "player.nothingPlaying".localized,
                               message: "player.nothingPlaying.hint".localized)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .visualEffectBackground(.contentBackground, blending: .withinWindow)
    }

    private func content(for track: Track) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                AlbumArtView(track: track, size: 220, cornerRadius: 12,
                             showsShadow: true, allowsNetworkFetch: true)
                    .padding(.top, 22)

                VStack(spacing: 5) {
                    Text(track.displayTitle)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    Text(track.displayArtist)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(track.displayAlbum)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 18)

                HStack(spacing: 16) {
                    RatingControl(rating: ratingBinding(for: track), size: 15, spacing: 4)

                    Button {
                        player.commandToggleFavorite()
                    } label: {
                        Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                            .foregroundStyle(track.isFavorite ? .pink : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(track.isFavorite ? "track.unfavorite".localized : "track.favorite".localized)

                    Menu {
                        Button("track.copyInfo".localized) {
                            SharingService.copyToPasteboard(track)
                        }
                        Button("track.shareSheet".localized) {
                            SharingService.present(for: track, artwork: player.artwork, relativeTo: nil)
                        }
                        Divider()
                        ForEach(SharingService.OnlineService.allCases) { service in
                            Button("track.searchOn".localized(service.displayName)) {
                                SharingService.openSearch(for: track, on: service)
                            }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("track.share".localized)
                }

                if environment.preferences.visualizerStyle != .off {
                    VisualizerView(model: environment.visualizer,
                                   accent: environment.theme.accentColor,
                                   isCompact: true)
                        .frame(height: 62)
                        .padding(.horizontal, 18)
                        .contextMenu {
                            ForEach(VisualizerStyle.allCases) { style in
                                Button(style.localizedName) {
                                    environment.visualizer.style = style
                                }
                            }
                        }
                }

                if environment.showsLyrics {
                    Divider().padding(.horizontal, 18)
                    LyricsView(player: player)
                        .frame(minHeight: 180, maxHeight: 320)
                }

                Divider().padding(.horizontal, 18)
                technicalInfo(for: track)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 20)
            }
        }
    }

    private func ratingBinding(for track: Track) -> Binding<Int> {
        Binding(
            get: { track.rating },
            set: { value in Task { await environment.library.setRating(value, for: track.id) } }
        )
    }

    /// Fiche technique : discrète mais complète, c'est ce qu'attend un public
    /// attentif à la qualité de ses fichiers.
    private func technicalInfo(for track: Track) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            infoRow("info.format".localized, track.format.displayName
                    + (track.format.isLossless ? " · \("info.lossless".localized)" : ""))
            if let bitRate = track.effectiveBitRate {
                infoRow("info.bitRate".localized, "\(bitRate) kbps")
            }
            infoRow("info.sampleRate".localized, String(format: "%.1f kHz", track.sampleRate / 1000))
            infoRow("info.channels".localized, track.channelCount >= 2 ? "Stéréo" : "Mono")
            if let genre = track.genre { infoRow("info.genre".localized, genre) }
            if let year = track.year { infoRow("info.year".localized, String(year)) }
            infoRow("info.playCount".localized, "\(track.playCount)")
            if let lastPlayed = track.lastPlayed {
                infoRow("info.lastPlayed".localized, TimeUtilities.relativeDate(lastPlayed))
            }
            infoRow("info.added".localized, TimeUtilities.relativeDate(track.dateAdded))
            infoRow("info.fileSize".localized,
                    ByteCountFormatter.string(fromByteCount: track.fileSize, countStyle: .file))
        }
        .font(.caption)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }
}
