#!/usr/bin/env python3
"""Génère Harmonia.xcodeproj à partir de l'arborescence des sources.

Le fichier project.pbxproj est un format ancien (property list NeXTSTEP) que
l'on ne modifie normalement qu'à travers Xcode. Le générer permet ici de :
  * garantir que le projet reflète exactement le contenu du dépôt ;
  * régénérer le projet après l'ajout de fichiers, sans conflit de fusion ;
  * documenter les réglages de compilation en un seul endroit lisible.

Usage : python3 Scripts/generate-xcodeproj.py
"""

import hashlib
import pathlib
import re
import shutil
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PROJECT_NAME = "Harmonia"
# Dépendances SwiftPM déclarées par le projet Xcode.
PACKAGES = [
    {
        "name": "swift-audio-tags",
        "url": "https://github.com/tsunade1000/swift-audio-tags",
        "minimumVersion": "1.0.0",
        "products": ["AudioTags"],
    }
]
BUNDLE_ID = "com.harmonia.app"
DEPLOYMENT_TARGET = "12.0"
SWIFT_VERSION = "5.0"
LANGUAGES = ["fr", "en", "es"]


def uid(*parts):
    """Identifiant stable de 24 caractères hexadécimaux."""
    digest = hashlib.md5("::".join(parts).encode("utf-8")).hexdigest().upper()
    return digest[:24]


def file_type(path):
    suffix = path.suffix.lower()
    return {
        ".swift": "sourcecode.swift",
        ".plist": "text.plist.xml",
        ".entitlements": "text.plist.entitlements",
        ".strings": "text.plist.strings",
        ".xcassets": "folder.assetcatalog",
        ".md": "net.daringfireball.markdown",
        ".json": "text.json",
    }.get(suffix, "text")


class Project:
    def __init__(self):
        self.objects = []          # (section, uid, corps, commentaire)
        self.build_files = {}      # uid fichier -> uid PBXBuildFile

    def add(self, section, identifier, body, comment=""):
        self.objects.append((section, identifier, body, comment))

    def build_file(self, file_uid, name, phase):
        identifier = uid("buildfile", file_uid, phase)
        self.build_files[(file_uid, phase)] = identifier
        self.add("PBXBuildFile", identifier,
                 "{isa = PBXBuildFile; fileRef = %s /* %s */; }" % (file_uid, name),
                 "%s in %s" % (name, phase))
        return identifier

    def render(self):
        sections = {}
        for section, identifier, body, comment in self.objects:
            sections.setdefault(section, []).append((identifier, body, comment))

        order = ["PBXBuildFile", "PBXContainerItemProxy", "PBXFileReference",
                 "PBXFrameworksBuildPhase", "PBXGroup", "PBXNativeTarget",
                 "PBXProject", "PBXResourcesBuildPhase", "PBXSourcesBuildPhase",
                 "PBXTargetDependency", "PBXVariantGroup",
                 "XCBuildConfiguration", "XCConfigurationList",
                 "XCRemoteSwiftPackageReference", "XCSwiftPackageProductDependency"]

        lines = ["// !$*UTF8*$!", "{",
                 "\tarchiveVersion = 1;", "\tclasses = {", "\t};",
                 "\tobjectVersion = 56;", "\tobjects = {"]
        for section in order:
            entries = sections.get(section)
            if not entries:
                continue
            lines.append("")
            lines.append("/* Begin %s section */" % section)
            for identifier, body, comment in sorted(entries, key=lambda item: item[0]):
                label = " /* %s */" % comment if comment else ""
                lines.append("\t\t%s%s = %s;" % (identifier, label, body))
            lines.append("/* End %s section */" % section)
        lines.append("\t};")
        lines.append("\trootObject = %s /* Project object */;" % uid("project"))
        lines.append("}")
        return "\n".join(lines) + "\n"


