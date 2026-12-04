#!/usr/bin/env python3
"""
Deterministic Xcode project generator for ThingsbookIOS (`ios/ThingsbookIOS.xcodeproj`).
Zero external dependencies (no Homebrew/XcodeGen required).
Links the local `../macos` Swift Package (`ThingsbookCore`), shares `ThingsbookStore.swift`,
and bundles `Assets.xcassets` + `strings.json` for iPhone & iPad (iOS 17.0+).
"""

import hashlib
from pathlib import Path

IOS_DIR = Path(__file__).resolve().parents[1]
PROJ_DIR = IOS_DIR / "ThingsbookIOS.xcodeproj"
SCHEME_DIR = PROJ_DIR / "xcshareddata" / "xcschemes"


def pbx_id(tag: str) -> str:
    return hashlib.sha1(f"thingsbook.ios.{tag}".encode("utf-8")).hexdigest()[:24].upper()


def main() -> None:
    PROJ_DIR.mkdir(parents=True, exist_ok=True)
    SCHEME_DIR.mkdir(parents=True, exist_ok=True)

    swift_files = [
        ("ThingsbookIOSApp.swift", "Sources/ThingsbookIOS/ThingsbookIOSApp.swift"),
        ("IOSTheme.swift", "Sources/ThingsbookIOS/IOSTheme.swift"),
        ("IOSRootNavigationView.swift", "Sources/ThingsbookIOS/IOSRootNavigationView.swift"),
        ("IOSTaskRowView.swift", "Sources/ThingsbookIOS/IOSTaskRowView.swift"),
        ("IOSSmartListDetailView.swift", "Sources/ThingsbookIOS/IOSSmartListDetailView.swift"),
        ("IOSProjectDetailView.swift", "Sources/ThingsbookIOS/IOSProjectDetailView.swift"),
        ("IOSTaskDetailSheet.swift", "Sources/ThingsbookIOS/IOSTaskDetailSheet.swift"),
        ("IOSQuickCaptureSheet.swift", "Sources/ThingsbookIOS/IOSQuickCaptureSheet.swift"),
        ("IOSWorkspaceInspectorView.swift", "Sources/ThingsbookIOS/IOSWorkspaceInspectorView.swift"),
        ("IOSSettingsAndToolsSheets.swift", "Sources/ThingsbookIOS/IOSSettingsAndToolsSheets.swift"),
        ("ThingsbookStore.swift", "../macos/Sources/ThingsbookMac/State/ThingsbookStore.swift"),
    ]

    resource_files = [
        ("Assets.xcassets", "Resources/Assets.xcassets", "folder.assetcatalog"),
        ("strings.json", "../macos/Resources/Localization/strings.json", "text.json"),
    ]

    project_id = pbx_id("PBXProject")
    main_group_id = pbx_id("MainGroup")
    sources_group_id = pbx_id("SourcesGroup")
    resources_group_id = pbx_id("ResourcesGroup")
    products_group_id = pbx_id("ProductsGroup")

    app_product_ref_id = pbx_id("AppProductRef")
    info_plist_ref_id = pbx_id("InfoPlistRef")

    target_id = pbx_id("NativeTarget")
    sources_phase_id = pbx_id("SourcesBuildPhase")
    frameworks_phase_id = pbx_id("FrameworksBuildPhase")
    resources_phase_id = pbx_id("ResourcesBuildPhase")

    proj_cfg_list_id = pbx_id("ProjConfigList")
    proj_debug_cfg_id = pbx_id("ProjDebugConfig")
    proj_release_cfg_id = pbx_id("ProjReleaseConfig")

    tgt_cfg_list_id = pbx_id("TargetConfigList")
    tgt_debug_cfg_id = pbx_id("TargetDebugConfig")
    tgt_release_cfg_id = pbx_id("TargetReleaseConfig")

    local_pkg_ref_id = pbx_id("LocalPkgThingsbookCore")
    pkg_prod_dep_id = pbx_id("PkgProdDepThingsbookCore")
    pkg_build_file_id = pbx_id("PkgBuildFileThingsbookCore")

    build_file_entries = []
    file_ref_entries = []
    source_children = []
    resource_children = [f"{info_plist_ref_id} /* Info.plist */"]
    source_build_files = []
    resource_build_files = []

    file_ref_entries.append(
        f'\t\t{app_product_ref_id} /* Thingsbook.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Thingsbook.app; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )
    file_ref_entries.append(
        f'\t\t{info_plist_ref_id} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; name = Info.plist; path = Resources/Info.plist; sourceTree = "<group>"; }};'
    )

    for name, rel_path in swift_files:
        fref = pbx_id(f"FileRef:{name}")
        bfile = pbx_id(f"BuildFile:{name}")
        file_ref_entries.append(
            f'\t\t{fref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = "{name}"; path = "{rel_path}"; sourceTree = "<group>"; }};'
        )
        build_file_entries.append(
            f'\t\t{bfile} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fref} /* {name} */; }};'
        )
        source_children.append(f"{fref} /* {name} */")
        source_build_files.append(f"{bfile} /* {name} in Sources */")

    for name, rel_path, ftype in resource_files:
        fref = pbx_id(f"ResFileRef:{name}")
        bfile = pbx_id(f"ResBuildFile:{name}")
        file_ref_entries.append(
            f'\t\t{fref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = "{name}"; path = "{rel_path}"; sourceTree = "<group>"; }};'
        )
        build_file_entries.append(
            f'\t\t{bfile} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {fref} /* {name} */; }};'
        )
        resource_children.append(f"{fref} /* {name} */")
        resource_build_files.append(f"{bfile} /* {name} in Resources */")

    build_file_entries.append(
        f'\t\t{pkg_build_file_id} /* ThingsbookCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {pkg_prod_dep_id} /* ThingsbookCore */; }};'
    )

    src_children_str = ",\n\t\t\t\t".join(source_children)
    res_children_str = ",\n\t\t\t\t".join(resource_children)
    src_build_str = ",\n\t\t\t\t".join(source_build_files)
    res_build_str = ",\n\t\t\t\t".join(resource_build_files)
    build_files_block = "\n".join(build_file_entries)
    file_refs_block = "\n".join(file_ref_entries)

    pbxproj = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{build_files_block}
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
{file_refs_block}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{pkg_build_file_id} /* ThingsbookCore in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{main_group_id} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{sources_group_id} /* Sources */,
\t\t\t\t{resources_group_id} /* Resources */,
\t\t\t\t{products_group_id} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{sources_group_id} /* Sources */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{src_children_str},
\t\t\t);
\t\t\tname = Sources;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{resources_group_id} /* Resources */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{res_children_str},
\t\t\t);
\t\t\tname = Resources;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{products_group_id} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{app_product_ref_id} /* Thingsbook.app */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{target_id} /* ThingsbookIOS */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {tgt_cfg_list_id} /* Build configuration list for PBXNativeTarget "ThingsbookIOS" */;
\t\t\tbuildPhases = (
\t\t\t\t{sources_phase_id} /* Sources */,
\t\t\t\t{frameworks_phase_id} /* Frameworks */,
\t\t\t\t{resources_phase_id} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = ThingsbookIOS;
\t\t\tpackageProductDependencies = (
\t\t\t\t{pkg_prod_dep_id} /* ThingsbookCore */,
\t\t\t);
\t\t\tproductName = Thingsbook;
\t\t\tproductReference = {app_product_ref_id} /* Thingsbook.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject "ThingsbookIOS" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tde,
\t\t\t\tfr,
\t\t\t\tit,
\t\t\t\tes,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {main_group_id};
\t\t\tpackageReferences = (
\t\t\t\t{local_pkg_ref_id} /* XCLocalSwiftPackageReference "../macos" */,
\t\t\t);
\t\t\tproductRefGroup = {products_group_id} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{target_id} /* ThingsbookIOS */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{resources_phase_id} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{res_build_str},
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{src_build_str},
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
\t\t{proj_debug_cfg_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{proj_release_cfg_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-O";
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{tgt_debug_cfg_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 149;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = Resources/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 3.12.0;
\t\t\t\tOTHER_LDFLAGS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"-lsqlite3",
\t\t\t\t\t"-lz",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.thingsbook.ios;
\t\t\t\tPRODUCT_NAME = Thingsbook;
\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
\t\t\t\tSUPPORTS_MACCATALYST = NO;
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = NO;
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{tgt_release_cfg_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 149;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = Resources/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 3.12.0;
\t\t\t\tOTHER_LDFLAGS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"-lsqlite3",
\t\t\t\t\t"-lz",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.thingsbook.ios;
\t\t\t\tPRODUCT_NAME = Thingsbook;
\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
\t\t\t\tSUPPORTS_MACCATALYST = NO;
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = NO;
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{proj_cfg_list_id} /* Build configuration list for PBXProject "ThingsbookIOS" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{proj_debug_cfg_id} /* Debug */,
\t\t\t\t{proj_release_cfg_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{tgt_cfg_list_id} /* Build configuration list for PBXNativeTarget "ThingsbookIOS" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{tgt_debug_cfg_id} /* Debug */,
\t\t\t\t{tgt_release_cfg_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
\t\t{local_pkg_ref_id} /* XCLocalSwiftPackageReference "../macos" */ = {{
\t\t\tisa = XCLocalSwiftPackageReference;
\t\t\trelativePath = ../macos;
\t\t}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
\t\t{pkg_prod_dep_id} /* ThingsbookCore */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = {local_pkg_ref_id} /* XCLocalSwiftPackageReference "../macos" */;
\t\t\tproductName = ThingsbookCore;
\t\t}};
/* End XCSwiftPackageProductDependency section */

\t}};
\trootObject = {project_id} /* Project object */;
}}
"""

    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "Thingsbook.app"
               BlueprintName = "ThingsbookIOS"
               ReferencedContainer = "container:ThingsbookIOS.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableReference
         BuildableIdentifier = "primary"
         BlueprintIdentifier = "{target_id}"
         BuildableName = "Thingsbook.app"
         BlueprintName = "ThingsbookIOS"
         ReferencedContainer = "container:ThingsbookIOS.xcodeproj">
      </BuildableReference>
   </LaunchAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""

    (PROJ_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")
    (SCHEME_DIR / "ThingsbookIOS.xcscheme").write_text(scheme_xml, encoding="utf-8")
    print(f"✅ Generated {PROJ_DIR / 'project.pbxproj'} and scheme ThingsbookIOS.")


if __name__ == "__main__":
    main()
