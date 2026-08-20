import SwiftUI

/// Affichage des paroles, synchronisées ou non.
///
/// En mode synchronisé, la ligne courante est mise en évidence et le
/// défilement la recentre automatiquement, sauf si l'utilisateur fait défiler
/// lui-même — reprendre la main sur son défilement est le comportement attendu.
struct LyricsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var player: PlayerViewModel
    /// Mode karaoké : texte plus grand, lignes non actives estompées.
    var isKaraoke: Bool = false

    @State private var userScrolledAt: Date?

    private var lyrics: Lyrics { player.lyrics }
    private var activeIndex: Int? { player.activeLyricIndex }

    var body: some View {
        Group {
            if lyrics.isEmpty {
                EmptyStateView(symbol: "text.quote",
                               title: "lyrics.empty.title".localized,
                               message: "lyrics.empty.message".localized)
            } else {
                content
            }
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: isKaraoke ? 14 : 8) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(font(for: index))
                            .foregroundStyle(style(for: index))
                            .multilineTextAlignment(isKaraoke ? .center : .leading)
                            .frame(maxWidth: .infinity, alignment: isKaraoke ? .center : .leading)
                            .id(index)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                // Cliquer une ligne synchronisée déplace la lecture.
                                if let time = line.time { player.seek(to: time) }
                            }
                            .animation(.easeInOut(duration: 0.25), value: activeIndex)
                    }
                }
                .padding(isKaraoke ? 32 : 16)

                if lyrics.source != .none {
                    Text(lyrics.source.localizedName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 12)
                }
            }
            .onChange(of: activeIndex) { index in
                guard let index, lyrics.isSynchronized else { return }
                // Ne pas reprendre le contrôle du défilement dans les 5 s qui
                // suivent une intervention de l'utilisateur.
                if let scrolledAt = userScrolledAt, Date().timeIntervalSince(scrolledAt) < 5 { return }
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
            .simultaneousGesture(
                DragGesture().onChanged { _ in userScrolledAt = Date() }
            )
        }
    }

    private func font(for index: Int) -> Font {
        guard lyrics.isSynchronized else {
            return isKaraoke ? .title3 : .callout
        }
        let isActive = index == activeIndex
        if isKaraoke {
            return isActive ? .system(size: 26, weight: .semibold) : .system(size: 20, weight: .regular)
        }
        return isActive ? .callout.weight(.semibold) : .callout
    }

    private func style(for index: Int) -> HierarchicalShapeStyle {
        guard lyrics.isSynchronized, let activeIndex else { return .primary }
        if index == activeIndex { return .primary }
        return abs(index - activeIndex) <= 1 ? .secondary : .tertiary
    }
}
