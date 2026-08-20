import SwiftUI

/// File d'attente : piste courante, éléments ajoutés manuellement, suite.
struct QueueView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var player: PlayerViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if player.queue.isEmpty {
                EmptyStateView(symbol: "list.bullet.indent",
                               title: "queue.empty.title".localized,
                               message: "queue.empty.message".localized)
            } else {
                list
            }
        }
        .background(.regularMaterial)
        .overlay(alignment: .leading) {
            Divider()
        }
    }

    private var header: some View {
        HStack {
            Text("player.queue".localized).font(.headline)
            Spacer()
            Button("queue.clear".localized) { player.clearQueue() }
                .buttonStyle(.link)
                .disabled(player.queue.upcomingItems(limit: 1).isEmpty)
            Button {
                environment.showsQueue = false
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .help("action.close".localized)
        }
        .padding(12)
    }

    private var list: some View {
        List {
            if let current = player.currentTrack {
                Section("queue.nowPlaying".localized) {
                    QueueRow(player: player, track: current, isCurrent: true, sourceLabel: nil)
                }
            }

            let upcoming = player.upcomingTracks(limit: 200)
            if !upcoming.isEmpty {
                Section("queue.upcoming".localized) {
                    ForEach(upcoming, id: \.item.id) { entry in
                        QueueRow(player: player,
                                 track: entry.track,
                                 isCurrent: false,
                                 sourceLabel: label(for: entry.item.source))
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { player.jumpInQueue(to: entry.item.id) }
                        .contextMenu {
                            Button("queue.playNow".localized) { player.jumpInQueue(to: entry.item.id) }
                            Button("queue.remove".localized, role: .destructive) {
                                player.removeFromQueue(itemID: entry.item.id)
                            }
                        }
                    }
                    .onMove { offsets, destination in
                        player.moveInQueue(fromOffsets: offsets, toOffset: destination)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    /// N'affiche l'origine que lorsqu'elle apporte une information : inutile
    /// de répéter « Bibliothèque » sur chaque ligne.
    private func label(for source: QueueSource) -> String? {
        switch source {
        case .library: return nil
        default:       return source.localizedDescription
        }
    }
}

private struct QueueRow: View {
    @ObservedObject var player: PlayerViewModel
    let track: Track
    let isCurrent: Bool
    let sourceLabel: String?

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                AlbumArtView(track: track, size: 34, cornerRadius: 4)
                if isCurrent {
                    RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.45))
                    NowPlayingIndicator(isAnimating: player.isPlaying, color: .white)
                }
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 1) {
                Text(track.displayTitle)
                    .font(.callout)
                    .lineLimit(1)
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                HStack(spacing: 4) {
                    Text(track.displayArtist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let sourceLabel {
                        Text("· \(sourceLabel)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            Text(TimeUtilities.formatDuration(track.duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
