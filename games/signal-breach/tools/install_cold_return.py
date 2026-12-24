"""Update the existing Signal Breach app with the private Cold Return build."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

import andromeda_wip

GAME=Path(__file__).resolve().parents[1]
ROOT=GAME.parents[1]
BUNDLE=andromeda_wip.BUNDLE
DEFAULT_APP=ROOT/"build/iOS/iphoneos-arm64/SignalBreach.app"
CONTAINER=f"Library/{andromeda_wip.STUDY}"


def command(*args):
    return ["xcrun","devicectl","device",*args,"--timeout","90"]


def result(*args):
    query=command(*args,"--quiet","--json-output","-")
    try:
        output=subprocess.check_output(query,text=True,stderr=subprocess.PIPE)
    except subprocess.CalledProcessError as error:
        # CoreDevice can close the file service after a transfer. Reconnect for
        # the read only. Never repeat an install or a write on an ambiguous error.
        if args[:1]!=("info",) or "com.apple.dt.remoteservices.error" not in (error.stderr or ""):
            raise ValueError(error.stderr or str(error)) from error
        output=subprocess.check_output(query,text=True)
    return json.loads(output)["result"]


def check_bundle(app):
    info=plistlib.loads((app/"Info.plist").read_bytes())
    if (info.get("CFBundleIdentifier")!=BUNDLE or info.get("ColdReturnDevelopment") is not True
            or info.get("FSDefaultGame")!="SignalBreach" or info.get("CFBundleSupportedPlatforms")!=["iPhoneOS"]
            or info.get("UIDeviceFamily")!=[1] or info.get("UISupportedInterfaceOrientations")!=["UIInterfaceOrientationPortrait"]):
        raise ValueError("Not the Cold Return development package; run make ios-device GAME=signal-breach.")
    private_names={"materials.json","cold-return-lightmap.png","cold-return.json",andromeda_wip.STUDY,"LocalWIP"}
    private_names.update(path.replace("/","_") for path in andromeda_wip.files().values())
    if any(p.name in private_names for p in app.rglob("*")):
        raise ValueError("Restricted study payload must not be in the app bundle.")
    return info


def find_app(udid,bundle):
    data=result("info","apps","--device",udid,"--include-container-paths","--include-default-apps","--bundle-id",bundle)
    apps=data.get("apps",[])
    return next((a for a in apps if a.get("bundleIdentifier")==bundle),None)


def codesign_development(signing, app, udid, team):
    profile,identity,entitlements=signing.signing_profile(BUNDLE,udid)
    if not team:
        team=entitlements.get("com.apple.developer.team-identifier")
    if (entitlements.get("get-task-allow") is not True
        or not team
        or entitlements.get("com.apple.developer.team-identifier")!=team
        or entitlements["application-identifier"]!=f"{team}.{BUNDLE}"):
        raise ValueError("Cold Return requires a matching Apple Development signature.")
    shutil.copyfile(profile,app/"embedded.mobileprovision")
    with tempfile.TemporaryDirectory() as scratch:
        path=Path(scratch)/"entitlements.plist"
        path.write_bytes(plistlib.dumps(entitlements))
        subprocess.run(["codesign","--force","--sign",identity,"--entitlements",str(path),
                        "--generate-entitlement-der",str(app)],check=True)
    subprocess.run(["codesign","--verify","--strict",str(app)],check=True)
    signed=plistlib.loads(subprocess.check_output(["codesign","-d","--xml","--entitlements","-",str(app)],
                                                 stderr=subprocess.DEVNULL))
    if (signed.get("get-task-allow") is not True
        or signed.get("application-identifier")!=entitlements["application-identifier"]
        or signed.get("com.apple.developer.team-identifier")!=team):
        raise ValueError("The signed app does not carry the required development entitlement and identifier.")


def prepare_bundle(before,app,build):
    if not before.get("dataContainerPath"):
        raise ValueError("The installed app has no verified data container.")
    installed=int(before["bundleVersion"])
    if build:
        subprocess.run(["make","ios-device",f"GAME={GAME.name}"],cwd=ROOT,check=True)
        subprocess.run(["plutil","-replace","CFBundleVersion","-string",str(installed+1),str(app/"Info.plist")],check=True)
    info=check_bundle(app)
    version=int(info["CFBundleVersion"])
    if version < installed:
        raise ValueError("Refusing to downgrade the installed app.")
    if build and version!=installed+1:
        raise ValueError("The fresh build does not match the requested version.")
    return info


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device",help="Exact UDID of the owner's physical iPhone")
    parser.add_argument("--team",default=os.environ.get("TEAM"),help="Apple Development team ID")
    source=parser.add_mutually_exclusive_group()
    source.add_argument("--build",action="store_true",help="Build the next version for the connected iPhone")
    source.add_argument("--app",type=Path,default=DEFAULT_APP)
    parser.add_argument("--pack",type=Path,default=Path.home()/"Documents/ts_andromeda")
    parser.add_argument("--launch",action="store_true",help="Open the updated app only after all assets are verified")
    a=parser.parse_args()
    if not a.build and not (a.device and a.team):
        parser.error("Provide --device and --team for an existing package, or use --build.")
    if a.device is not None and not re.fullmatch(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}",a.device):
        parser.error("--device must be an exact physical iPhone UDID, not a name or search")
    if a.team is not None and not re.fullmatch(r"[A-Z0-9]{10}",a.team): parser.error("--team must be an Apple Team ID")
    if a.team: os.environ["TEAM"]=a.team
    spec=importlib.util.spec_from_file_location("flight_deploy",ROOT/"tools/deploy-ios.py")
    signing=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(signing)
    selected=signing.select_device("iphone",a.device or os.environ.get("DEVICE"))
    udid=selected["hardwareProperties"]["udid"]
    if a.device and udid.upper()!=a.device.upper():
        raise ValueError("The device returned by Xcode did not match the requested iPhone.")
    print("Selected",selected["deviceProperties"]["name"],flush=True)
    before=find_app(udid,BUNDLE)
    if not before or not before.get("builtByDeveloper") or not before.get("containerAccessible"):
        raise ValueError("The existing developer app and its accessible data container are required for an in-place update.")
    info=prepare_bundle(before,a.app,a.build)
    stage=andromeda_wip.LOCAL/andromeda_wip.STUDY
    count,roles=andromeda_wip.stage(a.pack,stage)
    expected_names=set(json.loads((stage/"materials.json").read_text()).values())
    expected_names.update(("cold-return.json","cold-return-lightmap.png","materials.json"))
    if {p.name for p in stage.iterdir()}!=expected_names or any(p.is_symlink() for p in stage.iterdir()):
        raise ValueError("Unexpected content in the private staging directory.")
    print(f"Prepared {count} local source textures, {roles} material bindings, and baked lightmap.",flush=True)
    codesign_development(signing,a.app,udid,a.team)
    domain=("--domain-type","appDataContainer","--domain-identifier",BUNDLE)
    def preserved_directories():
        listing=result("info","files","--device",udid,*domain,"--subdirectory","Library","--no-recurse")
        return {f.get("relativePath") for f in listing.get("files",[])
                if f.get("resources",{}).get("isDirectory")
                and f.get("relativePath") in {"Preferences","Saved Application State"}}
    original_directories=preserved_directories()
    subprocess.run(command("copy","to","--device",udid,*domain,"--source",str(stage),
                           "--destination",CONTAINER),check=True)
    expected={f.name:f.stat().st_size for f in stage.iterdir() if f.is_file()}
    def verify_files():
        listing=result("info","files","--device",udid,*domain,"--subdirectory",CONTAINER,"--no-recurse")
        sizes={f.get("relativePath",f.get("name")):f.get("metadata",{}).get("size")
               for f in listing.get("files",[]) if not f.get("resources",{}).get("isDirectory")}
        missing=sorted(k for k,n in expected.items() if sizes.get(k)!=n)
        if missing:
            raise ValueError("Private container readback is missing or incomplete: "+", ".join(missing))
    verify_files()
    # Install is atomic on iOS. Never uninstall; a signature mismatch must
    # fail in place rather than attempting to clear the existing data.
    subprocess.run(command("install","app","--device",udid,str(a.app)),check=True)
    record=find_app(udid,BUNDLE)
    if not record or record.get("bundleVersion")!=info["CFBundleVersion"]:
        raise ValueError("The updated developer app build was not listed on the selected iPhone.")
    # iOS can move the app-data directory on an in-place update. Check
    # positive evidence that its previous contents migrated instead of the UUID.
    if not record.get("dataContainerPath") or not original_directories.issubset(preserved_directories()):
        raise ValueError("The prior app-data directories could not be verified after the update.")
    verify_files()
    with tempfile.TemporaryDirectory() as scratch:
        for name in ("cold-return.json","cold-return-lightmap.png","materials.json"):
            readback=Path(scratch)/name
            subprocess.run(command("copy","from","--device",udid,*domain,"--source",f"{CONTAINER}/{name}",
                                   "--destination",str(readback)),check=True)
            if readback.read_bytes()!=(stage/name).read_bytes():
                raise ValueError(f"{name} did not survive the in-place update intact.")
    print(f"Verified the Signal Breach update, migrated app directories and all {len(expected)} private files.",flush=True)
    if a.launch:
        subprocess.run(command("process","launch","--device",udid,BUNDLE),check=True)


if __name__=="__main__":
    try: main()
    except (OSError,ValueError,subprocess.CalledProcessError) as error: raise SystemExit(str(error))
