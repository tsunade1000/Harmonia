import SwiftUI
import AppKit

/// Pont vers `NSVisualEffectView` : SwiftUI n'expose pas les matériaux macOS
/// (barre latérale, fenêtre translucide, HUD) autrement.
struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var isEmphasized: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .followsWindowActiveState
        view.material = material
        view.blendingMode = blendingMode
        view.isEmphasized = isEmphasized
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
        view.isEmphasized = isEmphasized
    }
}

extension View {
    /// Applique un matériau système en arrière-plan.
    func visualEffectBackground(_ material: NSVisualEffectView.Material,
                                blending: NSVisualEffectView.BlendingMode = .behindWindow) -> some View {
        background(VisualEffectView(material: material, blendingMode: blending).ignoresSafeArea())
    }
}
