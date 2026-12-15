#!/usr/bin/env python3
"""Regenerate the checked-in project with only Python's standard library."""
from hashlib import sha1
import argparse, json, re
from pathlib import Path
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "Nagi.xcodeproj"
APP = "Nagi"
EXT = "NagiBlocker"
VIDEO = "NagiVideo"
shared = ["Shared/Models.swift","Shared/Storage.swift"]
engine = ["Engine/Compiler.swift","Engine/Download.swift","Engine/FilterSource.swift","Engine/Transactions.swift","Engine/Updates.swift"]
filters = ["Filters/" + file + ".txt" for file in ("easylist","easyprivacy","japanese","NOTICE","COPYING")]
sources = {
    APP: shared + engine + ["App/" + file + ".swift" for file in ("NagiApp","Protection","Preferences","SettingsViews","Dashboard","TestPage")],
    EXT: shared + ["Extension/ActionRequestHandler.swift"],
    VIDEO: shared + ["Video/SafariWebExtensionHandler.swift"],
}
meta = ["PrivacyInfo.xcprivacy","Rules/bundled.json"]
resources = {
    APP: meta + filters + ["App/Assets.xcassets","Extension/blockerList.json","Rules/core.json","Tests/fixture.html"],
    EXT: meta + ["Extension/blockerList.json"],
    VIDEO: meta + ["Video/manifest.json","Video/background.js","Video/skip.js","App/Assets.xcassets/AppIcon.appiconset/Nagi.png"],
}
other_files = ["Config.xcconfig","Nagi.entitlements","App/Info.plist","App/Local-Info.plist","Extension/Info.plist","Video/Info.plist"]
products = {APP:"Nagi.app",EXT:"NagiBlocker.appex",VIDEO:"NagiVideo.appex"}

def ref(name):
    return sha1(("nagi/"+name).encode("utf-8")).hexdigest()[:24].upper()

