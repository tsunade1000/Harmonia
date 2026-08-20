#!/usr/bin/env swift
import Foundation

// Vérifie l'intégrité de Harmonia.xcodeproj sans Xcode.
//
// `project.pbxproj` est une property list « ancien style » : `plutil` ne sait
// pas la lire, mais `PropertyListSerialization` si, en mode `.openStep`. On en
// profite pour contrôler ce qu'un simple `grep` ne verrait pas : références
// croisées, exhaustivité des phases de compilation, cohérence des chemins.
//
// Usage : swift Scripts/verify-project.swift [racine du projet]

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1
               ? CommandLine.arguments[1]
               : FileManager.default.currentDirectoryPath)
let projectURL = root.appendingPathComponent("Harmonia.xcodeproj/project.pbxproj")

var problems: [String] = []
func check(_ condition: Bool, _ message: @autoclosure () -> String) {
    if !condition { problems.append(message()) }
}

guard let data = try? Data(contentsOf: projectURL) else {
    print("✗ Fichier introuvable : \(projectURL.path)")
    exit(1)
}

var format = PropertyListSerialization.PropertyListFormat.openStep
let plist: Any
do {
    plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
} catch {
    print("✗ project.pbxproj illisible : \(error.localizedDescription)")
    exit(1)
}

guard let project = plist as? [String: Any],
      let objects = project["objects"] as? [String: Any] else {
    print("✗ Structure racine inattendue")
    exit(1)
}

print("Analyse de \(projectURL.lastPathComponent) — \(objects.count) objets")

// 1. Toute référence pointe vers un objet existant.
let identifiers = Set(objects.keys)
let identifierPattern = try! NSRegularExpression(pattern: "^[0-9A-F]{24}$")

func isIdentifier(_ value: String) -> Bool {
    identifierPattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
}

var referenced = Set<String>()
func walk(_ value: Any) {
    switch value {
    case let dictionary as [String: Any]:
        for (key, nested) in dictionary where key != "isa" { walk(nested) }
    case let array as [Any]:
        array.forEach(walk)
    case let string as String:
        if isIdentifier(string) { referenced.insert(string) }
    default:
        break
    }
}
walk(objects)
if let rootObject = project["rootObject"] as? String { referenced.insert(rootObject) }

let dangling = referenced.subtracting(identifiers)
check(dangling.isEmpty, "références orphelines : \(dangling.sorted().joined(separator: ", "))")

// 2. La racine, les cibles et leurs produits sont cohérents.
guard let rootID = project["rootObject"] as? String,
      let rootProject = objects[rootID] as? [String: Any] else {
    print("✗ rootObject absent")
    exit(1)
}
check(rootProject["isa"] as? String == "PBXProject", "rootObject n'est pas un PBXProject")
let targetIDs = rootProject["targets"] as? [String] ?? []
check(targetIDs.count == 2, "2 cibles attendues, \(targetIDs.count) trouvée(s)")

// 3. Chaque fichier Swift du dépôt figure dans la phase de compilation adéquate.
func swiftFiles(in directory: String) -> Set<String> {
    let base = root.appendingPathComponent(directory)
    guard let enumerator = FileManager.default.enumerator(at: base,
                                                          includingPropertiesForKeys: nil) else { return [] }
    var names = Set<String>()
    for case let url as URL in enumerator where url.pathExtension == "swift" {
        names.insert(url.lastPathComponent)
    }
    return names
}

/// Noms de fichiers compilés par une cible.
func compiledFileNames(target targetID: String) -> Set<String> {
    guard let target = objects[targetID] as? [String: Any],
          let phases = target["buildPhases"] as? [String] else { return [] }
    var names = Set<String>()
    for phaseID in phases {
        guard let phase = objects[phaseID] as? [String: Any],
              phase["isa"] as? String == "PBXSourcesBuildPhase",
              let files = phase["files"] as? [String] else { continue }
        for buildFileID in files {
            guard let buildFile = objects[buildFileID] as? [String: Any],
                  let fileRefID = buildFile["fileRef"] as? String,
                  let fileRef = objects[fileRefID] as? [String: Any],
                  let path = fileRef["path"] as? String else { continue }
            names.insert((path as NSString).lastPathComponent)
        }
    }
    return names
}

for targetID in targetIDs {
    guard let target = objects[targetID] as? [String: Any],
          let name = target["name"] as? String else { continue }
    let compiled = compiledFileNames(target: targetID)
    let expected = name.hasSuffix("Tests")
        ? swiftFiles(in: "Tests/HarmoniaTests")
        : swiftFiles(in: "Sources/Harmonia")

    let missing = expected.subtracting(compiled)
    let extra = compiled.subtracting(expected)
    check(missing.isEmpty, "\(name) : fichiers absents de la compilation — \(missing.sorted().joined(separator: ", "))")
    check(extra.isEmpty, "\(name) : fichiers compilés mais introuvables sur disque — \(extra.sorted().joined(separator: ", "))")
    print("  \(name) : \(compiled.count) fichier(s) compilé(s)")
}

// 4. Les fichiers référencés existent réellement.
var missingOnDisk: [String] = []
for (_, value) in objects {
    guard let object = value as? [String: Any],
          object["isa"] as? String == "PBXFileReference",
          let sourceTree = object["sourceTree"] as? String, sourceTree == "<group>",
          let path = object["path"] as? String else { continue }
    // On ne résout pas la hiérarchie de groupes : on cherche le nom de fichier
    // quelque part dans le dépôt, ce qui suffit à repérer une référence morte.
    let name = (path as NSString).lastPathComponent
    let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
        .contains { element in
            (element as? URL)?.lastPathComponent == name
        } ?? false
    if !found { missingOnDisk.append(path) }
}
check(missingOnDisk.isEmpty, "références vers des fichiers absents : \(missingOnDisk.joined(separator: ", "))")

// 5. Les trois langues sont déclarées.
let regions = Set(rootProject["knownRegions"] as? [String] ?? [])
for language in ["fr", "en", "es"] {
    check(regions.contains(language), "langue absente de knownRegions : \(language)")
}

// 6. Réglages critiques.
if let listID = rootProject["buildConfigurationList"] as? String,
   let list = objects[listID] as? [String: Any],
   let configIDs = list["buildConfigurations"] as? [String] {
    for configID in configIDs {
        guard let config = objects[configID] as? [String: Any],
              let settings = config["buildSettings"] as? [String: Any],
              let name = config["name"] as? String else { continue }
        check(settings["MACOSX_DEPLOYMENT_TARGET"] as? String == "12.0",
              "\(name) : cible de déploiement inattendue")
        check(settings["SWIFT_VERSION"] as? String == "5.0",
              "\(name) : version Swift inattendue")
    }
}

print("")
if problems.isEmpty {
    print("✓ Projet Xcode cohérent (format \(format == .openStep ? "openStep" : "autre"))")
    exit(0)
} else {
    for problem in problems { print("✗ \(problem)") }
    exit(1)
}
