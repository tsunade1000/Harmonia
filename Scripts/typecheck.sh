#!/bin/bash
# Vérification syntaxique et de typage de l'intégralité du projet, sans Xcode.
#
# Contexte : dans le SDK macOS récent, `@State` est adossé à une macro fournie
# par le plugin `SwiftUIMacros`, livré uniquement avec Xcode complet. Les
# Command Line Tools seuls ne peuvent donc pas compiler une vue qui l'utilise.
#
# Ce script copie les sources dans un dossier temporaire, y remplace `@State`
# par un substitut au comportement de typage identique (même `wrappedValue`,
# même `projectedValue: Binding`), puis lance `swiftc -typecheck`. Tout est
# ainsi vérifié : signatures, appels, conformances, exhaustivité des `switch`.
#
# Usage : Scripts/typecheck.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="$(xcrun --show-sdk-path --sdk macosx)"
TARGET="arm64-apple-macos12.0"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# La dépendance AudioTags est compilée à part : elle n'utilise aucune macro et
# se construit donc avec les seuls Command Line Tools, contrairement aux vues.
swift build --target AudioTags >/dev/null 2>&1 || {
    echo "Compilation de la dépendance AudioTags impossible." >&2
    exit 1
}
MODULE_DIR="$(find "$ROOT/.build" -name 'AudioTags.swiftmodule' -maxdepth 5 -print -quit | xargs dirname)"
if [ -z "$MODULE_DIR" ]; then
    echo "Module AudioTags introuvable après compilation." >&2
    exit 1
fi

cp -R "$ROOT/Sources/Harmonia" "$WORK/src"

# Substitution de l'attribut, y compris en début de ligne et après un modificateur.
find "$WORK/src" -name '*.swift' -print0 | xargs -0 sed -i '' -E 's/@State([[:space:]])/@StateTypecheckShim\1/g'

cat > "$WORK/src/__Shim.swift" <<'SHIM'
import SwiftUI

/// Substitut de `@State` utilisé uniquement par Scripts/typecheck.sh.
/// Reproduit exactement la surface de typage de `SwiftUI.State` ; il n'est
/// jamais compilé dans l'application livrée.
@propertyWrapper
struct StateTypecheckShim<Value>: DynamicProperty {
    private final class Storage { var value: Value; init(_ value: Value) { self.value = value } }
    private let storage: Storage

    init(wrappedValue: Value) { storage = Storage(wrappedValue) }
    init(initialValue: Value) { storage = Storage(initialValue) }

    var wrappedValue: Value {
        get { storage.value }
        nonmutating set { storage.value = newValue }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { storage.value }, set: { storage.value = $0 })
    }
}
SHIM

echo "Typage de $(find "$WORK/src" -name '*.swift' | wc -l | tr -d ' ') fichiers…"
swiftc -typecheck \
    -sdk "$SDK" \
    -target "$TARGET" \
    -swift-version 5 \
    -I "$MODULE_DIR" \
    $(find "$WORK/src" -name '*.swift')

echo "✓ Aucun problème de typage."