def collect(directory, patterns=(".swift",)):
    """Fichiers d'un dossier, triés, filtrés par extension."""
    if not directory.exists():
        return []
    return sorted(
        (path for path in directory.iterdir()
         if path.is_file() and path.suffix in patterns),
        key=lambda path: path.name)


def settings_block(pairs, indent=4):
    tab = "\t" * indent
    lines = []
    for key, value in pairs:
        if isinstance(value, list):
            lines.append("%s%s = (" % (tab, key))
            for item in value:
                lines.append("%s\t%s," % (tab, quote(item)))
            lines.append("%s);" % tab)
        else:
            lines.append("%s%s = %s;" % (tab, key, quote(value)))
    return "\n".join(lines)


# En plist « ancien style », une chaîne nue ne peut contenir que des
# alphanumériques et `_ . / -`. Tout le reste — et notamment les substitutions
# `$(VARIABLE)` omniprésentes dans les réglages Xcode — doit être entre
# guillemets, sans quoi l'analyseur s'arrête sur la parenthèse ouvrante.
UNQUOTED = re.compile(r"[A-Za-z0-9_./-]+")


def quote(value):
    if UNQUOTED.fullmatch(value):
        return value
    return '"%s"' % value.replace("\\", "\\\\").replace('"', '\\"')


