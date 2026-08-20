# Harmonia

Lecteur musical pour macOS, écrit en Swift et SwiftUI. Architecture MVVM,
persistance Core Data, moteur audio bâti sur `AVAudioEngine`.

![macOS 12+](https://img.shields.io/badge/macOS-12%2B-black)
![Swift 5](https://img.shields.io/badge/Swift-5-orange)
![Licence MIT](https://img.shields.io/badge/licence-MIT-blue)

![Harmonia](docs/screenshot.png)

---

## Démarrage

```bash
open ~/Developer/Harmonia/Harmonia.xcodeproj
```

Puis **⌘R**. Le schéma `Harmonia` est déjà partagé ; les tests se lancent avec **⌘U**.

### Prérequis

| | Version |
|---|---|
| macOS | 12.0 ou ultérieur |
| Xcode | 14 ou ultérieur (**complet**, pas seulement les Command Line Tools) |
| Swift | 5.0 (mode de langage Swift 5) |

Une seule dépendance, résolue automatiquement par Xcode :
[swift-audio-tags](https://github.com/tsunade1000/swift-audio-tags), qui fournit
les analyseurs FLAC et ID3 — extraits de ce projet.

> **Pourquoi Xcode complet est nécessaire.** Dans les SDK macOS récents,
> `@State` n'est plus un simple *property wrapper* : il est adossé à une macro
> fournie par le greffon `SwiftUIMacros`, livré uniquement avec Xcode. De même,
> `XCTest.framework` n'existe pas dans les Command Line Tools. Sans Xcode, il
> reste possible de **tout vérifier** avec `make check` (voir plus bas), mais pas
> de produire l'application.

Au premier lancement, Harmonia propose d'ajouter un dossier de musique. macOS
demandera l'autorisation d'accéder à `~/Musique` : c'est le fonctionnement normal
du bac à sable, l'autorisation est mémorisée par un signet à portée de sécurité.

### Essayer sans fournir sa propre musique

```bash
make sample-library
```

Génère cinq pistes courtes — deux albums, tags complets, pochettes — dans
`~/Music/Harmonia-Demo`, prêtes à importer. Pratique pour parcourir
l'application ou reproduire un bogue sans partager sa discothèque.

---

## Ce que fait l'application

### Lecture

- **Formats** : MP3, AAC, ALAC, FLAC, WAV, AIFF, CAF.
- **Enchaînement sans blanc** (*gapless*) : la piste suivante est mise en file
  sur le même nœud audio lorsque son format est identique — le matériel enchaîne
  sans la moindre discontinuité, ce qui compte sur les albums live et les
  enregistrements classiques.
- **Fondu enchaîné** à puissance constante, durée réglable de 1 à 12 s. La
  courbe est en cosinus/sinus, et non linéaire : deux signaux décorrélés
  s'additionnent en puissance, un fondu linéaire creuserait le volume au milieu
  du croisement.
- **Égaliseur 10 bandes** (32 Hz → 16 kHz), préamplification, 11 préréglages
  fournis et préréglages personnalisés. Les bandes extrêmes utilisent un filtre
  en plateau, les autres un filtre paramétrique d'environ une octave.
- **Normalisation du volume** à partir des tags ReplayGain présents dans les
  fichiers, avec niveau cible réglable.
- **File d'attente** dynamique : « Lire ensuite », « Ajouter à la file »,
  réordonnancement par glisser-déposer, aléatoire et répétition.
- **Sortie audio** sélectionnable, AirPlay compris (voir *Limites connues*).
- **Visualisations temps réel** : barres, miroir, onde, cercle. FFT de 2048
  points avec fenêtre de Hann, regroupement logarithmique des bandes.

### Bibliothèque

- Import récursif de dossiers, analyse parallèle bornée au nombre de cœurs.
- Extraction des métadonnées : ID3 (v2.3 et v2.4), atomes iTunes/MP4, et
  **Vorbis comments FLAC** — `AVFoundation` décode le FLAC mais n'expose ni ses
  tags ni ses pochettes. Ces analyseurs vivent dans
  [swift-audio-tags](https://github.com/tsunade1000/swift-audio-tags).
- Regroupement par album, artiste et genre, recalculé à la volée.
- **Recherche indexée** : index inversé jeton → pistes, recherche par préfixe au
  fil de la frappe, insensible à la casse et aux accents (« ete » trouve « Été »),
  et requêtes qualifiées (`artiste:chopin`, `annee:1959`, `genre:jazz`).
- Tri multi-colonnes stable, filtres (favoris, note minimale, format, année).
- Notes de 0 à 5 étoiles, favoris, compteurs d'écoute et de passage.
- Détection des doublons : empreinte binaire rapide, puis recoupement
  artiste + titre + durée.

### Listes de lecture

- Listes manuelles, réordonnables par glisser-déposer depuis la liste des pistes.
- **Listes intelligentes** : règles combinables en ET/OU sur 20 champs, plafond
  avec critère de sélection, mise à jour automatique.
- Import/export **M3U** (chemins relatifs lorsque c'est possible) et **XML**
  compatible avec les exports iTunes.
- Épinglage en haut de la barre latérale.

### Métadonnées

- Éditeur de tags complet, **édition par lot** : les champs non modifiés ne sont
  pas écrits, ce qui permet de changer le genre de 40 pistes sans toucher à
  leurs titres.
- Écriture réelle dans les fichiers : ID3v2.4 pour le MP3 et Vorbis comments
  pour le FLAC (avec **conservation des trames et blocs non gérés** : POPM,
  chapitres, `SEEKTABLE`…), atomes MPEG-4 en copie de flux pour M4A/ALAC —
  l'audio n'est jamais réencodé.
- Recherche de pochettes manquantes via le service public de recherche Apple
  Music (aucune clé d'API, seuls l'artiste et l'album sont transmis).
- **Paroles** intégrées (`USLT`, `LYRICS`) ou fichier `.lrc` voisin, avec
  affichage synchronisé et mode karaoké. Cliquer une ligne déplace la lecture.

### Intégration système

- Touches média du clavier, casques Bluetooth et Centre de contrôle via
  `MPRemoteCommandCenter` — aucune capture d'événements de bas niveau, donc
  aucune autorisation « Accessibilité » à accorder.
- Centre « En cours de lecture » et notifications de changement de piste.
- Élément de barre des menus, menu du Dock, badge de progression d'import.
- **Mini-lecteur** flottant, redimensionnable : son contenu s'enrichit avec la
  hauteur de la fenêtre (commandes seules → pochette → visualiseur).
- Touch Bar sur les MacBook Pro équipés.
- **Handoff** : l'écoute en cours est publiée comme `NSUserActivity` et peut
  être reprise sur un autre Mac exécutant Harmonia.
- Partage via les services du système, copie du titre, recherche en ligne.

### Suivi d'écoute

- Statistiques : temps d'écoute, classements artistes/albums/titres/genres,
  répartition par heure, par jour de la semaine et sur 30 jours.
- **Recommandations** explicables : affinité d'artiste et de genre pondérée par
  une décroissance exponentielle (demi-vie ≈ 30 jours), bonus aux pistes bien
  notées jamais écoutées, pénalité aux pistes souvent passées. Pas
  d'apprentissage automatique — le calcul est lisible dans
  `StatisticsService.recommendations`.
- **Scrobbling Last.fm** avec file hors ligne persistée et rejeu automatique.
- **Sauvegardes automatiques** de la bibliothèque en JSON, une par jour, sept
  conservées, restauration par fusion ou remplacement.

### Interface

- Mode clair et sombre, sept palettes d'accentuation, teinte dérivée de la
  pochette (saturée puis bornée pour préserver le contraste du texte).
- Trois langues : **français**, anglais, espagnol — 402 chaînes chacune.
- Accessibilité : libellés VoiceOver sur les contrôles, contrôle de note
  ajustable aux flèches, respect de « Réduire les animations ».

---

## Architecture

```
Sources/Harmonia/
├── App/            Point d'entrée, conteneur de dépendances, intégrations AppKit
├── Models/         Types valeur : Track, Album, Playlist, PlayQueue, règles…
├── Persistence/    Core Data : modèle programmatique, pile, dépôt
├── Services/       Moteur audio, métadonnées, bibliothèque, réseau, système
├── Utilities/       DSP, fichiers, images, verrous, journalisation, erreurs
├── ViewModels/     Une vue-modèle par domaine d'interface
├── Views/          SwiftUI, composants partagés dans Views/Components
└── Resources/      fr.lproj, en.lproj, es.lproj
```

Quelques décisions structurantes, et leurs raisons :

**Le modèle Core Data est décrit en Swift, pas dans un `.xcdatamodeld`.**
Il reste identique que la compilation passe par Xcode ou par SwiftPM, il est
testable sans bundle, et les migrations légères continuent de fonctionner.

**Aucun `NSManagedObject` ne sort de `LibraryRepository`.** Les couches
supérieures ne manipulent que des structures immuables `Sendable`, ce qui
supprime toute question de thread-safety dans les vues et permet de trier
50 000 pistes hors du thread principal.

**Albums, artistes et genres ne sont pas persistés.** Ils sont dérivés du
tableau de pistes à chaque changement, en un seul passage. Il devient impossible
qu'ils divergent de la réalité.

**`AVAudioEngine` plutôt qu'`AVPlayer`.** `AVPlayer` ne donne accès ni au flux
PCM — donc ni égaliseur ni analyse spectrale — ni à un échéancier assez fin pour
un enchaînement sans blanc. Le graphe est :

```
  playerA ─► gainA ─┐
                    ├─► preMixer ─► égaliseur ─► mixer principal ─► sortie
  playerB ─► gainB ─┘                    │
                                         └─► prise d'analyse (spectre / niveaux)
```

Deux nœuds de lecture rendent le fondu enchaîné possible ; hors fondu, le second
reste silencieux.

**`HSplitView` plutôt que `NavigationView`.** `NavigationView` est déprécié
depuis macOS 13 et `NavigationSplitView` n'existe pas sur macOS 12, la cible
minimale. `HSplitView` fonctionne partout et offre en prime des séparateurs
redimensionnables.

---

## Vérification sans Xcode

Trois scripts permettent de tout contrôler avec les seuls Command Line Tools :

```bash
make check
```

| Cible | Rôle |
|---|---|
| `make typecheck` | Analyse de typage des 72 fichiers. Substitue un équivalent de `@State` pour contourner la macro absente, et compile la dépendance `AudioTags` à part — elle n'utilise aucune macro. |
| `make test` | Compile et **exécute** les 163 tests. Substitue une implémentation minimale d'XCTest, exposant les mêmes signatures — les fichiers de test sont les mêmes qu'en Xcode. |
| `make lint-strings` | Vérifie que chaque clé employée dans le code existe dans les trois catalogues, et signale les traductions orphelines. |
| `make project` | Régénère `Harmonia.xcodeproj` depuis l'arborescence réelle. |
| `make icon` | Régénère l'icône (dessinée par code, jamais un binaire opaque). |

`swift Scripts/verify-project.swift .` analyse `project.pbxproj` comme une
property list « ancien style » et contrôle les références croisées, l'absence de
fichier oublié dans les phases de compilation, les langues déclarées et les
réglages critiques.

Filtrer les tests :

```bash
make test FILTER=FLAC
```

### Couverture des tests

163 tests ici, plus 92 dans
[swift-audio-tags](https://github.com/tsunade1000/swift-audio-tags) pour les
analyseurs de fichiers. Les plus utiles portent sur du code où une régression
passerait inaperçue :

- `PlayQueueTests` — répétition, aléatoire (chaque piste visitée exactement une
  fois), éléments prioritaires, suppression avant la piste courante, sérialisation.
- `AudioUtilitiesTests` — le fondu vérifie la propriété de puissance constante
  sur toute la course ; le niveau RMS d'une sinusoïde pleine échelle est
  contrôlé à −3,01 dB.
- `SearchServiceTests`, `SmartPlaylistTests`, `SortDescriptorTests`,
  `StatisticsServiceTests`, `LyricsTests`, `FileUtilitiesTests`, `LibraryBackupTests`…

---

## Configuration

### Last.fm

Harmonia n'embarque aucune clé d'API : créez la vôtre sur
<https://www.last.fm/api/account/create>, puis renseignez-la dans
**Réglages ▸ Last.fm**.

L'authentification utilise le flux « bureau » : Harmonia demande un jeton, ouvre
la page d'autorisation dans votre navigateur, puis échange le jeton contre une
clé de session. **Votre mot de passe ne transite jamais par l'application.**

### Bac à sable et autorisations

L'application est *sandboxée* (`Support/Harmonia.entitlements`) :

- accès en lecture et écriture aux seuls fichiers choisis via le sélecteur —
  l'écriture est nécessaire à l'éditeur de tags ;
- signets à portée de sécurité pour conserver l'accès aux dossiers surveillés
  entre deux lancements (`Utilities/BookmarkStore.swift`) ;
- accès réseau sortant, utilisé uniquement par la recherche de pochettes et le
  scrobbling, tous deux désactivables.

---

## Limites connues

Ces points sont explicites plutôt que masqués.

| Sujet | État |
|---|---|
| **Écriture des tags WAV et AIFF** | Non implémentée. La lecture fonctionne ; les modifications restent enregistrées dans la bibliothèque Harmonia mais ne sont pas écrites dans le fichier. `AudioFormat.supportsTagWriting` le déclare honnêtement, et l'éditeur le signale. Le FLAC, lui, est inscriptible depuis l'extraction des analyseurs. |
| **Téléchargement de métadonnées** | Limité aux pochettes. Compléter titres et crédits demanderait MusicBrainz ou Discogs, donc une clé d'API et une politique de correspondance ; l'application propose à la place une recherche en ligne depuis le menu contextuel. |
| **AirPlay** | Passe par la sélection de la sortie audio. macOS expose chaque destination AirPlay comme un périphérique Core Audio, mais il faut d'abord l'activer depuis le Centre de contrôle : il n'existe pas d'équivalent d'`AVRoutePickerView` pour `AVAudioEngine`. |
| **Handoff** | Publie et reprend l'écoute entre deux Mac exécutant Harmonia. Il n'y a pas d'application iOS compagnon. |
| **Tests d'interface (XCUITest)** | **Non fournis.** Ils ne peuvent être ni compilés ni exécutés dans l'environnement où ce projet a été écrit, et une suite d'interface jamais exécutée donne une fausse impression de couverture. Les vues portent déjà les libellés d'accessibilité nécessaires, ce qui en est le prérequis. |
| **Normalisation du volume** | S'appuie sur les tags ReplayGain présents dans les fichiers. Les pistes qui n'en ont pas ne sont pas analysées à la volée. |

---

## Contribuer

Les rapports d'anomalie et les pull requests sont bienvenus. Avant de proposer
un changement :

```bash
make check
```

doit passer au vert — typage, tests, catalogues de traduction et cohérence du
projet Xcode. Toute nouvelle chaîne d'interface doit être ajoutée aux trois
fichiers `Localizable.strings`, ce que `make lint-strings` vérifie.

## Licence

[MIT](LICENSE).

## À propos de la genèse du projet

Ce code a été écrit avec l'assistance de Claude (Anthropic), sur la base d'une
spécification détaillée, puis relu et vérifié : 190 tests unitaires, analyse de
typage complète et contrôle de cohérence du projet Xcode s'exécutent via
`make check`.
