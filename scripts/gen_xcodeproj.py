#!/usr/bin/env python3
"""Generate the Xcode projects used for cloud simulator verification.

  Velvet.xcodeproj        the app itself (Theos still builds the .deb)
  VelvetSelfTest.xcodeproj  pipeline harness: real Core + Engines sources,
                             loopback HTTP, ZIP fixtures, engine prepare tests

Theos remains the packaging system for the jailbreak build; these projects only
exist so the same sources can be compiled for the iOS Simulator (Revyl).

Usage:
  python3 scripts/gen_xcodeproj.py            # both projects
  python3 scripts/gen_xcodeproj.py --velvet
  python3 scripts/gen_xcodeproj.py --selftest
"""

from __future__ import annotations

import hashlib
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEPLOYMENT_TARGET = "16.0"
MARKETING_VERSION = "0.1.0"

FRAMEWORKS = [
    "UIKit.framework",
    "Foundation.framework",
    "CoreGraphics.framework",
    "QuartzCore.framework",
    "UniformTypeIdentifiers.framework",
]

CONFIGS = {
    "velvet": {
        "app_name": "Velvet",
        "product": "Velvet",
        "bundle_id": "com.hxrizxn.velvet",
        "source_roots": ["Velvet"],
        "resources": [
            "Resources/catalog.json",
            "Resources/AppIcon60x60@2x.png",
            "Resources/AppIcon60x60@3x.png",
        ],
        "info_plist": "Resources/Info.plist",
        "defines": [],
        "frameworks": FRAMEWORKS,
    },
    "selftest": {
        "app_name": "VelvetSelfTest",
        "product": "VelvetSelfTest",
        "bundle_id": "com.hxrizxn.velvet.selftest",
        "source_roots": ["Velvet/Core", "Velvet/Engines", "SelfTest"],
        "resources": [
            "SelfTest/Resources/fixtures.json",
            "SelfTest/Resources/sample.zip",
            "SelfTest/Resources/evil.zip",
            "SelfTest/Resources/stream.bin",
        ],
        "info_plist": "SelfTest/Resources/Info.plist",
        "defines": ["VLV_REAL_TRANSPORT=1"],
        "frameworks": FRAMEWORKS,
    },
}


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
    for key, value in settings.items():
        if isinstance(value, (list, tuple)):
            rendered = "(" + ", ".join(quote(str(item)) for item in value) + ")"
        elif isinstance(value, bool):
            rendered = "YES" if value else "NO"
        else:
            rendered = quote(str(value))
        lines.append(f"{indent}{key} = {rendered};")
    return "\n".join(lines)


def collect(config: dict) -> tuple[list[Path], list[Path], list[Path], Path]:
    sources: list[Path] = []
    headers: list[Path] = []
    for root in config["source_roots"]:
        base = ROOT / root
        sources.extend(sorted(base.rglob("*.m")))
        headers.extend(sorted(base.rglob("*.h")))
    resources = [ROOT / item for item in config["resources"] if (ROOT / item).exists()]
    info_plist = ROOT / config["info_plist"]
    if not sources:
        raise SystemExit(f"No sources found for {config['app_name']}")
    if not info_plist.exists():
        raise SystemExit(f"{config['info_plist']} is missing")
    return sources, headers, resources, info_plist


def file_type(path: Path) -> str:
    suffix = path.suffix.lower()
    return {
        ".m": "sourcecode.c.objc",
        ".h": "sourcecode.c.h",
        ".plist": "text.plist.xml",
        ".png": "image.png",
        ".zip": "archive.zip",
        ".bin": "file",
        ".json": "text.json",
    }.get(suffix, "file")


