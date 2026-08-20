import SwiftUI

/// Égaliseur graphique 10 bandes avec courbe de réponse et préréglages.
struct EqualizerView: View {
    @ObservedObject var model: EqualizerViewModel
    @State private var newPresetName = ""
    @State private var isNamingPreset = false

    var body: some View {
        VStack(spacing: 12) {
            header
            Divider()
            // Seuls les réglages sont désactivés : l'interrupteur de l'en-tête
            // doit rester actionnable pour pouvoir réactiver l'égaliseur.
            Group {
                HStack(alignment: .top, spacing: 14) {
                    preampColumn
                    Divider().frame(height: 190)
                    bandsArea
                }
                .padding(.horizontal, 14)
                Divider()
                footer
            }
            .disabled(!model.isEnabled)
            .opacity(model.isEnabled ? 1 : 0.45)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { if !model.isEnabled { disabledOverlay } }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack {
            Toggle("eq.enabled".localized, isOn: $model.isEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)

            Spacer()

            Picker("eq.preset".localized, selection: presetBinding) {
                ForEach(model.presets) { preset in
                    Text(preset.localizedName).tag(preset.name)
                }
                if model.currentPresetName == "Custom" {
                    Text("eq.preset.custom".localized).tag("Custom")
                }
            }
            .labelsHidden()
            .frame(width: 170)

            Button {
                model.reset()
            } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .help("eq.reset".localized)
        }
        .padding(.horizontal, 14)
    }

    private var presetBinding: Binding<String> {
        Binding(
            get: { model.currentPresetName },
            set: { name in
                guard let preset = model.presets.first(where: { $0.name == name }) else { return }
                model.apply(preset: preset)
            }
        )
    }

    // MARK: - Préamplification

    private var preampColumn: some View {
        VStack(spacing: 6) {
            Text(String(format: "%+.1f", model.preamp))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

            Slider(value: Binding(get: { Double(model.preamp) },
                                  set: { model.preamp = Float($0) }),
                   in: Double(EqualizerPreset.preampRange.lowerBound)...Double(EqualizerPreset.preampRange.upperBound))
                .rotationEffect(.degrees(-90))
                .frame(width: 150)
                .frame(width: 28, height: 150)
                .accessibilityLabel("eq.preamp".localized)
                .accessibilityValue(String(format: "%.1f dB", model.preamp))

            Text("eq.preamp".localized)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bandes

    private var bandsArea: some View {
        VStack(spacing: 6) {
            responseCurve
                .frame(height: 46)

            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(model.frequencies.enumerated()), id: \.offset) { index, frequency in
                    bandSlider(index: index, frequency: frequency)
                }
            }
            .frame(height: 150)

            HStack(spacing: 0) {
                ForEach(Array(model.frequencies.enumerated()), id: \.offset) { _, frequency in
                    Text(model.label(for: frequency))
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func bandSlider(index: Int, frequency: Float) -> some View {
        VStack(spacing: 3) {
            Text(String(format: "%+.0f", model.gains[index]))
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(abs(model.gains[index]) < 0.1 ? .tertiary : .secondary)

            Slider(value: Binding(get: { Double(model.gains[index]) },
                                  set: { model.setGain(Float($0), at: index) }),
                   in: Double(EqualizerPreset.gainRange.lowerBound)...Double(EqualizerPreset.gainRange.upperBound))
                .rotationEffect(.degrees(-90))
                .frame(width: 120)
                .frame(width: 26, height: 120)
                .accessibilityLabel("\(model.label(for: frequency)) Hz")
                .accessibilityValue(String(format: "%.1f dB", model.gains[index]))
        }
        .frame(maxWidth: .infinity)
    }

    /// Courbe de réponse résultante, interpolée entre les bandes.
    private var responseCurve: some View {
        Canvas { context, size in
            let curve = model.responseCurve(sampleCount: Int(size.width / 2))
            guard curve.count > 1 else { return }
            let range = EqualizerPreset.gainRange
            let span = range.upperBound - range.lowerBound

            func y(_ gain: Float) -> CGFloat {
                let normalized = (gain - range.lowerBound) / span
                return size.height * (1 - CGFloat(normalized))
            }

            // Ligne du 0 dB, repère de lecture.
            var zero = Path()
            zero.move(to: CGPoint(x: 0, y: y(0)))
            zero.addLine(to: CGPoint(x: size.width, y: y(0)))
            context.stroke(zero, with: .color(.secondary.opacity(0.25)),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

            var path = Path()
            let step = size.width / CGFloat(curve.count - 1)
            for (index, gain) in curve.enumerated() {
                let point = CGPoint(x: CGFloat(index) * step, y: y(gain))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(.accentColor),
                           style: StrokeStyle(lineWidth: 2, lineJoin: .round))

            var filled = path
            filled.addLine(to: CGPoint(x: size.width, y: y(0)))
            filled.addLine(to: CGPoint(x: 0, y: y(0)))
            filled.closeSubpath()
            context.fill(filled, with: .color(.accentColor.opacity(0.14)))
        }
        .accessibilityHidden(true)
    }

    // MARK: - Pied

    private var footer: some View {
        HStack {
            if isNamingPreset {
                TextField("eq.preset.name".localized, text: $newPresetName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
                    .onSubmit(savePreset)
                Button("action.save".localized, action: savePreset)
                Button("action.cancel".localized) {
                    isNamingPreset = false
                    newPresetName = ""
                }
            } else {
                Button {
                    newPresetName = ""
                    isNamingPreset = true
                } label: {
                    Label("eq.savePreset".localized, systemImage: "plus")
                }

                if let preset = model.presets.first(where: { $0.name == model.currentPresetName }),
                   !preset.isBuiltIn {
                    Button(role: .destructive) {
                        model.delete(preset: preset)
                    } label: {
                        Label("eq.deletePreset".localized, systemImage: "trash")
                    }
                }
            }
            Spacer()
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
    }

    private func savePreset() {
        model.saveCurrentAsPreset(named: newPresetName)
        isNamingPreset = false
        newPresetName = ""
    }

    private var disabledOverlay: some View {
        Text("eq.disabledHint".localized)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.thinMaterial, in: Capsule())
            .padding(.top, 44)
            .allowsHitTesting(false)
    }
}
