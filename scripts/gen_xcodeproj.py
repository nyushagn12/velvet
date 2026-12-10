#!/usr/bin/env python3
"""Generate Velvet.xcodeproj (pbxproj + shared scheme) from the source tree.

Theos stays the packaging system for the .deb; this project exists so the same
sources can be built for the iOS Simulator (Revyl) with xcodebuild.

Usage: python3 scripts/gen_xcodeproj.py
"""

from __future__ import annotations

import hashlib
import os
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_NAME = "Velvet"
BUNDLE_ID = "com.hxrizxn.velvet"
DEPLOYMENT_TARGET = "16.0"
MARKETING_VERSION = "0.1.0"
PROJECT_DIR = ROOT / f"{APP_NAME}.xcodeproj"

SOURCE_ROOT = ROOT / "Velvet"
RESOURCES_DIR = ROOT / "Resources"
RESOURCE_FILES = ["catalog.json", "AppIcon60x60@2x.png", "AppIcon60x60@3x.png"]

FRAMEWORKS = [
    "UIKit.framework",
    "Foundation.framework",
    "CoreGraphics.framework",
    "QuartzCore.framework",
    "UniformTypeIdentifiers.framework",
]

GROUP_ORDER = ["App", "Core", "Engines", "UI"]


def uid(key: str) -> str:
    return hashlib.md5(key.encode("utf-8")).hexdigest()[:24].upper()


def quote(value: str) -> str:
    if value == "":
        return '""'
    safe = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_$./-")
    if all(ch in safe for ch in value) and not value.startswith("$"):
        return value
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def settings_block(settings: dict[str, object], indent: str = "\t\t\t\t") -> str:
    lines = []
    for key in settings:
        value = settings[key]
        if isinstance(value, (list, tuple)):
            rendered = "(" + ", ".join(quote(str(v)) for v in value) + ")"
        elif isinstance(value, bool):
            rendered = "YES" if value else "NO"
        else:
            rendered = quote(str(value))
        lines.append(f"{indent}{key} = {rendered};")
    return "\n".join(lines)


def collect_sources() -> list[Path]:
    return sorted(p for p in SOURCE_ROOT.rglob("*.m"))


def collect_headers() -> list[Path]:
    return sorted(p for p in SOURCE_ROOT.rglob("*.h"))