def project():
    objects = {}
    def add(label, isa, **fields):
        key = ref(label)
        if key in objects:
            raise ValueError(label)
        objects[key] = dict(isa=isa, **fields)
        return key

    files = sorted({p for groups in [sources, resources] for group in groups.values() for p in group} | set(other_files))
    types = {".swift":"sourcecode.swift", ".plist":"text.plist.xml", ".json":"text.json", ".html":"text.html",
             ".entitlements":"text.plist.entitlements",".js":"sourcecode.javascript",".txt":"text",".png":"image.png",
             ".xcassets":"folder.assetcatalog", ".xcconfig":"text.xcconfig", ".xcprivacy":"text.xml"}
    for file in files:
        if not (ROOT/file).exists(): raise FileNotFoundError(file)
        add(file, "PBXFileReference", lastKnownFileType=types[Path(file).suffix], name=Path(file).name, path=file, sourceTree="<group>")
    for t, file in products.items():
        add(file, "PBXFileReference", explicitFileType="wrapper.application" if t==APP else "wrapper.app-extension",
            includeInIndex=0, path=file, sourceTree="BUILT_PRODUCTS_DIR")
    groups=[]
    for dirname in ["App","Engine","Shared","Extension","Video","Rules","Filters","Tests"]:
        children = [ref(p) for p in files if p.startswith(dirname+"/")]
        groups.append(add("group/"+dirname, "PBXGroup", name=dirname, children=children, sourceTree="<group>"))
    output = add("group/out", "PBXGroup", name="Products", children=[ref(p) for p in products.values()], sourceTree="<group>")
    add("group/main","PBXGroup", children=groups+[ref(p) for p in files if "/" not in p]+[output], sourceTree="<group>")

    def config(name, settings):
        configs=[]
        for variant in ["Debug","Release","LocalDebug","LocalRelease"]:
            local = variant.startswith("Local")
            values=settings.copy()
            options={}
            if name=="Project":
                options["baseConfigurationReference"]=ref("Config.xcconfig")
                if variant.endswith("Debug"):
                    values.update(SWIFT_OPTIMIZATION_LEVEL="-Onone",SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG $(inherited)",
                                  DEBUG_INFORMATION_FORMAT="dwarf",ONLY_ACTIVE_ARCH="YES",ENABLE_TESTABILITY="YES")
                else:
                    values.update(SWIFT_OPTIMIZATION_LEVEL="-O",SWIFT_COMPILATION_MODE="wholemodule",
                                  DEBUG_INFORMATION_FORMAT="dwarf-with-dsym",VALIDATE_PRODUCT="YES")
                if local:
                    values["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "NAGI_LOCAL " + values.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS","$(inherited)")
            elif local:
                values["PRODUCT_BUNDLE_IDENTIFIER"]=values["PRODUCT_BUNDLE_IDENTIFIER"].replace("$(NAGI_BASE_ID)", "$(NAGI_BASE_ID).local")
                if name==APP:
                    values["INFOPLIST_FILE"]="App/Local-Info.plist"
            else:
                values["CODE_SIGN_ENTITLEMENTS"]="Nagi.entitlements"
            configs.append(add(name+"/"+variant,"XCBuildConfiguration", name=variant,buildSettings=values,**options))
        return add(name+"/configs","XCConfigurationList", buildConfigurations=configs,defaultConfigurationIsVisible=0,
                   defaultConfigurationName="Release")

    projConfig=config("Project",dict(SDKROOT="iphoneos", SWIFT_VERSION="5.0", IPHONEOS_DEPLOYMENT_TARGET="17.0",
        TARGETED_DEVICE_FAMILY="1",SUPPORTED_PLATFORMS="iphoneos iphonesimulator",SUPPORTS_MACCATALYST="NO",
        CLANG_ENABLE_MODULES="YES", CLANG_ENABLE_OBJC_ARC="YES", ENABLE_USER_SCRIPT_SANDBOXING="YES",
        CODE_SIGN_STYLE="Automatic",CURRENT_PROJECT_VERSION="2",MARKETING_VERSION="0.2.0"))
    dependencies=[]
    for child in [EXT, VIDEO]:
        proxy = add(child+"/proxy", "PBXContainerItemProxy",containerPortal=ref("project"),proxyType=1,
                    remoteGlobalIDString=ref(child),remoteInfo=child)
        dependencies.append(add(child+"/dependency","PBXTargetDependency",target=ref(child),targetProxy=proxy))

    def phase(target, kind, entries, **opts):
        refs=[]
        for file in entries:
            settings = {"settings":{"ATTRIBUTES":["RemoveHeadersOnCopy"]}} if kind=="CopyFiles" else {}
            refs.append(add(target+"/build/"+file,"PBXBuildFile",fileRef=ref(file),**settings))
        return add(target+"/"+kind, "PBX"+kind+"BuildPhase",buildActionMask=2147483647,files=refs,
                   runOnlyForDeploymentPostprocessing=0,**opts)

    for t in products:
        phases=[phase(t,"Sources",sources[t]),phase(t,"Frameworks",[]),phase(t,"Resources",resources[t])]
        settings=dict(PRODUCT_NAME="$(TARGET_NAME)", LD_RUNPATH_SEARCH_PATHS=["$(inherited)","@executable_path/Frameworks"])
        if t==APP:
            settings.update(GENERATE_INFOPLIST_FILE="NO", INFOPLIST_FILE="App/Info.plist",
                            PRODUCT_BUNDLE_IDENTIFIER="$(NAGI_BASE_ID)", ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon")
            phases.append(phase(t,"CopyFiles",[products[EXT],products[VIDEO]],dstPath="",dstSubfolderSpec=13,name="Embed App Extensions"))
        else:
            settings.update(GENERATE_INFOPLIST_FILE="NO",INFOPLIST_FILE=("Extension" if t==EXT else "Video")+"/Info.plist",
                            APPLICATION_EXTENSION_API_ONLY="YES",SKIP_INSTALL="YES",
                            PRODUCT_BUNDLE_IDENTIFIER="$(NAGI_BASE_ID)"+(".Blocker" if t==EXT else ".Video"))
            settings["LD_RUNPATH_SEARCH_PATHS"].append("@executable_path/../../Frameworks")
        add(t, "PBXNativeTarget",buildConfigurationList=config(t,settings),buildPhases=phases,buildRules=[],
            dependencies=dependencies if t==APP else [],name=t,productName=t,productReference=ref(products[t]),
            productType="com.apple.product-type.application" if t==APP else "com.apple.product-type.app-extension")

    add("project","PBXProject",attributes={"BuildIndependentTargetsInParallel":"YES","LastUpgradeCheck":"1600",
                                           "TargetAttributes":{ref(t):{"CreatedOnToolsVersion":"16.0","ProvisioningStyle":"Automatic"} for t in products}},
        buildConfigurationList=projConfig, compatibilityVersion="Xcode 14.0",developmentRegion="ja",hasScannedForEncodings=0,
        knownRegions=["ja","en","Base"],mainGroup=ref("group/main"),productRefGroup=output,projectDirPath="",projectRoot="",
        targets=[ref(t) for t in products])
    return dict(archiveVersion=1,classes={},objectVersion=56,objects=objects,rootObject=ref("project"))

def serialize(x,depth=0):
    indent="\t"*depth
    if isinstance(x,dict):
        return "{\n"+"".join(indent+"\t"+serialize(k)+" = "+serialize(v,depth+1)+";\n" for k,v in x.items())+indent+"}"
    if isinstance(x,list):
        return "(\n"+"".join(indent+"\t"+serialize(v,depth+1)+",\n" for v in x)+indent+")"
    s=str(x)
    return s if re.fullmatch(r"[A-Za-z0-9_.]+",s) else json.dumps(s)

def scheme(prefix=""):
    def product(parent):
        return ET.SubElement(parent, "BuildableReference", BuildableIdentifier="primary", BlueprintIdentifier=ref(APP),
            BuildableName=products[APP], BlueprintName=APP, ReferencedContainer="container:Nagi.xcodeproj")
    root=ET.Element("Scheme",LastUpgradeVersion="1600",version="1.7")
    build=ET.SubElement(root,"BuildAction",parallelizeBuildables="YES",buildImplicitDependencies="YES")
    entry=ET.SubElement(ET.SubElement(build,"BuildActionEntries"),"BuildActionEntry",
        buildForTesting="YES",buildForRunning="YES",buildForProfiling="YES",buildForArchiving="YES",buildForAnalyzing="YES")
    product(entry)
    dbg=dict(buildConfiguration=prefix+"Debug",selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",
             selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB")
    test=ET.SubElement(root, "TestAction", **dbg,shouldUseLaunchSchemeArgsEnv="YES")
    ET.SubElement(test,"Testables")
    launch=ET.SubElement(root,"LaunchAction",**dbg,launchStyle="0",useCustomWorkingDirectory="NO",ignoresPersistentStateOnLaunch="NO",
        debugDocumentVersioning="YES",debugServiceExtension="internal",allowLocationSimulation="YES")
    profile=ET.SubElement(root,"ProfileAction",buildConfiguration=prefix+"Release",shouldUseLaunchSchemeArgsEnv="YES",savedToolIdentifier="",
        useCustomWorkingDirectory="NO",debugDocumentVersioning="YES")
    for action in [launch,profile]: product(ET.SubElement(action,"BuildableProductRunnable",runnableDebuggingMode="0"))
    ET.SubElement(root,"AnalyzeAction",buildConfiguration=prefix+"Debug")
    ET.SubElement(root,"ArchiveAction",buildConfiguration=prefix+"Release",revealArchiveInOrganizer="YES")
    ET.indent(root,space="   ")
    return ET.tostring(root,encoding="utf-8",xml_declaration=True)+b"\n"

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--check",action="store_true")
    args=parser.parse_args()
    files={PROJECT/"project.pbxproj":("// !$*UTF8*$!\n"+serialize(project())+"\n").encode("utf-8"),
           PROJECT/"xcshareddata/xcschemes/Nagi.xcscheme":scheme(),
           PROJECT/"xcshareddata/xcschemes/Nagi Local.xcscheme":scheme("Local")}
    for file,data in files.items():
        if args.check:
            if data!=file.read_bytes():raise SystemExit(f"Drift in {file.name}")
        else:
            file.parent.mkdir(parents=True,exist_ok=True)
            file.write_bytes(data)
    print("Nagi.xcodeproj + both schemes "+("verified" if args.check else "built"))
