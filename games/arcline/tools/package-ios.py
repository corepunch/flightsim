#!/usr/bin/env python3
"""Assemble an unsigned Arcline app from its linked executable."""

import argparse
import plistlib
from pathlib import Path
import shutil
import subprocess
import tempfile


IDENTIFIER = "com.corepunch.arcline"
PLATFORMS = {
    "iphoneos": "iPhoneOS", "iphonesimulator": "iPhoneSimulator",
    "appletvos": "AppleTVOS", "appletvsimulator": "AppleTVSimulator",
}
RESOURCES = Path(__file__).resolve().parents[1] / "resources"
STAMP = Path(__file__).resolve().parents[3] / "tools" / "stamp-bundle.py"


def package(sdk: str, minimum: str, executable: Path, destination: Path) -> None:
    if not executable.is_file():
        raise ValueError(f"Missing Racing executable: {executable}")
    version = subprocess.check_output(
        ["xcrun", "--sdk", sdk, "--show-sdk-version"], text=True
    ).strip()
    info = plistlib.loads((RESOURCES / "Info.plist").read_bytes())
    tv = sdk in ("appletvos", "appletvsimulator")
    info.update(
        CFBundleExecutable="Racing",
        FSDefaultGame="Arcline",
        CFBundleIdentifier=IDENTIFIER,
        CFBundleName="Racing",
        CFBundleSupportedPlatforms=[PLATFORMS[sdk]],
        DTPlatformName=sdk,
        DTSDKName=sdk + version,
        MinimumOSVersion=minimum,
        UIDeviceFamily=[3] if tv else [1, 2],
    )
    if tv:
        for key in ("UIRequiresFullScreen", "UIStatusBarHidden", "UISupportedInterfaceOrientations"):
            info.pop(key, None)
        info["CFBundleVersion"] = (RESOURCES / "tvOS-build.txt").read_text().strip()

    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".racing-app-", dir=destination.parent) as work:
        stage = Path(work) / destination.name
        game = stage / "games" / RESOURCES.parent.name
        game.mkdir(parents=True)
        shutil.copy2(RESOURCES.parent / "game.json", game / "game.json")
        shutil.copy2(executable, stage / "Racing")
        for directory in ("audio", "story", "ui"):
            shutil.copytree(RESOURCES.parent / directory, game / directory)
        shutil.copy2(RESOURCES / "PrivacyInfo.xcprivacy", stage / "PrivacyInfo.xcprivacy")
        icons = Path(work) / "AppIcon-Info.plist"
        target_devices = ["--target-device", "tv"] if tv else ["--target-device", "iphone", "--target-device", "ipad"]
        icon = "App Icon & Top Shelf Image" if tv else "AppIcon"
        catalogs = [RESOURCES.parent / "art/assets.xcassets"]
        if tv:
            catalogs.append(RESOURCES.parent / "art/tv-assets.xcassets")
        subprocess.run([
            "xcrun", "--sdk", sdk, "actool", "--compile", str(stage),
            "--platform", sdk, "--minimum-deployment-target", minimum,
            *target_devices,
            "--app-icon", icon, "--output-partial-info-plist", str(icons),
            *(str(catalog) for catalog in catalogs),
        ], check=True)
        # actool owns the generated icon declarations; source owns app identity.
        for key, value in plistlib.loads(icons.read_bytes()).items():
            if key.startswith("CFBundleIcons") or key == "CFBundleIconName" or (tv and key == "TVTopShelfImage"):
                info[key] = value
        if "CFBundleIcons" not in info:
            raise ValueError(f"actool did not produce {PLATFORMS[sdk]} icon declarations")
        if tv and not info.get("TVTopShelfImage", {}).get("TVTopShelfPrimaryImageWide"):
            raise ValueError("actool did not produce the required wide Top Shelf image declaration")
        (stage / "Info.plist").write_bytes(plistlib.dumps(info))
        subprocess.run(["python3", str(STAMP), str(stage), sdk], check=True)
        if destination.exists():
            shutil.rmtree(destination)
        stage.rename(destination)
    print(f"Built unsigned app: {destination}")


def main() -> None:
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("sdk", choices=PLATFORMS)
    args.add_argument("minimum")
    args.add_argument("executable", type=Path)
    args.add_argument("app", type=Path)
    options = args.parse_args()
    package(options.sdk, options.minimum, options.executable, options.app)


if __name__ == "__main__":
    main()