def main() -> None:
    sources = collect_sources()
    headers = collect_headers()
    if not sources:
        raise SystemExit("No .m files found under Velvet/")

    resources = [RESOURCES_DIR / name for name in RESOURCE_FILES if (RESOURCES_DIR / name).exists()]
    info_plist = RESOURCES_DIR / "Info.plist"
    if not info_plist.exists():
        raise SystemExit("Resources/Info.plist is missing")

    objects: list[str] = []

    def add(text: str) -> None:
        objects.append(text)

    # Groups: root group, per-directory groups, Resources, Products.
    dirs = sorted({p.parent.relative_to(SOURCE_ROOT) for p in sources + headers},
                  key=lambda d: (len(d.parts), str(d)))

    group_ids: dict[str, str] = {}
    for directory in dirs:
        rel = "" if str(directory) == "." else str(directory)
        group_ids[rel] = uid(f"group:{rel}")
    group_ids["__resources__"] = uid("group:Resources")
    group_ids["__products__"] = uid("group:Products")
    group_ids["__main__"] = uid("group:main")

    file_refs: dict[str, str] = {}
    build_files: dict[str, str] = {}

    for path in sources + headers:
        rel = str(path.relative_to(ROOT))
        file_refs[rel] = uid(f"fileref:{rel}")
    for path in resources:
        rel = str(path.relative_to(ROOT))
        file_refs[rel] = uid(f"fileref:{rel}")
    file_refs["__info__"] = uid("fileref:Info.plist")
    file_refs["__product__"] = uid("fileref:Velvet.app")

    for path in sources:
        rel = str(path.relative_to(ROOT))
        build_files[rel] = uid(f"buildfile:{rel}")
    for path in resources:
        rel = str(path.relative_to(ROOT))
        build_files[rel] = uid(f"buildfile:{rel}")

    framework_refs = {}
    framework_builds = {}
    for framework in FRAMEWORKS:
        framework_refs[framework] = uid(f"framework:{framework}")
        framework_builds[framework] = uid(f"framework-build:{framework}")

    target_id = uid("target")
    project_id = uid("project")
    sources_phase = uid("phase:sources")
    frameworks_phase = uid("phase:frameworks")
    resources_phase = uid("phase:resources")
    project_config_list = uid("configlist:project")
    target_config_list = uid("configlist:target")
    project_debug = uid("config:project:debug")
    project_release = uid("config:project:release")
    target_debug = uid("config:target:debug")
    target_release = uid("config:target:release")

    # PBXBuildFile
    add("/* Begin PBXBuildFile section */")
    for rel, identifier in build_files.items():
        name = Path(rel).name
        add(f"\t\t{identifier} /* {name} in Sources */ = {{isa = PBXBuildFile; "
            f"fileRef = {file_refs[rel]} /* {name} */; }};")
    for framework, identifier in framework_builds.items():
        add(f"\t\t{identifier} /* {framework} in Frameworks */ = {{isa = PBXBuildFile; "
            f"fileRef = {framework_refs[framework]} /* {framework} */; }};")
    add("/* End PBXBuildFile section */")

    # PBXFileReference
    add("/* Begin PBXFileReference section */")
    for path in sources + headers + resources:
        rel = str(path.relative_to(ROOT))
        name = path.name
        add(f"\t\t{file_refs[rel]} /* {name} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = {'sourcecode.c.objc' if path.suffix == '.m' else ('sourcecode.c.h' if path.suffix == '.h' else 'text.json')}; "
            f"path = {quote(name)}; sourceTree = \"<group>\"; }};")
    add(f"\t\t{file_refs['__info__']} /* Info.plist */ = {{isa = PBXFileReference; "
        f"lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\"; }};")
    add(f"\t\t{file_refs['__product__']} /* Velvet.app */ = {{isa = PBXFileReference; "
        f"explicitFileType = wrapper.application; includeInIndex = 0; path = Velvet.app; "
        f"sourceTree = BUILT_PRODUCTS_DIR; }};")
    for framework, identifier in framework_refs.items():
        add(f"\t\t{identifier} /* {framework} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = wrapper.framework; name = {framework}; "
            f"path = System/Library/Frameworks/{framework}; sourceTree = SDKROOT; }};")
    add("/* End PBXFileReference section */")

    # PBXFrameworksBuildPhase
    add("/* Begin PBXFrameworksBuildPhase section */")
    add(f"\t\t{frameworks_phase} /* Frameworks */ = {{isa = PBXFrameworksBuildPhase; "
        f"buildActionMask = 2147483647; files = (")
    for framework, identifier in framework_builds.items():
        add(f"\t\t\t{identifier} /* {framework} in Frameworks */,")
    add("\t\t); runOnlyForDeploymentPostprocessing = 0; };")
    add("/* End PBXFrameworksBuildPhase section */")

    # PBXGroup
    add("/* Begin PBXGroup section */")
    # main group
    add(f"\t\t{group_ids['__main__']} = {{isa = PBXGroup; children = (")
    add(f"\t\t\t{group_ids['']} /* Velvet */,")
    add(f"\t\t\t{group_ids['__resources__']} /* Resources */,")
    add(f"\t\t\t{group_ids['__products__']} /* Products */,")
    add("\t\t); sourceTree = \"<group>\"; };")

    # Source groups (bottom-up so children exist in text order is irrelevant)
    for directory in dirs:
        rel = "" if str(directory) == "." else str(directory)
        group_name = APP_NAME if rel == "" else Path(rel).name
        children: list[tuple[str, Path]] = []
        for path in sources + headers:
            if path.parent.relative_to(SOURCE_ROOT) == directory:
                children.append(("file", path))
        for child_dir in dirs:
            if str(child_dir) == ".":
                continue
            if child_dir != directory and child_dir.parent == directory:
                children.append(("dir", child_dir))
        add(f"\t\t{group_ids[rel]} /* {group_name} */ = {{isa = PBXGroup; children = (")
        for kind, child in children:
            if kind == "file":
                add(f"\t\t\t{file_refs[str(child.relative_to(ROOT))]} /* {child.name} */,")
            else:
                child_rel = str(child)
                add(f"\t\t\t{group_ids[child_rel]} /* {Path(child_rel).name} */,")
        add(f"\t\t); path = {quote(group_name) if rel else quote(APP_NAME)}; "
            f"sourceTree = \"<group>\"; }};")

    # Resources group
    add(f"\t\t{group_ids['__resources__']} /* Resources */ = {{isa = PBXGroup; children = (")
    for path in resources:
        add(f"\t\t\t{file_refs[str(path.relative_to(ROOT))]} /* {path.name} */,")
    add(f"\t\t\t{file_refs['__info__']} /* Info.plist */,")
    add("\t\t); path = Resources; sourceTree = \"<group>\"; };")

    # Products group
    add(f"\t\t{group_ids['__products__']} /* Products */ = {{isa = PBXGroup; children = (")
    add(f"\t\t\t{file_refs['__product__']} /* Velvet.app */,")
    add("\t\t); name = Products; sourceTree = \"<group>\"; };")
    add("/* End PBXGroup section */")

    # Native target
    add("/* Begin PBXNativeTarget section */")
    add(f"\t\t{target_id} /* Velvet */ = {{isa = PBXNativeTarget; "
        f"buildConfigurationList = {target_config_list} /* Build configuration list for PBXNativeTarget \"Velvet\" */; "
        f"buildPhases = ({sources_phase} /* Sources */, {frameworks_phase} /* Frameworks */, "
        f"{resources_phase} /* Resources */); buildRules = (); dependencies = (); "
        f"name = Velvet; productName = Velvet; productReference = {file_refs['__product__']} /* Velvet.app */; "
        f"productType = \"com.apple.product-type.application\"; }};")
    add("/* End PBXNativeTarget section */")

    # Project
    add("/* Begin PBXProject section */")
    add(f"\t\t{project_id} /* Project object */ = {{isa = PBXProject; attributes = {{")
    add("\t\t\tBuildIndependentTargetsInParallel = 1;")
    add("\t\t\tLastUpgradeCheck = 1600;")
    add(f"\t\t\tTargetAttributes = {{{target_id} = {{CreatedOnToolsVersion = 16.0; }}; }};")
    add("\t\t};")
    add(f"\t\t\tbuildConfigurationList = {project_config_list};")
    add("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
    add("\t\t\tdevelopmentRegion = en;")
    add("\t\t\thasScannedForEncodings = 0;")
    add("\t\t\tknownRegions = (en, Base);")
    add(f"\t\t\tmainGroup = {group_ids['__main__']};")
    add(f"\t\t\tproductRefGroup = {group_ids['__products__']};")
    add("\t\t\tprojectDirPath = \"\";")
    add("\t\t\tprojectRoot = \"\";")
    add(f"\t\t\ttargets = ({target_id} /* Velvet */);")
    add("\t\t};")
    add("/* End PBXProject section */")

    # Resources phase
    add("/* Begin PBXResourcesBuildPhase section */")
    add(f"\t\t{resources_phase} /* Resources */ = {{isa = PBXResourcesBuildPhase; "
        f"buildActionMask = 2147483647; files = (")
    for path in resources:
        rel = str(path.relative_to(ROOT))
        add(f"\t\t\t{build_files[rel]} /* {path.name} in Resources */,")
    add("\t\t); runOnlyForDeploymentPostprocessing = 0; };")
    add("/* End PBXResourcesBuildPhase section */")

    # Sources phase
    add("/* Begin PBXSourcesBuildPhase section */")
    add(f"\t\t{sources_phase} /* Sources */ = {{isa = PBXSourcesBuildPhase; "
        f"buildActionMask = 2147483647; files = (")
    for path in sources:
        rel = str(path.relative_to(ROOT))
        add(f"\t\t\t{build_files[rel]} /* {path.name} in Sources */,")
    add("\t\t); runOnlyForDeploymentPostprocessing = 0; };")
    add("/* End PBXSourcesBuildPhase section */")

    # Build configurations
    project_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ANALYZER_NONNULL": "YES",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CLANG_WARN_BOOL_CONVERSION": "YES",
        "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
        "CLANG_WARN_EMPTY_BODY": "YES",
        "CLANG_WARN_ENUM_CONVERSION": "YES",
        "CLANG_WARN_INFINITE_RECURSION": "YES",
        "CLANG_WARN_INT_CONVERSION": "YES",
        "CLANG_WARN_OBJC_LITERAL_CONVERSION": "YES",
        "CLANG_WARN_UNREACHABLE_CODE": "YES",
        "COPY_PHASE_STRIP": "NO",
        "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "GCC_C_LANGUAGE_STANDARD": "gnu17",
        "GCC_NO_COMMON_BLOCKS": "YES",
        "GCC_WARN_64_TO_32_BIT_CONVERSION": "YES",
        "GCC_WARN_ABOUT_RETURN_TYPE": "YES",
        "GCC_WARN_UNDECLARED_SELECTOR": "YES",
        "GCC_WARN_UNINITIALIZED_AUTOS": "YES",
        "GCC_WARN_UNUSED_FUNCTION": "YES",
        "GCC_WARN_UNUSED_VARIABLE": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
        "SDKROOT": "iphoneos",
    }
    project_debug_settings = dict(project_common)
    project_debug_settings.update({
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "GCC_DYNAMIC_NO_PIC": "NO",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
        "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
        "ONLY_ACTIVE_ARCH": "YES",
    })
    project_release_settings = dict(project_common)
    project_release_settings.update({
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": "NO",
        "MTL_ENABLE_DEBUG_INFO": "NO",
        "VALIDATE_PRODUCT": "YES",
    })

    target_common = {
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "1",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "Resources/Info.plist",
        "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
        "MARKETING_VERSION": MARKETING_VERSION,
        "OTHER_LDFLAGS": ["-lz"],
        "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "SUPPORTS_MACCATALYST": "NO",
        "TARGETED_DEVICE_FAMILY": "1",
    }

    add("/* Begin XCBuildConfiguration section */")
    add(f"\t\t{project_debug} /* Debug */ = {{isa = XCBuildConfiguration; "
        f"buildSettings = {{")
    add(settings_block(project_debug_settings))
    add("\t\t\t}; name = Debug; };")
    add(f"\t\t{project_release} /* Release */ = {{isa = XCBuildConfiguration; "
        f"buildSettings = {{")
    add(settings_block(project_release_settings))
    add("\t\t\t}; name = Release; };")
    add(f"\t\t{target_debug} /* Debug */ = {{isa = XCBuildConfiguration; buildSettings = {{")
    add(settings_block(target_common))
    add("\t\t\t}; name = Debug; };")
    add(f"\t\t{target_release} /* Release */ = {{isa = XCBuildConfiguration; buildSettings = {{")
    add(settings_block(target_common))
    add("\t\t\t}; name = Release; };")
    add("/* End XCBuildConfiguration section */")

    # Configuration lists
    add("/* Begin XCConfigurationList section */")
    add(f"\t\t{project_config_list} /* Build configuration list for PBXProject \"Velvet\" */ = "
        f"{{isa = XCConfigurationList; buildConfigurations = ("
        f"{project_debug} /* Debug */, {project_release} /* Release */); "
        f"defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }};")
    add(f"\t\t{target_config_list} /* Build configuration list for PBXNativeTarget \"Velvet\" */ = "
        f"{{isa = XCConfigurationList; buildConfigurations = ("
        f"{target_debug} /* Debug */, {target_release} /* Release */); "
        f"defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }};")
    add("/* End XCConfigurationList section */")

    pbxproj = "// !$*UTF8*$!\n{\n"
    pbxproj += "\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n"
    pbxproj += "\n".join(objects)
    pbxproj += f"\n\t}};\n\trootObject = {project_id} /* Project object */;\n}}\n"

    if PROJECT_DIR.exists():
        shutil.rmtree(PROJECT_DIR)
    (PROJECT_DIR / "xcshareddata" / "xcschemes").mkdir(parents=True)
    (PROJECT_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

    scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
   <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="Velvet.app" BlueprintName="Velvet" ReferencedContainer="container:Velvet.xcodeproj"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="Velvet.app" BlueprintName="Velvet" ReferencedContainer="container:Velvet.xcodeproj"/>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="Velvet.app" BlueprintName="Velvet" ReferencedContainer="container:Velvet.xcodeproj"/>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration="Debug"/>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
"""
    scheme_path = PROJECT_DIR / "xcshareddata" / "xcschemes" / "Velvet.xcscheme"
    scheme_path.write_text(scheme, encoding="utf-8")

    workspace = PROJECT_DIR / "project.xcworkspace"
    workspace.mkdir()
    (workspace / "contents.xcworkspacedata").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<Workspace version = "1.0">\n'
        '   <FileRef location = "self:">\n'
        '   </FileRef>\n'
        '</Workspace>\n',
        encoding="utf-8",
    )

    print(f"Generated {PROJECT_DIR.relative_to(ROOT)}")
    print(f"  sources: {len(sources)}  headers: {len(headers)}  resources: {len(resources)}")


if __name__ == "__main__":
    main()
