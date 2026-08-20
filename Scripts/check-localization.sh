#!/bin/bash
# Vérifie que chaque clé utilisée dans le code existe dans les trois catalogues,
# et signale les clés traduites mais jamais employées.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RES="$ROOT/Sources/Harmonia/Resources"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# Clés littérales : "clé".localized  et  .localized("clé")
grep -rhoE '"[a-zA-Z][a-zA-Z0-9_.]*"\.localized' "$ROOT/Sources" 2>/dev/null \
  | sed 's/"\(.*\)"\.localized/\1/' > "$TMP/used" || true
grep -rhoE 'localized\("[a-zA-Z][a-zA-Z0-9_.]*"' "$ROOT/Sources" 2>/dev/null \
  | sed 's/localized("\(.*\)"/\1/' >> "$TMP/used" || true

# Familles construites dynamiquement : "prefix.\(rawValue)" — on les recense
# depuis les `rawValue` des énumérations concernées, listés ici explicitement.
cat >> "$TMP/used" <<'DYN'
sort.title
sort.artist
sort.album
sort.genre
sort.year
sort.duration
sort.dateAdded
sort.lastPlayed
sort.playCount
sort.rating
sort.trackNumber
player.repeat.off
player.repeat.all
player.repeat.one
settings.appearance.system
settings.appearance.light
settings.appearance.dark
visualizer.style.bars
visualizer.style.mirror
visualizer.style.wave
visualizer.style.circle
visualizer.style.off
library.view.list
library.view.grid
lyrics.source.embedded
lyrics.source.sidecarFile
lyrics.source.manual
lyrics.source.none
theme.accent.harmonia
theme.accent.ember
theme.accent.forest
theme.accent.ocean
theme.accent.plum
theme.accent.graphite
theme.accent.system
eq.preset.flat
eq.preset.rock
eq.preset.pop
eq.preset.jazz
eq.preset.classical
eq.preset.electronic
eq.preset.vocal
eq.preset.bassboost
eq.preset.trebleboost
eq.preset.loudness
eq.preset.podcast
DYN

for field in title artist albumArtist album genre composer comment year rating playCount \
             skipCount duration bitRate sampleRate dateAdded lastPlayed format isFavorite \
             isCompilation isLossless; do
    echo "smart.field.$field" >> "$TMP/used"
done
for comparator in equals notEquals contains notContains beginsWith endsWith greaterThan \
                  lessThan between inLastDays notInLastDays isTrue isFalse; do
    echo "smart.comparator.$comparator" >> "$TMP/used"
done

sort -u "$TMP/used" > "$TMP/used_sorted"

status=0
for lang in fr en es; do
    grep -oE '^"[^"]+"' "$RES/$lang.lproj/Localizable.strings" | tr -d '"' | sort -u > "$TMP/have_$lang"
    missing="$(comm -23 "$TMP/used_sorted" "$TMP/have_$lang" || true)"
    if [ -n "$missing" ]; then
        echo "✗ $lang — clés manquantes :"
        echo "$missing" | sed 's/^/    /'
        status=1
    else
        echo "✓ $lang — $(wc -l < "$TMP/have_$lang" | tr -d ' ') clés, aucune manquante"
    fi
done

unused="$(comm -13 "$TMP/used_sorted" "$TMP/have_fr" || true)"
if [ -n "$unused" ]; then
    echo "· clés traduites mais non utilisées :"
    echo "$unused" | sed 's/^/    /'
fi
exit $status
