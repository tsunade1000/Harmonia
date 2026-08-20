#!/bin/bash
# Exécute la suite XCTest sans Xcode.
#
# Deux obstacles empêchent `swift test` de fonctionner avec les seuls
# Command Line Tools :
#   1. `XCTest.framework` n'est livré qu'avec Xcode ;
#   2. `@State` est adossé à une macro (`SwiftUIMacros`) fournie par Xcode.
#
# Ce script contourne les deux : il compile les couches non graphiques
# (Models, Persistence, Services, Utilities, ViewModels) avec les *mêmes*
# fichiers de test, un substitut d'XCTest et un point d'entrée généré.
#
# Usage : Scripts/run-tests.sh [motif]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="$(xcrun --show-sdk-path --sdk macosx)"
FILTER="${1:-}"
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

# Couches testées : l'interface (Views, App) est exclue, elle relève des tests UI.
SOURCES=$(find "$ROOT/Sources/Harmonia/Models" \
                "$ROOT/Sources/Harmonia/Persistence" \
                "$ROOT/Sources/Harmonia/Services" \
                "$ROOT/Sources/Harmonia/Utilities" \
                "$ROOT/Sources/Harmonia/ViewModels" -name '*.swift')

cp -R "$ROOT/Tests/HarmoniaTests" "$WORK/tests"
# Un seul module ici : `@testable import` n'a plus lieu d'être, et `import
# XCTest` devient le substitut — remplacé par Foundation, qu'XCTest réexporte.
find "$WORK/tests" -name '*.swift' -print0 \
    | xargs -0 sed -i '' -E 's/^import XCTest$/import Foundation/; /^@testable import Harmonia$/d'

# Génération du point d'entrée à partir des classes et méthodes découvertes.
python3 - "$WORK" "$FILTER" <<'PYTHON'
import pathlib, re, sys

work = pathlib.Path(sys.argv[1])
pattern = sys.argv[2] if len(sys.argv) > 2 else ""

suite_re = re.compile(r'^(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase\b')
test_re = re.compile(r'^\s*func\s+(test\w*)\s*\(\s*\)(\s*(?:async\s*)?throws)?')

suites = []
for path in sorted(work.glob("tests/*.swift")):
    current = None
    for line in path.read_text(encoding="utf-8").splitlines():
        match = suite_re.match(line)
        if match:
            current = (match.group(1), [])
            suites.append(current)
            continue
        match = test_re.match(line)
        if match and current is not None:
            current[1].append(match.group(1))

lines = ["// Point d'entrée généré par Scripts/run-tests.sh — ne pas modifier.",
         "import Foundation", "", "var totalPassed = 0", "var totalFailed = 0", ""]

count = 0
for suite, tests in suites:
    selected = [t for t in tests if not pattern or pattern.lower() in (suite + "." + t).lower()]
    if not selected:
        continue
    lines.append('let result_%s = runSuite("%s", [' % (suite, suite))
    for test in selected:
        count += 1
        lines.append('    TestCaseEntry(name: "%s", run: {' % test)
        lines.append('        let instance = %s()' % suite)
        lines.append('        try instance.setUpWithError()')
        lines.append('        instance.setUp()')
        lines.append('        defer { instance.tearDown(); try? instance.tearDownWithError() }')
        lines.append('        try instance.%s()' % test)
        lines.append('    }),')
    lines.append('])')
    lines.append('totalPassed += result_%s.passed' % suite)
    lines.append('totalFailed += result_%s.failed' % suite)
    lines.append('')

lines += [
    'print("")',
    'if totalFailed == 0 {',
    '    print("\\u{001B}[32m\\u{001B}[1m✓ \\(totalPassed) tests réussis\\u{001B}[0m")',
    '} else {',
    '    print("\\u{001B}[31m\\u{001B}[1m✗ \\(totalFailed) échec(s) sur \\(totalPassed + totalFailed) tests\\u{001B}[0m")',
    '}',
    'exit(totalFailed == 0 ? 0 : 1)',
]
(work / "main.swift").write_text("\n".join(lines) + "\n", encoding="utf-8")
print("%d tests sélectionnés dans %d suites" % (count, len([s for s, t in suites if t])))
PYTHON

swiftc -O \
    -sdk "$SDK" \
    -target arm64-apple-macos12.0 \
    -swift-version 5 \
    -suppress-warnings \
    -I "$MODULE_DIR" \
    -o "$WORK/harmonia-tests" \
    "$MODULE_DIR/AudioTags.o" \
    $SOURCES \
    "$ROOT/Scripts/support/XCTestShim.swift" \
    $(find "$WORK/tests" -name '*.swift') \
    "$WORK/main.swift"

"$WORK/harmonia-tests"
