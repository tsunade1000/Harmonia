import SwiftUI

/// Feuille unique pour créer/renommer une liste et éditer ses règles.
struct PlaylistSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let sheet: PlaylistViewModel.Sheet
    @ObservedObject var model: PlaylistViewModel

    private var isSmart: Bool {
        switch sheet {
        case .createSmart, .editSmart: return true
        default: return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                TextField("playlist.name".localized, text: $model.draftName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commit() }
            }
            .padding(16)

            if isSmart {
                Divider()
                SmartPlaylistEditorView(model: model)
                    .frame(minHeight: 280)
            }

            Divider()
            HStack {
                if isSmart {
                    Text("playlist.matchCount".localized(model.draftMatchCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("action.cancel".localized) {
                    model.cancelSheet()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("action.save".localized, action: commit)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.draftName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(16)
        }
        .frame(width: isSmart ? 620 : 380)
    }

    private var title: String {
        switch sheet {
        case .create:      return "playlist.new".localized
        case .createSmart: return "playlist.newSmart".localized
        case .rename:      return "playlist.rename".localized
        case .editSmart:   return "playlist.editRules".localized
        }
    }

    private func commit() {
        Task {
            await model.commitSheet()
            dismiss()
        }
    }
}

/// Constructeur de règles d'une liste intelligente.
struct SmartPlaylistEditorView: View {
    @ObservedObject var model: PlaylistViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("smart.match".localized)
                Picker("", selection: matchAllBinding) {
                    Text("smart.matchAll".localized).tag(true)
                    Text("smart.matchAny".localized).tag(false)
                }
                .labelsHidden()
                .frame(width: 130)
                Text("smart.matchSuffix".localized)
                Spacer()
            }
            .font(.callout)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.draftDefinition.rules) { rule in
                        RuleRow(rule: rule, model: model)
                    }
                }
            }
            .frame(maxHeight: 170)

            HStack {
                Button {
                    model.addRule()
                } label: {
                    Label("smart.addRule".localized, systemImage: "plus")
                }
                .controlSize(.small)
                Spacer()
            }

            Divider()

            HStack(spacing: 8) {
                Toggle("smart.limit".localized, isOn: limitEnabledBinding)
                if model.draftDefinition.limit != nil {
                    TextField("", value: limitValueBinding, formatter: NumberFormatter())
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 60)
                    Text("smart.limitSelectedBy".localized)
                    Picker("", selection: limitFieldBinding) {
                        ForEach([SmartField.dateAdded, .lastPlayed, .playCount, .rating, .title, .artist]) { field in
                            Text(field.localizedName).tag(field)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    Picker("", selection: limitOrderBinding) {
                        Text("smart.orderDescending".localized).tag(false)
                        Text("smart.orderAscending".localized).tag(true)
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                Spacer()
            }
            .font(.callout)
            .controlSize(.small)

            Toggle("smart.live".localized, isOn: liveBinding)
                .font(.callout)
                .help("smart.live.help".localized)
        }
        .padding(16)
    }

    // MARK: - Liaisons

    private var matchAllBinding: Binding<Bool> {
        Binding(get: { model.draftDefinition.matchAll },
                set: { model.draftDefinition.matchAll = $0; model.refreshDraftPreview() })
    }

    private var limitEnabledBinding: Binding<Bool> {
        Binding(
            get: { model.draftDefinition.limit != nil },
            set: { enabled in
                model.draftDefinition.limit = enabled ? 25 : nil
                model.refreshDraftPreview()
            })
    }

    private var limitValueBinding: Binding<Int> {
        Binding(get: { model.draftDefinition.limit ?? 25 },
                set: { model.draftDefinition.limit = max(1, $0); model.refreshDraftPreview() })
    }

    private var limitFieldBinding: Binding<SmartField> {
        Binding(get: { model.draftDefinition.limitField },
                set: { model.draftDefinition.limitField = $0; model.refreshDraftPreview() })
    }

    private var limitOrderBinding: Binding<Bool> {
        Binding(get: { model.draftDefinition.limitAscending },
                set: { model.draftDefinition.limitAscending = $0; model.refreshDraftPreview() })
    }

    private var liveBinding: Binding<Bool> {
        Binding(get: { model.draftDefinition.isLive },
                set: { model.draftDefinition.isLive = $0 })
    }
}

/// Une ligne de règle : champ, comparateur, valeur.
private struct RuleRow: View {
    let rule: SmartRule
    @ObservedObject var model: PlaylistViewModel

    var body: some View {
        HStack(spacing: 6) {
            Picker("", selection: fieldBinding) {
                ForEach(SmartField.allCases) { field in
                    Text(field.localizedName).tag(field)
                }
            }
            .labelsHidden()
            .frame(width: 150)

            Picker("", selection: comparatorBinding) {
                ForEach(SmartComparator.available(for: rule.field.kind)) { comparator in
                    Text(comparator.localizedName).tag(comparator)
                }
            }
            .labelsHidden()
            .frame(width: 140)

            valueField
                .frame(maxWidth: .infinity)

            Button {
                model.removeRule(id: rule.id)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("smart.removeRule".localized)
        }
        .controlSize(.small)
    }

    @ViewBuilder
    private var valueField: some View {
        switch rule.field.kind {
        case .text:
            TextField("smart.value".localized, text: textBinding)
                .textFieldStyle(.roundedBorder)
        case .number:
            HStack(spacing: 4) {
                TextField("", value: numberBinding, formatter: NumberFormatter())
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                if let unit = unitLabel { Text(unit).foregroundStyle(.secondary).font(.caption) }
                Spacer()
            }
        case .date:
            HStack(spacing: 4) {
                TextField("", value: numberBinding, formatter: NumberFormatter())
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
                Text("smart.days".localized).foregroundStyle(.secondary).font(.caption)
                Spacer()
            }
        case .boolean:
            Spacer()
        }
    }

    private var unitLabel: String? {
        switch rule.field {
        case .duration:   return "smart.unit.seconds".localized
        case .bitRate:    return "kbps"
        case .sampleRate: return "Hz"
        default:          return nil
        }
    }

    private var fieldBinding: Binding<SmartField> {
        Binding(get: { rule.field },
                set: { var copy = rule; copy.field = $0; model.updateRule(copy) })
    }

    private var comparatorBinding: Binding<SmartComparator> {
        Binding(get: { rule.comparator },
                set: { var copy = rule; copy.comparator = $0; model.updateRule(copy) })
    }

    private var textBinding: Binding<String> {
        Binding(get: { rule.value.textValue },
                set: { var copy = rule; copy.value = .text($0); model.updateRule(copy) })
    }

    private var numberBinding: Binding<Double> {
        Binding(
            get: { rule.value.numberValue },
            set: { newValue in
                var copy = rule
                copy.value = rule.field.kind == .date ? .days(Int(newValue)) : .number(newValue)
                model.updateRule(copy)
            })
    }
}