def generate(key: str) -> None:
    config = CONFIGS[key]
    app_name = config["app_name"]
    project_dir = ROOT / f"{app_name}.xcodeproj"
    sources, headers, resources, info_plist = collect(config)

    all_files = sources + headers + resources + [info_plist]
    # De-duplicate while keeping order.
    seen = set()
    files: list[Path] = []
    for path in all_files:
        if path in seen:
            continue
        seen.add(path)
        files.append(path)

    file_refs = {str(path): uid(f"fileref:{path.relative_to(ROOT)}") for path in files}
    build_files = {str(path): uid(f"buildfile:{path.relative_to(ROOT)}") for path in sources}
    resource_build_files = {
        str(path): uid(f"resource:{path.relative_to(ROOT)}") for path in resources
    }

    parents = {path.parent.relative_to(ROOT) for path in files}
    # Include every ancestor so nested groups hang off a group that is itself
    # attached to the main group (source roots can be more than one level deep).
    dirs = set(parents)
    for directory in parents:
        parent = directory.parent
        while parent != Path("."):
            dirs.add(parent)
            parent = parent.parent
    dirs = sorted(dirs, key=lambda item: (len(item.parts), str(item)))
    group_ids = {str(directory): uid(f"group:{directory}") for directory in dirs}
    main_group = uid(f"group:main:{key}")
    products_group = uid(f"group:products:{key}")
    product_ref = uid(f"fileref:product:{key}")

    framework_refs = {name: uid(f"framework:{name}") for name in config["frameworks"]}
    framework_builds = {name: uid(f"framework-build:{name}") for name in config["frameworks"]}

    target_id = uid(f"target:{key}")
    project_id = uid(f"project:{key}")
    sources_phase = uid(f"phase:sources:{key}")
    frameworks_phase = uid(f"phase:frameworks:{key}")
    resources_phase = uid(f"phase:resources:{key}")
    project_config_list = uid(f"configlist:project:{key}")
    target_config_list = uid(f"configlist:target:{key}")
    project_debug = uid(f"config:project:debug:{key}")
    project_release = uid(f"config:project:release:{key}")
    target_debug = uid(f"config:target:debug:{key}")
    target_release = uid(f"config:target:release:{key}")

    objects: list[str] = []

    def add(text: str) -> None:
        objects.append(text)

    def rel(path: Path) -> str:
        return str(path.relative_to(ROOT))

    # PBXBuildFile
    add("/* Begin PBXBuildFile section */")
    for path in sources:
        add(f"\t\t{build_files[str(path)]} /* {path.name} in Sources */ = {{isa = PBXBuildFile; "
            f"fileRef = {file_refs[str(path)]} /* {path.name} */; }};")
    for path in resources:
        add(f"\t\t{resource_build_files[str(path)]} /* {path.name} in Resources */ = "
            f"{{isa = PBXBuildFile; fileRef = {file_refs[str(path)]} /* {path.name} */; }};")
    for name, identifier in framework_builds.items():
        add(f"\t\t{identifier} /* {name} in Frameworks */ = {{isa = PBXBuildFile; "
            f"fileRef = {framework_refs[name]} /* {name} */; }};")
    add("/* End PBXBuildFile section */")

    # PBXFileReference
    add("/* Begin PBXFileReference section */")
    for path in files:
        add(f"\t\t{file_refs[str(path)]} /* {path.name} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = {file_type(path)}; path = {quote(path.name)}; "
            f"sourceTree = \"<group>\"; }};")
    add(f"\t\t{product_ref} /* {config['product']}.app */ = {{isa = PBXFileReference; "
        f"explicitFileType = wrapper.application; includeInIndex = 0; "
        f"path = {config['product']}.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
    for name, identifier in framework_refs.items():
        add(f"\t\t{identifier} /* {name} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = wrapper.framework; name = {name}; "
            f"path = System/Library/Frameworks/{name}; sourceTree = SDKROOT; }};")
    add("/* End PBXFileReference section */")

    # PBXFrameworksBuildPhase
    add("/* Begin PBXFrameworksBuildPhase section */")
    add(f"\t\t{frameworks_phase} /* Frameworks */ = {{isa = PBXFrameworksBuildPhase; "
        f"buildActionMask = 2147483647; files = (")
    for name, identifier in framework_builds.items():
        add(f"\t\t\t{identifier} /* {name} in Frameworks */,")
    add("\t\t); runOnlyForDeploymentPostprocessing = 0; };")
    add("/* End PBXFrameworksBuildPhase section */")

    # PBXGroup
    add("/* Begin PBXGroup section */")
    add(f"\t\t{main_group} = {{isa = PBXGroup; children = (")
    top_level = [directory for directory in dirs if len(directory.parts) == 1]
    for directory in top_level:
        add(f"\t\t\t{group_ids[str(directory)]} /* {directory.name} */,")
    add(f"\t\t\t{products_group} /* Products */,")
    add("\t\t); sourceTree = \"<group>\"; };")

    for directory in dirs:
        children: list[str] = []
        for path in files:
            if path.parent.relative_to(ROOT) == directory:
                children.append(f"\t\t\t{file_refs[str(path)]} /* {path.name} */,")
        for child in dirs:
            if len(child.parts) == len(directory.parts) + 1 and child.parent == directory:
                children.append(f"\t\t\t{group_ids[str(child)]} /* {child.name} */,")
        add(f"\t\t{group_ids[str(directory)]} /* {directory.name} */ = {{isa = PBXGroup; "
            f"children = (")
        objects.extend(children)
        add(f"\t\t); path = {quote(directory.name)}; sourceTree = \"<group>\"; }};")

    add(f"\t\t{products_group} /* Products */ = {{isa = PBXGroup; children = (")
    add(f"\t\t\t{product_ref} /* {config['product']}.app */,")
    add("\t\t); name = Products; sourceTree = \"<group>\"; };")
    add("/* End PBXGroup section */")

    # PBXNativeTarget
    add("/* Begin PBXNativeTarget section */")
    add(f"\t\t{target_id} /* {app_name} */ = {{isa = PBXNativeTarget; "
        f"buildConfigurationList = {target_config_list}; "
        f"buildPhases = ({sources_phase} /* Sources */, {frameworks_phase} /* Frameworks */, "
        f"{resources_phase} /* Resources */); buildRules = (); dependencies = (); "
        f"name = {app_name}; productName = {app_name}; productReference = {product_ref}; "
        f"productType = \"com.apple.product-type.application\"; }};")
    add("/* End PBXNativeTarget section */")

    # PBXProject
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
    add(f"\t\t\tmainGroup = {main_group};")
    add(f"\t\t\tproductRefGroup = {products_group};")
    add("\t\t\tprojectDirPath = \"\";")
    add("\t\t\tprojectRoot = \"\";")
    add(f"\t\t\ttargets = ({target_id} /* {app_name} */);")
    add("\t\t};")
    add("/* End PBXProject section */")

    # Resources phase
    add("/* Begin PBXResourcesBuildPhase section */")
    add(f"\t\t{resources_phase} /* Resources */ = {{isa = PBXResourcesBuildPhase; "
        f"buildActionMask = 2147483647; files = (")
    for path in resources:
        add(f"\t\t\t{resource_build_files[str(path)]} /* {path.name} in Resources */,")
    add("\t\t); runOnlyForDeploymentPostprocessing = 0; };")
    add("/* End PBXResourcesBuildPhase section */")

    # Sources phase
    add("/* Begin PBXSourcesBuildPhase section */")
    add(f"\t\t{sources_phase} /* Sources */ = {{isa = PBXSourcesBuildPhase; "
        f"buildActionMask = 2147483647; files = (")
    for path in sources:
        add(f"\t\t\t{build_files[str(path)]} /* {path.name} in Sources */,")
    add("\t\t); runOnlyForDeploymentPostprocessing = 0; };")
    add("/* End PBXSourcesBuildPhase section */")

    project_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ANALYZER_NONNULL": "YES",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CLANG_WARN_BOOL_CONVERSION": "YES",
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
        "GCC_WARN_ABOUT_RETURN_TYPE": "YES",
        "GCC_WARN_UNDECLARED_SELECTOR": "YES",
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
        "ONLY_ACTIVE_ARCH": "YES",
    })
    project_release_settings = dict(project_common)
    project_release_settings.update({
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": "NO",
        "VALIDATE_PRODUCT": "YES",
    })

    target_common = {
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "1",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": rel(info_plist),
        "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
        "MARKETING_VERSION": MARKETING_VERSION,
        "OTHER_LDFLAGS": ["-lz"],
        "PRODUCT_BUNDLE_IDENTIFIER": config["bundle_id"],
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "SUPPORTS_MACCATALYST": "NO",
        "TARGETED_DEVICE_FAMILY": "1",
    }
    if config["defines"]:
        target_common["GCC_PREPROCESSOR_DEFINITIONS"] = config["defines"] + ["$(inherited)"]

    add("/* Begin XCBuildConfiguration section */")
    add(f"\t\t{project_debug} /* Debug */ = {{isa = XCBuildConfiguration; buildSettings = {{")
    add(settings_block(project_debug_settings))
    add("\t\t\t}; name = Debug; };")
    add(f"\t\t{project_release} /* Release */ = {{isa = XCBuildConfiguration; buildSettings = {{")
    add(settings_block(project_release_settings))
    add("\t\t\t}; name = Release; };")
    add(f"\t\t{target_debug} /* Debug */ = {{isa = XCBuildConfiguration; buildSettings = {{")
    add(settings_block(target_common))
    add("\t\t\t}; name = Debug; };")
    add(f"\t\t{target_release} /* Release */ = {{isa = XCBuildConfiguration; buildSettings = {{")
    add(settings_block(target_common))
    add("\t\t\t}; name = Release; };")
    add("/* End XCBuildConfiguration section */")

    add("/* Begin XCConfigurationList section */")
    add(f"\t\t{project_config_list} /* Build configuration list for PBXProject \"{app_name}\" */ = "
        f"{{isa = XCConfigurationList; buildConfigurations = ("
        f"{project_debug} /* Debug */, {project_release} /* Release */); "
        f"defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }};")
    add(f"\t\t{target_config_list} /* Build configuration list for PBXNativeTarget \"{app_name}\" */ = "
        f"{{isa = XCConfigurationList; buildConfigurations = ("
        f"{target_debug} /* Debug */, {target_release} /* Release */); "
        f"defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }};")
    add("/* End XCConfigurationList section */")

    pbxproj = "// !$*UTF8*$!\n{\n"
    pbxproj += "\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n"
    pbxproj += "\n".join(objects)
    pbxproj += f"\n\t}};\n\trootObject = {project_id} /* Project object */;\n}}\n"

    if project_dir.exists():
        shutil.rmtree(project_dir)
    (project_dir / "xcshareddata" / "xcschemes").mkdir(parents=True)
    (project_dir / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

    scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
   <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="{config['product']}.app" BlueprintName="{app_name}" ReferencedContainer="container:{app_name}.xcodeproj"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="{config['product']}.app" BlueprintName="{app_name}" ReferencedContainer="container:{app_name}.xcodeproj"/>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="{config['product']}.app" BlueprintName="{app_name}" ReferencedContainer="container:{app_name}.xcodeproj"/>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration="Debug"/>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
"""
    (project_dir / "xcshareddata" / "xcschemes" / f"{app_name}.xcscheme").write_text(
        scheme, encoding="utf-8")

    workspace = project_dir / "project.xcworkspace"
    workspace.mkdir()
    (workspace / "contents.xcworkspacedata").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<Workspace version = "1.0">\n'
        '   <FileRef location = "self:">\n'
        '   </FileRef>\n'
        '</Workspace>\n',
        encoding="utf-8",
    )

    print(f"Generated {project_dir.name}: {len(sources)} sources, {len(headers)} headers, "
          f"{len(resources)} resources")


def main(argv: list[str]) -> None:
    wanted = [key for key in CONFIGS if f"--{key}" in argv]
    if not wanted:
        wanted = list(CONFIGS)
    for key in wanted:
        generate(key)


if __name__ == "__main__":
    main(sys.argv[1:])