def main():
    project = Project()
    source_root = ROOT / "Sources" / PROJECT_NAME

    # ---- Références de fichiers et groupes des sources -------------------
    source_groups = []
    all_source_files = []

    subfolders = ["App", "Models", "Persistence", "Services", "Utilities",
                  "ViewModels", "Views"]
    for folder in subfolders:
        directory = source_root / folder
        children = []
        for path in collect(directory):
            ref = uid("file", str(path))
            project.add("PBXFileReference", ref,
                        "{isa = PBXFileReference; lastKnownFileType = %s; path = %s; sourceTree = \"<group>\"; }"
                        % (file_type(path), quote(path.name)), path.name)
            project.build_file(ref, path.name, "Sources")
            children.append((ref, path.name))
            all_source_files.append((ref, path.name))

        # Sous-groupe éventuel (Views/Components).
        nested = directory / "Components"
        if nested.exists():
            nested_children = []
            for path in collect(nested):
                ref = uid("file", str(path))
                project.add("PBXFileReference", ref,
                            "{isa = PBXFileReference; lastKnownFileType = %s; path = %s; sourceTree = \"<group>\"; }"
                            % (file_type(path), quote(path.name)), path.name)
                project.build_file(ref, path.name, "Sources")
                nested_children.append((ref, path.name))
                all_source_files.append((ref, path.name))

            nested_uid = uid("group", str(nested))
            project.add("PBXGroup", nested_uid, group_body(nested_children, path_="Components"), "Components")
            children.append((nested_uid, "Components"))

        group_uid = uid("group", str(directory))
        project.add("PBXGroup", group_uid, group_body(children, path_=folder), folder)
        source_groups.append((group_uid, folder))

    # ---- Ressources localisées ------------------------------------------
    variant_children = []
    for language in LANGUAGES:
        path = source_root / "Resources" / ("%s.lproj" % language) / "Localizable.strings"
        ref = uid("file", str(path))
        project.add("PBXFileReference", ref,
                    "{isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = %s; path = %s; sourceTree = \"<group>\"; }"
                    % (language, quote("%s.lproj/Localizable.strings" % language)),
                    language)
        variant_children.append((ref, language))

    variant_uid = uid("variant", "Localizable.strings")
    project.add("PBXVariantGroup", variant_uid,
                "{\n\t\t\tisa = PBXVariantGroup;\n\t\t\tchildren = (\n%s\n\t\t\t);\n\t\t\tname = Localizable.strings;\n\t\t\tsourceTree = \"<group>\";\n\t\t}"
                % "\n".join("\t\t\t\t%s /* %s */," % (ref, name) for ref, name in variant_children),
                "Localizable.strings")
    project.build_file(variant_uid, "Localizable.strings", "Resources")

    resources_group_uid = uid("group", "Resources")
    project.add("PBXGroup", resources_group_uid,
                group_body([(variant_uid, "Localizable.strings")], path_="Resources"), "Resources")
    source_groups.append((resources_group_uid, "Resources"))

    sources_group_uid = uid("group", "SourcesRoot")
    project.add("PBXGroup", sources_group_uid,
                group_body(source_groups, path_="Sources/%s" % PROJECT_NAME, name=PROJECT_NAME),
                PROJECT_NAME)

    # ---- Support (Info.plist, entitlements, assets) ----------------------
    support_children = []
    for name in ["Info.plist", "%s.entitlements" % PROJECT_NAME, "Assets.xcassets"]:
        path = ROOT / "Support" / name
        ref = uid("file", str(path))
        project.add("PBXFileReference", ref,
                    "{isa = PBXFileReference; lastKnownFileType = %s; path = %s; sourceTree = \"<group>\"; }"
                    % (file_type(pathlib.Path(name)), quote(name)), name)
        support_children.append((ref, name))
        if name.endswith(".xcassets"):
            project.build_file(ref, name, "Resources")

    support_group_uid = uid("group", "Support")
    project.add("PBXGroup", support_group_uid, group_body(support_children, path_="Support"), "Support")

    # ---- Tests -----------------------------------------------------------
    test_children = []
    for path in collect(ROOT / "Tests" / "HarmoniaTests"):
        ref = uid("file", str(path))
        project.add("PBXFileReference", ref,
                    "{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = %s; sourceTree = \"<group>\"; }"
                    % quote(path.name), path.name)
        project.build_file(ref, path.name, "TestSources")
        test_children.append((ref, path.name))

    tests_group_uid = uid("group", "Tests")
    project.add("PBXGroup", tests_group_uid,
                group_body(test_children, path_="Tests/HarmoniaTests", name="%sTests" % PROJECT_NAME),
                "%sTests" % PROJECT_NAME)

    # ---- Produits --------------------------------------------------------
    app_product = uid("product", "app")
    tests_product = uid("product", "tests")
    project.add("PBXFileReference", app_product,
                "{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = %s.app; sourceTree = BUILT_PRODUCTS_DIR; }" % PROJECT_NAME,
                "%s.app" % PROJECT_NAME)
    project.add("PBXFileReference", tests_product,
                "{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = %sTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }" % PROJECT_NAME,
                "%sTests.xctest" % PROJECT_NAME)

    products_group_uid = uid("group", "Products")
    project.add("PBXGroup", products_group_uid,
                group_body([(app_product, "%s.app" % PROJECT_NAME),
                            (tests_product, "%sTests.xctest" % PROJECT_NAME)], name="Products"),
                "Products")

    # ---- Fichiers de premier niveau --------------------------------------
    top_level = []
    for name in ["README.md", "Package.swift"]:
        path = ROOT / name
        if not path.exists():
            continue
        ref = uid("file", str(path))
        project.add("PBXFileReference", ref,
                    "{isa = PBXFileReference; lastKnownFileType = %s; path = %s; sourceTree = \"<group>\"; }"
                    % (file_type(path), quote(name)), name)
        top_level.append((ref, name))

    main_group_uid = uid("group", "main")
    project.add("PBXGroup", main_group_uid,
                group_body(top_level + [(sources_group_uid, PROJECT_NAME),
                                        (support_group_uid, "Support"),
                                        (tests_group_uid, "%sTests" % PROJECT_NAME),
                                        (products_group_uid, "Products")]),
                "")

    # ---- Phases de compilation -------------------------------------------
    app_sources_phase = uid("phase", "app", "sources")
    project.add("PBXSourcesBuildPhase", app_sources_phase,
                phase_body("PBXSourcesBuildPhase",
                           [(project.build_files[(ref, "Sources")], name)
                            for ref, name in all_source_files]),
                "Sources")

    app_resources_phase = uid("phase", "app", "resources")
    resource_entries = [(project.build_files[(variant_uid, "Resources")], "Localizable.strings")]
    for ref, name in support_children:
        if name.endswith(".xcassets"):
            resource_entries.append((project.build_files[(ref, "Resources")], name))
    project.add("PBXResourcesBuildPhase", app_resources_phase,
                phase_body("PBXResourcesBuildPhase", resource_entries), "Resources")

    # ---- Dépendances SwiftPM ---------------------------------------------
    package_reference_ids = []
    product_dependency_ids = []
    framework_build_files = []

    for package in PACKAGES:
        reference = uid("package", package["name"])
        project.add("XCRemoteSwiftPackageReference", reference,
                    "{\n\t\t\tisa = XCRemoteSwiftPackageReference;\n\t\t\trepositoryURL = %s;\n\t\t\trequirement = {\n\t\t\t\tkind = upToNextMajorVersion;\n\t\t\t\tminimumVersion = %s;\n\t\t\t};\n\t\t}"
                    % (quote(package["url"]), quote(package["minimumVersion"])),
                    'XCRemoteSwiftPackageReference "%s"' % package["name"])
        package_reference_ids.append((reference, 'XCRemoteSwiftPackageReference "%s"' % package["name"]))

        for product in package["products"]:
            dependency = uid("product-dependency", package["name"], product)
            project.add("XCSwiftPackageProductDependency", dependency,
                        "{\n\t\t\tisa = XCSwiftPackageProductDependency;\n\t\t\tpackage = %s /* XCRemoteSwiftPackageReference \"%s\" */;\n\t\t\tproductName = %s;\n\t\t}"
                        % (reference, package["name"], quote(product)),
                        product)
            product_dependency_ids.append((dependency, product))

            build_file = uid("buildfile", "product", product)
            project.add("PBXBuildFile", build_file,
                        "{isa = PBXBuildFile; productRef = %s /* %s */; }" % (dependency, product),
                        "%s in Frameworks" % product)
            framework_build_files.append((build_file, product))

    app_frameworks_phase = uid("phase", "app", "frameworks")
    project.add("PBXFrameworksBuildPhase", app_frameworks_phase,
                phase_body("PBXFrameworksBuildPhase", framework_build_files), "Frameworks")

    test_sources_phase = uid("phase", "tests", "sources")
    project.add("PBXSourcesBuildPhase", test_sources_phase,
                phase_body("PBXSourcesBuildPhase",
                           [(project.build_files[(ref, "TestSources")], name)
                            for ref, name in test_children]),
                "Sources")

    test_frameworks_phase = uid("phase", "tests", "frameworks")
    project.add("PBXFrameworksBuildPhase", test_frameworks_phase,
                phase_body("PBXFrameworksBuildPhase", []), "Frameworks")

    # ---- Configurations ---------------------------------------------------
    common = [
        ("ALWAYS_SEARCH_USER_PATHS", "NO"),
        ("CLANG_ENABLE_MODULES", "YES"),
        ("CLANG_ENABLE_OBJC_ARC", "YES"),
        ("CLANG_WARN_DOCUMENTATION_COMMENTS", "YES"),
        ("COPY_PHASE_STRIP", "NO"),
        ("DEAD_CODE_STRIPPING", "YES"),
        ("ENABLE_STRICT_OBJC_MSGSEND", "YES"),
        ("GCC_NO_COMMON_BLOCKS", "YES"),
        ("MACOSX_DEPLOYMENT_TARGET", DEPLOYMENT_TARGET),
        ("SDKROOT", "macosx"),
        ("SWIFT_VERSION", SWIFT_VERSION),
        ("SWIFT_STRICT_CONCURRENCY", "minimal"),
        ("SWIFT_EMIT_LOC_STRINGS", "YES"),
        ("LOCALIZATION_PREFERS_STRING_CATALOGS", "NO"),
        ("CURRENT_PROJECT_VERSION", "1"),
        ("MARKETING_VERSION", "1.0"),
    ]
    debug_only = [
        ("DEBUG_INFORMATION_FORMAT", "dwarf"),
        ("ENABLE_TESTABILITY", "YES"),
        ("GCC_OPTIMIZATION_LEVEL", "0"),
        ("GCC_PREPROCESSOR_DEFINITIONS", ["DEBUG=1", "$(inherited)"]),
        ("MTL_ENABLE_DEBUG_INFO", "INCLUDE_SOURCE"),
        ("ONLY_ACTIVE_ARCH", "YES"),
        ("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "DEBUG"),
        ("SWIFT_OPTIMIZATION_LEVEL", "-Onone"),
    ]
    release_only = [
        ("DEBUG_INFORMATION_FORMAT", "dwarf-with-dsym"),
        ("ENABLE_NS_ASSERTIONS", "NO"),
        ("MTL_ENABLE_DEBUG_INFO", "NO"),
        ("SWIFT_COMPILATION_MODE", "wholemodule"),
        ("SWIFT_OPTIMIZATION_LEVEL", "-O"),
        ("VALIDATE_PRODUCT", "YES"),
    ]

    app_common = [
        ("ASSETCATALOG_COMPILER_APPICON_NAME", "AppIcon"),
        ("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME", "AccentColor"),
        ("CODE_SIGN_ENTITLEMENTS", "Support/%s.entitlements" % PROJECT_NAME),
        ("CODE_SIGN_STYLE", "Automatic"),
        ("COMBINE_HIDPI_IMAGES", "YES"),
        ("ENABLE_HARDENED_RUNTIME", "YES"),
        ("ENABLE_PREVIEWS", "YES"),
        ("GENERATE_INFOPLIST_FILE", "NO"),
        ("INFOPLIST_FILE", "Support/Info.plist"),
        ("LD_RUNPATH_SEARCH_PATHS", ["$(inherited)", "@executable_path/../Frameworks"]),
        ("PRODUCT_BUNDLE_IDENTIFIER", BUNDLE_ID),
        ("PRODUCT_NAME", "$(TARGET_NAME)"),
    ]
    test_common = [
        ("BUNDLE_LOADER", "$(TEST_HOST)"),
        ("CODE_SIGN_STYLE", "Automatic"),
        ("GENERATE_INFOPLIST_FILE", "YES"),
        ("PRODUCT_BUNDLE_IDENTIFIER", "%s.tests" % BUNDLE_ID),
        ("PRODUCT_NAME", "$(TARGET_NAME)"),
        ("TEST_HOST", "$(BUILT_PRODUCTS_DIR)/%s.app/Contents/MacOS/%s" % (PROJECT_NAME, PROJECT_NAME)),
    ]

    def configuration(name, settings, comment):
        identifier = uid("config", comment, name)
        project.add("XCBuildConfiguration", identifier,
                    "{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {\n%s\n\t\t\t};\n\t\t\tname = %s;\n\t\t}"
                    % (settings_block(settings), name), name)
        return identifier

    def configuration_list(comment, debug_uid, release_uid):
        identifier = uid("configlist", comment)
        project.add("XCConfigurationList", identifier,
                    "{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t%s /* Debug */,\n\t\t\t\t%s /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}"
                    % (debug_uid, release_uid),
                    "Build configuration list for %s" % comment)
        return identifier

    project_config_list = configuration_list(
        "PBXProject",
        configuration("Debug", common + debug_only, "project"),
        configuration("Release", common + release_only, "project"))

    app_config_list = configuration_list(
        "PBXNativeTarget \"%s\"" % PROJECT_NAME,
        configuration("Debug", app_common, "app"),
        configuration("Release", app_common, "app"))

    test_config_list = configuration_list(
        "PBXNativeTarget \"%sTests\"" % PROJECT_NAME,
        configuration("Debug", test_common, "tests"),
        configuration("Release", test_common, "tests"))

    # ---- Cibles ------------------------------------------------------------
    app_target = uid("target", "app")
    tests_target = uid("target", "tests")

    proxy_uid = uid("proxy", "tests")
    project.add("PBXContainerItemProxy", proxy_uid,
                "{\n\t\t\tisa = PBXContainerItemProxy;\n\t\t\tcontainerPortal = %s /* Project object */;\n\t\t\tproxyType = 1;\n\t\t\tremoteGlobalIDString = %s;\n\t\t\tremoteInfo = %s;\n\t\t}"
                % (uid("project"), app_target, PROJECT_NAME),
                "PBXContainerItemProxy")

    dependency_uid = uid("dependency", "tests")
    project.add("PBXTargetDependency", dependency_uid,
                "{\n\t\t\tisa = PBXTargetDependency;\n\t\t\ttarget = %s /* %s */;\n\t\t\ttargetProxy = %s /* PBXContainerItemProxy */;\n\t\t}"
                % (app_target, PROJECT_NAME, proxy_uid),
                "PBXTargetDependency")

    project.add("PBXNativeTarget", app_target,
                "{\n\t\t\tisa = PBXNativeTarget;\n\t\t\tbuildConfigurationList = %s;\n\t\t\tbuildPhases = (\n\t\t\t\t%s /* Sources */,\n\t\t\t\t%s /* Frameworks */,\n\t\t\t\t%s /* Resources */,\n\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n\t\t\t);\n\t\t\tname = %s;\n\t\t\tpackageProductDependencies = (\n%s\n\t\t\t);\n\t\t\tproductName = %s;\n\t\t\tproductReference = %s /* %s.app */;\n\t\t\tproductType = \"com.apple.product-type.application\";\n\t\t}"
                % (app_config_list, app_sources_phase, app_frameworks_phase,
                   app_resources_phase, PROJECT_NAME,
                   "\n".join("\t\t\t\t%s /* %s */," % item for item in product_dependency_ids),
                   PROJECT_NAME, app_product, PROJECT_NAME),
                PROJECT_NAME)

    project.add("PBXNativeTarget", tests_target,
                "{\n\t\t\tisa = PBXNativeTarget;\n\t\t\tbuildConfigurationList = %s;\n\t\t\tbuildPhases = (\n\t\t\t\t%s /* Sources */,\n\t\t\t\t%s /* Frameworks */,\n\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n\t\t\t\t%s /* PBXTargetDependency */,\n\t\t\t);\n\t\t\tname = %sTests;\n\t\t\tproductName = %sTests;\n\t\t\tproductReference = %s /* %sTests.xctest */;\n\t\t\tproductType = \"com.apple.product-type.bundle.unit-test\";\n\t\t}"
                % (test_config_list, test_sources_phase, test_frameworks_phase,
                   dependency_uid, PROJECT_NAME, PROJECT_NAME, tests_product, PROJECT_NAME),
                "%sTests" % PROJECT_NAME)

    project.add("PBXProject", uid("project"),
                "{\n\t\t\tisa = PBXProject;\n\t\t\tattributes = {\n\t\t\t\tBuildIndependentTargetsInParallel = 1;\n\t\t\t\tLastSwiftUpdateCheck = 1600;\n\t\t\t\tLastUpgradeCheck = 1600;\n\t\t\t\tTargetAttributes = {\n\t\t\t\t\t%s = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n\t\t\t\t\t};\n\t\t\t\t\t%s = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n\t\t\t\t\t\tTestTargetID = %s;\n\t\t\t\t\t};\n\t\t\t\t};\n\t\t\t};\n\t\t\tbuildConfigurationList = %s;\n\t\t\tcompatibilityVersion = \"Xcode 14.0\";\n\t\t\tdevelopmentRegion = fr;\n\t\t\thasScannedForEncodings = 0;\n\t\t\tknownRegions = (\n\t\t\t\tfr,\n\t\t\t\ten,\n\t\t\t\tes,\n\t\t\t\tBase,\n\t\t\t);\n\t\t\tmainGroup = %s;\n\t\t\tpackageReferences = (\n%s\n\t\t\t);\n\t\t\tproductRefGroup = %s /* Products */;\n\t\t\tprojectDirPath = \"\";\n\t\t\tprojectRoot = \"\";\n\t\t\ttargets = (\n\t\t\t\t%s /* %s */,\n\t\t\t\t%s /* %sTests */,\n\t\t\t);\n\t\t}"
                % (app_target, tests_target, app_target, project_config_list,
                   main_group_uid,
                   "\n".join("\t\t\t\t%s /* %s */," % item for item in package_reference_ids),
                   products_group_uid,
                   app_target, PROJECT_NAME, tests_target, PROJECT_NAME),
                "Project object")

    # ---- Écriture ----------------------------------------------------------
    bundle = ROOT / ("%s.xcodeproj" % PROJECT_NAME)
    if bundle.exists():
        shutil.rmtree(bundle)
    (bundle / "xcshareddata" / "xcschemes").mkdir(parents=True)
    (bundle / "project.pbxproj").write_text(project.render(), encoding="utf-8")
    (bundle / "project.xcworkspace").mkdir(parents=True, exist_ok=True)
    (bundle / "project.xcworkspace" / "contents.xcworkspacedata").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<Workspace version="1.0">\n'
        '   <FileRef location="self:">\n'
        '   </FileRef>\n'
        '</Workspace>\n', encoding="utf-8")

    (bundle / "xcshareddata" / "xcschemes" / ("%s.xcscheme" % PROJECT_NAME)).write_text(
        scheme_xml(app_target, tests_target), encoding="utf-8")

    print("Projet généré : %s" % bundle)
    print("  %d fichiers source, %d fichiers de test, %d langues"
          % (len(all_source_files), len(test_children), len(LANGUAGES)))


