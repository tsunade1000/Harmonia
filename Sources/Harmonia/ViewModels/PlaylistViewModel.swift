import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers

/// État d'interface pour la création, l'édition et l'échange de listes.
@MainActor
final class PlaylistViewModel: ObservableObject {

    /// Feuille actuellement présentée.
    enum Sheet: Identifiable {
        case create
        case rename(Playlist)
        case editSmart(Playlist)
        case createSmart

        var id: String {
            switch self {
            case .create:            return "create"
            case .createSmart:       return "createSmart"
            case .rename(let p):     return "rename-\(p.id)"
            case .editSmart(let p):  return "smart-\(p.id)"
            }
        }
    }

    @Published var activeSheet: Sheet?
    @Published var draftName: String = ""
    @Published var draftDefinition = SmartPlaylistDefinition()
    /// Aperçu du nombre de pistes correspondant aux règles en cours d'édition.
    @Published private(set) var draftMatchCount: Int = 0

    private let service: PlaylistService
    private let library: LibraryService
    private var previewTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(service: PlaylistService, library: LibraryService) {
        self.service = service
        self.library = library

        // SwiftUI n'observe pas les objets imbriqués : sans cette
        // retransmission, créer ou supprimer une liste ne rafraîchirait pas la
        // barre latérale, qui n'observe que cette vue-modèle.
        service.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    var playlists: [Playlist] { service.playlists }

    /// Listes épinglées puis les autres, chacune triée par nom.
    var sortedPlaylists: (pinned: [Playlist], others: [Playlist]) {
        let sorted = service.playlists.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return (sorted.filter(\.isPinned), sorted.filter { !$0.isPinned })
    }

    func trackCount(of playlist: Playlist) -> Int {
        service.trackCount(of: playlist)
    }

    // MARK: - Création et édition

    func beginCreate() {
        draftName = "playlist.newName".localized
        activeSheet = .create
    }

    func beginCreateSmart() {
        draftName = "playlist.newSmartName".localized
        draftDefinition = SmartPlaylistDefinition()
        refreshDraftPreview()
        activeSheet = .createSmart
    }

    func beginRename(_ playlist: Playlist) {
        draftName = playlist.name
        activeSheet = .rename(playlist)
    }

    func beginEditSmart(_ playlist: Playlist) {
        draftName = playlist.name
        draftDefinition = playlist.smartDefinition ?? SmartPlaylistDefinition()
        refreshDraftPreview()
        activeSheet = .editSmart(playlist)
    }

    /// Valide la feuille ouverte.
    func commitSheet() async {
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { activeSheet = nil; return }

        switch activeSheet {
        case .create:
            await service.create(name: name)
        case .createSmart:
            await service.createSmart(name: name, definition: draftDefinition)
        case .rename(let playlist):
            await service.rename(id: playlist.id, to: name)
        case .editSmart(let playlist):
            var updated = playlist
            updated.name = name
            updated.smartDefinition = draftDefinition
            await service.save(updated)
        case .none:
            break
        }
        activeSheet = nil
    }

    func cancelSheet() { activeSheet = nil }

    // MARK: - Règles intelligentes

    func addRule() {
        draftDefinition.rules.append(SmartRule())
        refreshDraftPreview()
    }

    func removeRule(id: UUID) {
        draftDefinition.rules.removeAll { $0.id == id }
        if draftDefinition.rules.isEmpty { draftDefinition.rules = [SmartRule()] }
        refreshDraftPreview()
    }

    /// Met à jour une règle en corrigeant automatiquement le comparateur et la
    /// valeur si le type de champ a changé (passer de « genre » à « note » ne
    /// doit pas laisser un comparateur « contient »).
    func updateRule(_ rule: SmartRule) {
        guard let index = draftDefinition.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        var corrected = rule
        let allowed = SmartComparator.available(for: rule.field.kind)
        if !allowed.contains(corrected.comparator) {
            corrected.comparator = allowed.first ?? .equals
        }
        switch rule.field.kind {
        case .text where !isTextValue(corrected.value):        corrected.value = .text("")
        case .number where !isNumberValue(corrected.value):    corrected.value = .number(0)
        case .date where !isNumberValue(corrected.value):      corrected.value = .days(30)
        case .boolean:                                         corrected.value = .none
        default: break
        }
        draftDefinition.rules[index] = corrected
        refreshDraftPreview()
    }

    private func isTextValue(_ value: SmartValue) -> Bool {
        if case .text = value { return true }
        return false
    }

    private func isNumberValue(_ value: SmartValue) -> Bool {
        switch value {
        case .number, .days, .range: return true
        default: return false
        }
    }

    /// Recalcule l'aperçu, en différé pour ne pas évaluer les règles à chaque
    /// frappe dans un champ texte.
    func refreshDraftPreview() {
        previewTask?.cancel()
        let definition = draftDefinition
        let tracks = library.tracks
        previewTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            let count = await Task.detached(priority: .userInitiated) {
                definition.evaluate(against: tracks).count
            }.value
            guard !Task.isCancelled else { return }
            self?.draftMatchCount = count
        }
    }

    // MARK: - Actions

    func delete(_ playlist: Playlist) async {
        await service.delete(id: playlist.id)
    }

    func togglePin(_ playlist: Playlist) async {
        await service.togglePin(id: playlist.id)
    }

    func duplicate(_ playlist: Playlist) async {
        let duplicated = Playlist(name: "playlist.copyName".localized(playlist.name),
                                  kind: playlist.kind,
                                  trackIDs: playlist.trackIDs,
                                  smartDefinition: playlist.smartDefinition,
                                  symbolName: playlist.symbolName)
        await service.save(duplicated)
    }

    func addTracks(_ ids: [UUID], to playlist: Playlist) async {
        await service.addTracks(ids, to: playlist.id)
    }

    // MARK: - Import / export

    /// Ouvre un sélecteur de fichier et importe la liste choisie.
    func presentImportPanel() async {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "playlist.import.message".localized
        var types: [UTType] = []
        for ext in ["m3u", "m3u8", "xml"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        panel.allowedContentTypes = types.isEmpty ? [.data] : types

        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            _ = await service.importPlaylist(from: url)
        }
    }

    /// Propose l'enregistrement d'une liste au format choisi.
    func presentExportPanel(for playlist: Playlist, asXML: Bool = false) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(playlist.name).\(asXML ? "xml" : "m3u")"
        panel.message = "playlist.export.message".localized
        if let type = UTType(filenameExtension: asXML ? "xml" : "m3u") {
            panel.allowedContentTypes = [type]
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if asXML { try service.exportXML(playlist, to: url) }
            else { try service.exportM3U(playlist, to: url) }
        } catch {
            ErrorHandler.shared.report(error, context: "PlaylistViewModel.export")
        }
    }
}
