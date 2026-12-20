"""Check the update plan without invoking Xcode, signing or using a phone."""
from pathlib import Path
import plistlib
import tempfile
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Tools"))
import install_cold_return as installer


class ColdReturnInstall(unittest.TestCase):
    def test_only_disconnected_queries_are_retried(self):
        error=installer.subprocess.CalledProcessError(1,"devicectl",stderr="com.apple.dt.remoteservices.error")
        for action in ("info","copy"):
            with patch.object(installer.subprocess,"check_output",side_effect=[error,'{"result":{"files":[]}}']) as call:
                if action=="info":
                    self.assertEqual(installer.result(action,"files"),{"files":[]})
                    self.assertEqual(call.call_count,2)
                else:
                    with self.assertRaises(ValueError): installer.result(action,"to")
                    self.assertEqual(call.call_count,1)

    def test_build_uses_installed_version(self):
        with patch.object(installer.subprocess,"run") as run, patch.object(installer,"check_bundle") as check:
            for version in (95, 109):
                before={"dataContainerPath":"container","bundleVersion":str(version)}
                check.return_value={"CFBundleVersion":str(version+1)}
                installer.prepare_bundle(before,installer.DEFAULT_APP,True)
                run.assert_any_call(["make","ios-device",f"GAME={installer.GAME.name}"],
                                    cwd=installer.ROOT,check=True)
                run.assert_called_with(["plutil","-replace","CFBundleVersion","-string",str(version+1),
                                        str(installer.DEFAULT_APP/"Info.plist")],check=True)
                check.return_value={"CFBundleVersion":str(version)}
                with self.assertRaisesRegex(ValueError,"fresh build"):
                    installer.prepare_bundle(before,installer.DEFAULT_APP,True)

    def test_only_portrait_development_bundle_without_private_data_is_accepted(self):
        with tempfile.TemporaryDirectory() as tmp:
            app=Path(tmp)
            info=dict(CFBundleIdentifier=installer.BUNDLE,ColdReturnDevelopment=True,
                      FSDefaultGame="SignalBreach",CFBundleSupportedPlatforms=["iPhoneOS"],
                      UIDeviceFamily=[1],UISupportedInterfaceOrientations=["UIInterfaceOrientationPortrait"])
            for override in (dict(ColdReturnDevelopment=False),dict(UIDeviceFamily=[1,2]),
                             dict(UISupportedInterfaceOrientations=["UIInterfaceOrientationLandscapeRight"])):
                (app/"Info.plist").write_bytes(plistlib.dumps(info|override))
                with self.assertRaises(ValueError): installer.check_bundle(app)
            (app/"Info.plist").write_bytes(plistlib.dumps(info))
            self.assertEqual(installer.check_bundle(app),info)
            (app/"cold-return.json").touch()
            with self.assertRaises(ValueError): installer.check_bundle(app)

    def test_missing_container_and_prebuilt_downgrade_are_rejected(self):
        with patch.object(installer.subprocess,"run") as run, patch.object(installer,"check_bundle") as check:
            before={"bundleVersion":"95"}
            with self.assertRaisesRegex(ValueError,"container"):
                installer.prepare_bundle(before,installer.DEFAULT_APP,True)
            before["dataContainerPath"]="container"
            check.return_value={"CFBundleVersion":"90"}
            with self.assertRaisesRegex(ValueError,"downgrade"):
                installer.prepare_bundle(before,installer.DEFAULT_APP,False)
            run.assert_not_called()


if __name__=="__main__": unittest.main()