def group_body(children, path_=None, name=None):
    lines = ["{", "\t\t\tisa = PBXGroup;", "\t\t\tchildren = ("]
    for ref, label in children:
        lines.append("\t\t\t\t%s /* %s */," % (ref, label))
    lines.append("\t\t\t);")
    if name:
        lines.append("\t\t\tname = %s;" % quote(name))
    if path_:
        lines.append("\t\t\tpath = %s;" % quote(path_))
    lines.append("\t\t\tsourceTree = \"<group>\";")
    lines.append("\t\t}")
    return "\n".join(lines)


def phase_body(isa, entries):
    lines = ["{", "\t\t\tisa = %s;" % isa, "\t\t\tbuildActionMask = 2147483647;", "\t\t\tfiles = ("]
    for ref, label in entries:
        lines.append("\t\t\t\t%s /* %s */," % (ref, label))
    lines.append("\t\t\t);")
    lines.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    lines.append("\t\t}")
    return "\n".join(lines)


def scheme_xml(app_target, tests_target):
    return f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{app_target}" BuildableName = "{PROJECT_NAME}.app" BlueprintName = "{PROJECT_NAME}" ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference skipped = "NO">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{tests_target}" BuildableName = "{PROJECT_NAME}Tests.xctest" BlueprintName = "{PROJECT_NAME}Tests" ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{app_target}" BuildableName = "{PROJECT_NAME}.app" BlueprintName = "{PROJECT_NAME}" ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{app_target}" BuildableName = "{PROJECT_NAME}.app" BlueprintName = "{PROJECT_NAME}" ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
'''


if __name__ == "__main__":
    sys.exit(main())
