import Foundation

/// Accès aux chaînes localisées.
///
/// Le bundle diffère selon le mode de compilation : SwiftPM génère un bundle
/// de ressources dédié (`Bundle.module`), alors que le projet Xcode place les
/// `.lproj` directement dans le bundle principal.
enum L10n {
    static var bundle: Bundle {
        #if SWIFT_PACKAGE
        return Bundle.module
        #else
        return Bundle.main
        #endif
    }

    /// Renvoie la chaîne localisée pour `key`, ou `key` elle-même si absente.
    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: bundle, comment: "")
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: NSLocalizedString(key, bundle: bundle, comment: ""), arguments: args)
    }
}

/// Sucre syntaxique : `"player.play".localized`
extension String {
    var localized: String { L10n.string(self) }

    func localized(_ args: CVarArg...) -> String {
        String(format: NSLocalizedString(self, bundle: L10n.bundle, comment: ""), arguments: args)
    }
}
