#!/usr/bin/env python3
"""Emit a deterministic Xcode iPhone application project. No Ruby gems or CLI installs."""
import argparse, hashlib
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent
P = ROOT / "Papergrade.xcodeproj"
def ident(key): return hashlib.sha1(("papergrade-ios-v1:" + key).encode()).hexdigest()[:24].upper()
def q(value): return '"' + str(value).replace('\\', '\\\\').replace('"', '\\"') + '"'
def ref(k): return ident(k)
def refs(values): return "( " + ", ".join(ref(v) for v in values) + ("," if values else "") + " )"
def assigns(d): return "{ " + " ".join(k + " = " + str(v) + ";" for k,v in d.items()) + " }"

def generate():
    obj = {}
    def add(id, kind, **kw): obj[ref(id)] = assigns(dict(isa=kind, **kw))
    files = sorted(p.name for p in (ROOT / "Papergrade").glob("*.swift"))
    resources = ["Assets.xcassets", "PrivacyInfo.xcprivacy"]
    for f in files + resources + ["Info.plist"]:
        fmt = ("sourcecode.swift" if f.endswith(".swift") else "folder.assetcatalog" if f.endswith(".xcassets") else "text.xml" if f.endswith(".xcprivacy") else "text.plist.xml")
        add("file:"+f, "PBXFileReference", lastKnownFileType=fmt, path=q(f), sourceTree=q("<group>"))
        if f != "Info.plist": add("build:"+f, "PBXBuildFile", fileRef=ref("file:"+f))
    add("product","PBXFileReference",explicitFileType="wrapper.application",includeInIndex=0,path=q("Papergrade.app"),sourceTree="BUILT_PRODUCTS_DIR")
    add("group","PBXGroup",children=refs(["srcgroup","prodgroup"]),sourceTree=q("<group>"))
    add("srcgroup","PBXGroup",children=refs(["file:"+f for f in files+resources+["Info.plist"]]),path=q("Papergrade"),sourceTree=q("<group>"))
    add("prodgroup","PBXGroup",children=refs(["product"]),name="Products",sourceTree=q("<group>"))
    add("sources","PBXSourcesBuildPhase",buildActionMask=2147483647,files=refs(["build:"+f for f in files]),runOnlyForDeploymentPostprocessing=0)
    add("resources","PBXResourcesBuildPhase",buildActionMask=2147483647,files=refs(["build:"+f for f in resources]),runOnlyForDeploymentPostprocessing=0)
    add("frameworks","PBXFrameworksBuildPhase",buildActionMask=2147483647,files="()",runOnlyForDeploymentPostprocessing=0)
    for group in ("project","target"):
        add(group+"-configs","XCConfigurationList",buildConfigurations=refs([group+"Debug",group+"Release"]),defaultConfigurationIsVisible=0,defaultConfigurationName="Release")
        for name in ("Debug","Release"):
            if group == "project":
                settings = dict(ALWAYS_SEARCH_USER_PATHS="NO",CLANG_ENABLE_MODULES="YES",CLANG_ENABLE_OBJC_ARC="YES",
                                CLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER="YES",ENABLE_STRICT_OBJC_MSGSEND="YES",ENABLE_USER_SCRIPT_SANDBOXING="YES",
                                IPHONEOS_DEPLOYMENT_TARGET="16.0",SDKROOT="iphoneos",SWIFT_VERSION="5.0",
                                GCC_C_LANGUAGE_STANDARD="gnu17",SWIFT_OPTIMIZATION_LEVEL=q("-Onone" if name=="Debug" else "-O"),
                                DEBUG_INFORMATION_FORMAT=q("dwarf" if name=="Debug" else "dwarf-with-dsym"))
                if name=="Debug": settings.update(ENABLE_TESTABILITY="YES",SWIFT_ACTIVE_COMPILATION_CONDITIONS=q("DEBUG $(inherited)"))
                else: settings.update(SWIFT_COMPILATION_MODE="wholemodule",VALIDATE_PRODUCT="YES")
            else:
                settings = dict(ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",CODE_SIGN_STYLE="Automatic",CURRENT_PROJECT_VERSION="1",ENABLE_PREVIEWS="YES",
                                GENERATE_INFOPLIST_FILE="NO",INFOPLIST_FILE=q("Papergrade/Info.plist"),LD_RUNPATH_SEARCH_PATHS=q("$(inherited) @executable_path/Frameworks"),
                                MARKETING_VERSION="0.1.0",PRODUCT_BUNDLE_IDENTIFIER=q("studio.papergrade.camera"),PRODUCT_NAME=q("$(TARGET_NAME)"),
                                SUPPORTED_PLATFORMS=q("iphoneos iphonesimulator"),SUPPORTS_MACCATALYST="NO",TARGETED_DEVICE_FAMILY=q("1"))
            add(group+name,"XCBuildConfiguration",buildSettings=assigns(settings),name=name)
    add("target","PBXNativeTarget",buildConfigurationList=ref("target-configs"),buildPhases=refs(["sources","frameworks","resources"]),
        buildRules="()",dependencies="()",name="Papergrade",productName="Papergrade",productReference=ref("product"),productType=q("com.apple.product-type.application"))
    add("project","PBXProject",attributes=assigns(dict(BuildIndependentTargetsInParallel="YES",LastSwiftUpdateCheck="1610",LastUpgradeCheck="1610")),
        buildConfigurationList=ref("project-configs"),compatibilityVersion=q("Xcode 14.0"),developmentRegion=q("zh-Hans"),hasScannedForEncodings=0,
        knownRegions='("zh-Hans", Base, en,)',mainGroup=ref("group"),productRefGroup=ref("prodgroup"),projectDirPath=q(""),projectRoot=q(""),targets=refs(["target"]))
    body = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n"
    for k, v in sorted(obj.items()): body += "\t\t" + k + " = " + v + ";\n"
    body += "\t};\n\trootObject = " + ref("project") + ";\n}\n"
    b = '<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="'+ref("target")+'" BuildableName="Papergrade.app" BlueprintName="Papergrade" ReferencedContainer="container:Papergrade.xcodeproj"/>'
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1610" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{b}</BuildActionEntry></BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables/></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="NO"><BuildableProductRunnable runnableDebuggingMode="0">{b}</BuildableProductRunnable></LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{b}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
    return {P/"project.pbxproj": body, P/"xcshareddata/xcschemes/Papergrade.xcscheme": scheme}

if __name__ == "__main__":
    parser=argparse.ArgumentParser();parser.add_argument("--check", action="store_true"); args=parser.parse_args()
    for path, contents in generate().items():
        if args.check:
            if not path.exists() or path.read_text()!=contents: raise SystemExit(f"Out of date: {path.name}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(contents)
    print("Papergrade.xcodeproj: deterministic project " + ("verified" if args.check else "generated"))
