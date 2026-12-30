#!/usr/bin/env python3
"""Check Arcline's portable bundle contract without an installed Apple SDK."""

import importlib.util
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("package_ios", Path(__file__).with_name("package-ios.py"))
package_ios = importlib.util.module_from_spec(spec)
spec.loader.exec_module(package_ios)


class BundleContract(unittest.TestCase):
    TV_SHELF = {"TVTopShelfPrimaryImage": "Top Shelf Image",
                "TVTopShelfPrimaryImageWide": "Top Shelf Image Wide"}
    ICON_KEYS = {"CFBundleIcons": {"test": True}, "CFBundleIconName": "AppIcon"}

    def test_supported_sdks_keep_the_product_and_stay_unsigned(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            executable = folder / "binary"
            executable.write_bytes(b"test executable")
            executable.chmod(0o755)
            for sdk, platform in package_ios.PLATFORMS.items():
                with self.subTest(sdk=sdk):
                    stamped = []
                    tv = sdk in ("appletvos", "appletvsimulator")

                    real_run = subprocess.run

                    def fake_tools(argv, *, check):
                        if argv[:2] == ["zsh", str(package_ios.STAGE)]:
                            return real_run(argv, check=check)
                        if argv[:2] == ["python3", str(package_ios.TEXTURE_SETS)]:
                            return real_run(argv, check=check)
                        self.assertTrue(check)
                        if argv[:2] == ["python3", str(package_ios.STAMP)]:
                            stamped.append(argv[2:])
                            return
                        if argv[:4] == ["xcrun", "--sdk", sdk, "metal"]:
                            target = "air64-apple-" + ("tvos" if tv else "ios") + "16.0"
                            if sdk.endswith("simulator"):
                                target += "-simulator"
                            self.assertEqual(argv[4:9], ["-std=metal3.0", "-target", target, "-c",
                                                         str(package_ios.TRACK_METAL)])
                            Path(argv[argv.index("-o") + 1]).write_bytes(b"AIR")
                            return
                        if argv[:4] == ["xcrun", "--sdk", sdk, "metallib"]:
                            self.assertEqual(argv[4], str(Path(argv[argv.index("-o") + 1]).with_suffix(".air")))
                            Path(argv[argv.index("-o") + 1]).write_bytes(b"METALLIB")
                            return
                        self.assertEqual(argv[:4], ["xcrun", "--sdk", sdk, "actool"])
                        self.assertEqual(argv[argv.index("--platform") + 1], sdk)
                        self.assertEqual(argv.count("--target-device"), 1 if tv else 2)
                        partial = Path(argv[argv.index("--output-partial-info-plist") + 1])
                        partial.write_bytes(plistlib.dumps({**self.ICON_KEYS, "CFBundleIdentifier": "untrusted", "TVTopShelfImage": self.TV_SHELF}))
                        Path(argv[argv.index("--compile") + 1], "Assets.car").touch()

                    app = folder / sdk / "Racing.app"
                    app.mkdir(parents=True)
                    (app / "embedded.mobileprovision").touch()
                    with patch.object(subprocess, "check_output", return_value="18.5\n"), \
                         patch.object(subprocess, "run", side_effect=fake_tools):
                        package_ios.package(sdk, "16.0", executable, app)

                    # The SDK and toolchain keys are written into the staged bundle, once.
                    self.assertEqual(len(stamped), 1)
                    self.assertEqual(stamped[0][1], sdk)
                    info = plistlib.loads((app / "Info.plist").read_bytes())
                    self.assertEqual(info["CFBundleIdentifier"], "com.corepunch.arcline")
                    self.assertEqual(info["CFBundleDisplayName"], "Arcline")
                    self.assertEqual(info["FSDefaultGame"], "Arcline")
                    self.assertTrue((app / "games/arcline/game.json").is_file())
                    wheels = app / "plugins/mesh/wheels"
                    self.assertEqual({p.name for p in wheels.iterdir()}, {"3.png", "4.png", "8.png"})
                    shared = package_ios.GAME.parents[1] / "games/harbor-district/data/vehicles/shared/wheels"
                    for wheel in wheels.iterdir():
                        self.assertEqual(wheel.read_bytes(), (shared / wheel.name).read_bytes())
                    shells = json.loads((package_ios.GAME / "tools/car-art/shells.json").read_text())
                    maps = app / "games/arcline/textures/occlusion"
                    self.assertEqual({p.name for p in maps.iterdir()},
                                     {key + ext for key in shells for ext in (".png", ".uv")})
                    for facade in ("indigo.png", "bronze.png", "service.png"):
                        source = package_ios.GAME.parents[1] / "resources/texture-sets/ts_meridian_facades" / facade
                        self.assertEqual((app / "MeridianFacades" / facade).read_bytes(), source.read_bytes())
                    for sign in ("boards.png", "sponsors.png", "gantry.png", "digits.png"):
                        source = package_ios.GAME.parents[1] / "resources/texture-sets/ts_meridian_signs" / sign
                        self.assertEqual((app / "MeridianSigns" / sign).read_bytes(), source.read_bytes())
                    for tile in ("asphalt.png", "ember.png", "cryo.png", "acid.png", "trim.png"):
                        source = package_ios.GAME.parents[1] / "resources/texture-sets/ts_race_surfaces" / tile
                        self.assertEqual((app / "RaceSurfaces" / tile).read_bytes(), source.read_bytes())
                    scenes = info["UIApplicationSceneManifest"]["UISceneConfigurations"]
                    self.assertEqual(scenes["UIWindowSceneSessionRoleApplication"][0]["UISceneDelegateClassName"],
                                     "IOSSceneDelegate")
                    expected = ((package_ios.RESOURCES / "tvOS-build.txt").read_text().strip() if tv else
                                plistlib.loads((package_ios.RESOURCES / "Info.plist").read_bytes())["CFBundleVersion"])
                    self.assertEqual(info["CFBundleVersion"], expected)
                    self.assertEqual(info["CFBundleSupportedPlatforms"], [platform])
                    self.assertEqual(info["UIDeviceFamily"], [3] if tv else [1, 2])
                    self.assertNotIn("GCRequiresControllerUserInteraction", info)
                    self.assertEqual(info.get("TVTopShelfImage"), self.TV_SHELF if tv else None)
                    self.assertEqual(info["NSBonjourServices"], ["_arcline._udp"])
                    self.assertEqual(info["CFBundleIcons"], self.ICON_KEYS["CFBundleIcons"])
                    self.assertNotIn(b"$(", (app / "Info.plist").read_bytes())
                    self.assertTrue((app / "Racing").stat().st_mode & 0o111)
                    self.assertTrue((app / "Assets.car").is_file())
                    self.assertEqual((app / "shaders/Track.metallib").read_bytes(), b"METALLIB")
                    self.assertFalse((app / "shaders/Track.metal").exists())
                    self.assertTrue((app / "games/arcline/audio/music-race-apex.mp3").stat().st_size)
                    self.assertTrue((app / "games/arcline/story/MaraVoss.jpg").stat().st_size)
                    self.assertTrue((app / "games/arcline/ui/skin.json").stat().st_size)
                    self.assertTrue((app / "games/arcline/ui/screens/home.json").stat().st_size)
                    self.assertTrue((app / "PrivacyInfo.xcprivacy").is_file())
                    self.assertFalse((app / "embedded.mobileprovision").exists())
                    self.assertFalse((app / "_CodeSignature").exists())

    def test_broken_actool_preserves_previous_build(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            executable = folder / "binary"
            executable.touch()
            app = folder / "Racing.app"
            app.mkdir()
            (app / "old-build").touch()
            with patch.object(subprocess, "check_output", return_value="18.5\n"), \
                 patch.object(subprocess, "run", side_effect=subprocess.CalledProcessError(1, "actool")):
                with self.assertRaises(subprocess.CalledProcessError):
                    package_ios.package("iphoneos", "16.0", executable, app)
            self.assertTrue((app / "old-build").exists())


if __name__ == "__main__":
    unittest.main()
