import SwiftUI

/// Fenêtre principale : barre latérale, contenu, panneau d'information et
/// barre de lecture.
///
/// `HSplitView` est préféré à `NavigationView` (déprécié depuis macOS 13) et à
/// `NavigationSplitView` (indisponible sur macOS 12, la cible minimale). Il
/// offre en prime des séparateurs redimensionnables, appréciables sur une
/// bibliothèque affichée en colonnes.
struct MainWindowView: View {
    @EnvironmentObject private var environment: AppEnvironment

    /// Enveloppe minimale : elle ne fait que transmettre les vues-modèles au
    /// contenu, qui les observe explicitement.
    ///
    /// SwiftUI n'observe **pas** les `ObservableObject` imbriqués : lire
    /// `environment.libraryViewModel.section` depuis une vue qui n'observe que
    /// `AppEnvironment` ne déclenche aucun rafraîchissement — la barre latérale
    /// changeait de sélection sans que le contenu suive.
    var body: some View {
        MainWindowContent(library: environment.libraryViewModel,
                          playlistModel: environment.playlistViewModel,
                          player: environment.player,
                          libraryService: environment.library)
    }
}

struct MainWindowContent: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.colorScheme) private var colorScheme

    @ObservedObject var library: LibraryViewModel
    @ObservedObject var playlistModel: PlaylistViewModel
    @ObservedObject var player: PlayerViewModel
    @ObservedObject var libraryService: LibraryService

    @State private var isSidebarVisible = true

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                if isSidebarVisible {
                    SidebarView(model: library,
                                playlistModel: playlistModel,
                                library: libraryService)
                        .frame(minWidth: 190, idealWidth: 230, maxWidth: 340)
                        .visualEffectBackground(.sidebar)
                        .transition(.move(edge: .leading))
                }

                mainContent
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                if environment.showsDetailPanel {
                    NowPlayingView(player: player)
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 420)
                        .transition(.move(edge: .trailing))
                }
            }
            .frame(maxHeight: .infinity)

            PlayerControlsView(player: player)
        }
        .frame(minWidth: 900, minHeight: 560)
        .toolbar { toolbarContent }
        .animation(.easeInOut(duration: environment.preferences.animationDuration),
                   value: environment.showsDetailPanel)
        .animation(.easeInOut(duration: environment.preferences.animationDuration),
                   value: isSidebarVisible)
        .overlay(alignment: .top) { errorBanner }
        .sheet(isPresented: tagEditorPresented) {
            TagEditorView(tracks: environment.tagEditorTargets)
        }
        .sheet(item: playlistSheetBinding) { sheet in
            PlaylistSheetView(sheet: sheet, model: playlistModel)
        }
        .sheet(isPresented: $environment.showsStatistics) {
            StatisticsView()
                .frame(minWidth: 720, minHeight: 560)
        }
        .popover(isPresented: $environment.showsEqualizer, arrowEdge: .bottom) {
            EqualizerView(model: environment.equalizer)
                .frame(width: 480, height: 340)
        }
    }

    // MARK: - Contenu central

    @ViewBuilder
    private var mainContent: some View {
        ZStack {
            switch library.section {
            case .albums:
                AlbumGridView(model: library,
                              currentTrackID: player.currentTrack?.id,
                              isPlayingNow: player.isPlaying)
            case .artists:
                ArtistsView(model: library)
            case .genres:
                GenresView(model: library)
            default:
                sectionContent
            }

            if environment.showsQueue {
                HStack(spacing: 0) {
                    Spacer()
                    QueueView(player: player)
                        .frame(width: 320)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .animation(.easeInOut(duration: environment.preferences.animationDuration),
                   value: environment.showsQueue)
    }

    /// Les sections « pistes » partagent la même liste ; seul l'en-tête change.
    @ViewBuilder
    private var sectionContent: some View {
        VStack(spacing: 0) {
            sectionHeader
            if environment.preferences.libraryViewStyle == .grid,
               case .songs = library.section {
                AlbumGridView(model: library,
                              currentTrackID: player.currentTrack?.id,
                              isPlayingNow: player.isPlaying)
            } else {
                TrackListView(model: library,
                              currentTrackID: player.currentTrack?.id,
                              isPlayingNow: player.isPlaying)
            }
        }
    }

    private var sectionHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(library.title)
                    .font(.title2.weight(.semibold))
                Text(library.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            if !library.displayedTracks.isEmpty {
                Button {
                    player.play(tracks: library.displayedTracks,
                                            startingAt: 0)
                } label: {
                    Label("action.playAll".localized, systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    player.play(tracks: library.displayedTracks.shuffled(),
                                            startingAt: 0)
                } label: {
                    Label("action.shuffleAll".localized, systemImage: "shuffle")
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Barre d'outils

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                isSidebarVisible.toggle()
            } label: {
                Image(systemName: "sidebar.leading")
            }
            .help("toolbar.toggleSidebar".localized)
            .keyboardShortcut("s", modifiers: [.command, .control])
        }

        ToolbarItem {
            Picker("library.viewStyle".localized,
                   selection: Binding(get: { environment.preferences.libraryViewStyle },
                                      set: { environment.preferences.libraryViewStyle = $0 })) {
                ForEach(LibraryViewStyle.allCases) { style in
                    Image(systemName: style.symbolName).tag(style)
                }
            }
            .pickerStyle(.segmented)
            .help("library.viewStyle".localized)
        }

        ToolbarItem {
            Menu {
                Picker("sort.by".localized, selection: sortFieldBinding) {
                    ForEach(SortField.allCases) { field in
                        Text(field.localizedName).tag(field)
                    }
                }
                Divider()
                Toggle("sort.ascending".localized, isOn: sortAscendingBinding)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .help("sort.by".localized)
        }

        ToolbarItem {
            Button {
                library.showsFilterPopover.toggle()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                    if library.filter.activeCriteriaCount > 0 {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 7, height: 7)
                            .offset(x: 3, y: -2)
                    }
                }
            }
            .help("filter.title".localized)
            .popover(isPresented: filterPopoverBinding) {
                FilterPopoverView(model: library)
                    .frame(width: 300)
            }
        }

        ToolbarItem {
            Button {
                Task { await environment.presentImportPanel() }
            } label: {
                Image(systemName: "plus")
            }
            .help("import.panel.prompt".localized)
        }

        ToolbarItem(placement: .automatic) {
            SearchFieldView(model: environment.searchViewModel)
                .frame(width: 220)
        }
    }

    /// `$library…` est impossible : la vue-modèle est une
    /// constante du conteneur, pas une propriété publiée réassignable.
    private var filterPopoverBinding: Binding<Bool> {
        Binding(get: { library.showsFilterPopover },
                set: { library.showsFilterPopover = $0 })
    }

    private var sortFieldBinding: Binding<SortField> {
        Binding(get: { library.sortDescriptor.field },
                set: { library.sortDescriptor.field = $0 })
    }

    private var sortAscendingBinding: Binding<Bool> {
        Binding(get: { library.sortDescriptor.ascending },
                set: { library.sortDescriptor.ascending = $0 })
    }

    // MARK: - Feuilles et bannières

    private var tagEditorPresented: Binding<Bool> {
        Binding(get: { !environment.tagEditorTargets.isEmpty },
                set: { if !$0 { environment.tagEditorTargets = [] } })
    }

    private var playlistSheetBinding: Binding<PlaylistViewModel.Sheet?> {
        Binding(get: { playlistModel.activeSheet },
                set: { playlistModel.activeSheet = $0 })
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let error = environment.errors.current {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(error.message)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    if let suggestion = error.suggestion {
                        Text(suggestion)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    environment.errors.dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .frame(maxWidth: 520)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
            .padding(.top, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: error.id)
            .accessibilityAddTraits(.isStaticText)
        }
    }
}

// MARK: - Champ de recherche

/// Champ de recherche de la barre d'outils, avec suggestions récentes.
struct SearchFieldView: View {
    @ObservedObject var model: SearchViewModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.system(size: 12))

            TextField("search.placeholder".localized, text: $model.query)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit { model.commitQuery() }

            if !model.query.isEmpty {
                Button {
                    model.clear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .help("search.clear".localized)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isFocused ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .accessibilityLabel("search.placeholder".localized)
    }
}

// MARK: - Filtres

/// Panneau de filtres avancés.
struct FilterPopoverView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @ObservedObject var model: LibraryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("filter.title".localized).font(.headline)
                Spacer()
                Button("filter.reset".localized) { model.filter.reset() }
                    .buttonStyle(.link)
                    .disabled(model.filter.activeCriteriaCount == 0)
            }

            Toggle("filter.favoritesOnly".localized, isOn: $model.filter.favoritesOnly)

            VStack(alignment: .leading, spacing: 4) {
                Text("filter.minimumRating".localized).font(.caption).foregroundStyle(.secondary)
                RatingControl(rating: $model.filter.minimumRating, size: 14)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("filter.format".localized).font(.caption).foregroundStyle(.secondary)
                let formats: [AudioFormat] = [.flac, .alac, .aac, .mp3, .wav, .aiff]
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76))], alignment: .leading, spacing: 6) {
                    ForEach(formats, id: \.self) { format in
                        Toggle(format.displayName, isOn: formatBinding(format))
                            .toggleStyle(.button)
                            .controlSize(.small)
                    }
                }
            }

            Toggle("filter.hideMissing".localized, isOn: $model.filter.hideMissingFiles)
        }
        .padding(14)
    }

    private func formatBinding(_ format: AudioFormat) -> Binding<Bool> {
        Binding(
            get: { model.filter.formats.contains(format) },
            set: { isOn in
                if isOn { model.filter.formats.insert(format) }
                else { model.filter.formats.remove(format) }
            }
        )
    }
}
