import SwiftUI

/// Tableau de bord d'écoute.
///
/// Les graphiques sont dessinés à la main plutôt qu'avec Swift Charts, qui
/// exige macOS 13 alors que la cible minimale est macOS 12.
struct StatisticsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    private var statistics: ListeningStatistics { environment.statistics }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    summaryCards
                    chartSection(title: "stats.last30Days".localized,
                                 buckets: statistics.last30Days,
                                 showsEveryLabel: false)
                    HStack(alignment: .top, spacing: 24) {
                        chartSection(title: "stats.byHour".localized,
                                     buckets: statistics.byHour,
                                     showsEveryLabel: false)
                        chartSection(title: "stats.byWeekday".localized,
                                     buckets: statistics.byWeekday,
                                     showsEveryLabel: true)
                    }
                    HStack(alignment: .top, spacing: 24) {
                        rankingSection("stats.topArtists".localized, entries: statistics.topArtists)
                        rankingSection("stats.topAlbums".localized, entries: statistics.topAlbums)
                    }
                    rankingSection("stats.topTracks".localized, entries: statistics.topTracks)
                    recommendationSection
                }
                .padding(24)
            }
        }
        .task { await environment.refreshStatistics() }
    }

    private var header: some View {
        HStack {
            Text("stats.title".localized).font(.title2.weight(.semibold))
            Spacer()
            Button {
                Task { await environment.refreshStatistics() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("action.refresh".localized)
            Button("action.close".localized) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    // MARK: - Cartes de synthèse

    private var summaryCards: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
            card("stats.totalPlays".localized, value: "\(statistics.totalPlays)", symbol: "play.circle")
            card("stats.listeningTime".localized,
                 value: TimeUtilities.formatLongDuration(statistics.totalListeningTime),
                 symbol: "clock")
            card("stats.uniqueTracks".localized, value: "\(statistics.uniqueTracksPlayed)", symbol: "music.note")
            card("stats.libraryTracks".localized, value: "\(statistics.libraryTrackCount)", symbol: "square.stack")
            card("stats.librarySize".localized,
                 value: ByteCountFormatter.string(fromByteCount: statistics.librarySize, countStyle: .file),
                 symbol: "internaldrive")
            card("stats.neverPlayed".localized, value: "\(statistics.neverPlayedCount)", symbol: "moon.zzz")
        }
    }

    private func card(_ title: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Histogrammes

    private func chartSection(title: String,
                              buckets: [DistributionBucket],
                              showsEveryLabel: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            BarChart(buckets: buckets, showsEveryLabel: showsEveryLabel)
                .frame(height: 130)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Classements

    private func rankingSection(_ title: String, entries: [RankedEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if entries.isEmpty {
                Text("stats.noData".localized)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                let maximum = entries.map(\.count).max() ?? 1
                VStack(spacing: 4) {
                    ForEach(entries.prefix(8)) { entry in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(entry.label).lineLimit(1).font(.callout)
                                if let secondary = entry.secondaryLabel {
                                    Text(secondary).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            GeometryReader { geometry in
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.7))
                                    .frame(width: geometry.size.width * CGFloat(entry.count) / CGFloat(maximum),
                                           height: 6)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(width: 90, height: 18)

                            Text("\(entry.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Recommandations

    private var recommendationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("stats.recommendations".localized).font(.headline)
                Spacer()
                Button("stats.playRecommendations".localized) {
                    environment.player.play(tracks: environment.recommendations(limit: 40))
                }
                .buttonStyle(.link)
            }
            Text("stats.recommendations.explanation".localized)
                .font(.caption)
                .foregroundStyle(.secondary)

            let suggestions = environment.recommendations(limit: 10)
            if suggestions.isEmpty {
                Text("stats.noData".localized).font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(suggestions) { track in
                            VStack(alignment: .leading, spacing: 5) {
                                AlbumArtView(track: track, size: 90, cornerRadius: 6)
                                Text(track.displayTitle).font(.caption).lineLimit(1)
                                Text(track.displayArtist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 90)
                            .onTapGesture(count: 2) {
                                environment.player.play(track: track)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

/// Histogramme simple, dessiné dans un `Canvas`.
private struct BarChart: View {
    let buckets: [DistributionBucket]
    let showsEveryLabel: Bool

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                guard !buckets.isEmpty else { return }
                let maximum = max(1, buckets.map(\.count).max() ?? 1)
                let spacing: CGFloat = buckets.count > 20 ? 1.5 : 4
                let barWidth = max(1, (size.width - spacing * CGFloat(buckets.count - 1)) / CGFloat(buckets.count))

                for (index, bucket) in buckets.enumerated() {
                    let ratio = CGFloat(bucket.count) / CGFloat(maximum)
                    let height = max(bucket.count > 0 ? 2 : 0, ratio * size.height)
                    let rect = CGRect(x: CGFloat(index) * (barWidth + spacing),
                                      y: size.height - height,
                                      width: barWidth,
                                      height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: min(2, barWidth / 2)),
                                 with: .color(.accentColor.opacity(0.35 + 0.5 * ratio)))
                }
            }

            HStack(spacing: 0) {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                    Text(showsEveryLabel || index % max(1, buckets.count / 6) == 0 ? bucket.label : "")
                        .font(.system(size: 8).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("stats.chartAccessibility".localized(buckets.map(\.count).reduce(0, +)))
    }
}
