import json
from pathlib import Path
import plistlib
import tempfile
import unittest
import zipfile

from fetch_pack import restore, restore_authored_source, restore_compact
from stage_local_character_pack import digest, stage
import test_stage_local_character_pack as fixture


class RestoreTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.library = root / "LocalCharacterPacks"
        self.path = self.library / "example"
        self.archive = root / "example.zip"
        plan, _, _ = fixture.StageTests().make_inputs(root)
        source = root / "source"
        manifest = stage(plan, source)
        rig = manifest["rigs"]["one"]
        base = (source / rig["file"]).read_bytes()
        doc = plistlib.loads(base)
        doc["actionSets"] = {}
        rig["sha256"] = digest(plistlib.dumps(doc, fmt=plistlib.FMT_BINARY))
        raw = json.dumps(manifest).encode()
        with zipfile.ZipFile(self.archive, "w") as out:
            for file in source.glob("*.plist"):
                out.write(file, "characters/" + file.name)
            out.writestr("demo/manifest.json", raw)
            out.writestr("demo/" + rig["file"], plistlib.dumps(dict(clips={}, actionSets={})))
        self.pin = dict(directory=self.path.name, manifestSHA256=digest(raw),
                        privateLocalOnly=True)

    def test_local_archive_then_offline_and_modified_file(self):
        result = restore("demo", self.pin, self.library, self.archive)
        directory_inode = self.path.stat().st_ino
        self.assertEqual(restore("demo", self.pin, self.library, self.archive), result)
        self.assertEqual(self.path.stat().st_ino, directory_inode)
        self.assertEqual(restore("demo", self.pin, self.library), result)
        next(self.path.glob("model-*.plist")).write_bytes(b"edited")
        with self.assertRaisesRegex(ValueError, "Existing character pack is invalid"):
            restore("demo", self.pin, self.library)
        with self.assertRaisesRegex(ValueError, "Existing character pack is invalid"):
            restore("demo", self.pin, self.library, self.archive)

    def test_verified_local_manifest_change_updates_only_pin_hash(self):
        changed = json.loads((self.path / "manifest.json").read_bytes()) if self.path.exists() else None
        if changed is None:
            restore("demo", self.pin, self.library, self.archive)
            changed = json.loads((self.path / "manifest.json").read_bytes())
        changed["localReleaseNote"] = "new BaseMesh build"
        raw = json.dumps(changed, sort_keys=True).encode()
        updated_archive = self.archive.parent / "updated.zip"
        with zipfile.ZipFile(self.archive) as source, zipfile.ZipFile(updated_archive, "w") as out:
            for entry in source.infolist():
                out.writestr(entry.filename,
                             raw if entry.filename == "demo/manifest.json" else source.read(entry.filename))
        pin_file = self.archive.parent / "cast.json"
        original_pin = ('{\n  "privateLocalOnly": true,\n  "manifestSHA256": "' +
                        self.pin["manifestSHA256"] +
                        '",\n  "directory": "example",\n  "families": {"kept": true}\n}\n').encode()
        pin_file.write_bytes(original_pin)
        result = restore("demo", self.pin, self.library, updated_archive, pin_file)
        self.assertEqual(result["manifestSHA256"], digest(raw))
        updated_pin = pin_file.read_bytes()
        self.assertIn(b'"families": {"kept": true}', updated_pin)
        self.assertIn(digest(raw).encode(), updated_pin)
        self.assertNotIn(self.pin["manifestSHA256"].encode(), updated_pin)

    def test_refuses_to_replace_valid_unpinned_local_work(self):
        restore("demo", self.pin, self.library, self.archive)
        manifest_path = self.path / "manifest.json"
        manifest = json.loads(manifest_path.read_bytes())
        manifest["localWork"] = True
        manifest_path.write_text(json.dumps(manifest))
        before = manifest_path.read_bytes()
        pin_file = self.archive.parent / "cast.json"
        pin_file.write_text(json.dumps(self.pin))
        with self.assertRaisesRegex(ValueError, "valid but unpinned"):
            restore("demo", self.pin, self.library, self.archive, pin_file)
        self.assertEqual(manifest_path.read_bytes(), before)
        self.assertEqual(json.loads(pin_file.read_bytes()), self.pin)

    def test_update_in_place_only_after_verification(self):
        pin_file = self.archive.parent / "cast.json"
        pin_file.write_text(json.dumps(self.pin))
        restore("demo", self.pin, self.library, self.archive)
        manifest = self.path / "manifest.json"
        old = manifest.read_bytes()
        invalid = self.archive.parent / "invalid.zip"
        invalid.write_bytes(b"not a zip")
        with self.assertRaises(zipfile.BadZipFile):
            restore("demo", self.pin, self.library, invalid, pin_file)
        self.assertEqual(manifest.read_bytes(), old)
        restore("demo", self.pin, self.library, self.archive)
        self.assertEqual(digest(manifest.read_bytes()), self.pin["manifestSHA256"])
        self.assertEqual(list(self.library.iterdir()), [self.path])

    def test_bad_zip_and_bad_manifest_do_not_install(self):
        bad = self.archive.parent / "bad.zip"
        bad.write_bytes(b"not a zip")
        with self.assertRaises(zipfile.BadZipFile):
            restore("demo", self.pin, self.library, bad)
        self.assertFalse(self.path.exists())
        with self.assertRaises(ValueError):
            restore("demo", {**self.pin, "manifestSHA256":"0"*64}, self.library, self.archive)
        self.assertFalse(self.path.exists())

    def test_invalid_path_and_missing_credentials(self):
        with self.assertRaises(ValueError):
            restore("demo", {**self.pin, "directory": "../other"}, self.library, self.archive)
        with self.assertRaisesRegex(ValueError, "No valid local character pack"):
            restore("demo", self.pin, self.library)

    def test_authored_source_restore_is_separate_and_exactly_pinned(self):
        result = restore_authored_source("demo", self.pin["manifestSHA256"],
                                         self.library, self.archive)
        self.assertEqual(result["manifestSHA256"], self.pin["manifestSHA256"])
        self.assertTrue((self.library / "demo" / "manifest.json").is_file())
        self.assertFalse((self.library / self.pin["directory"] / "manifest.json").exists())
        self.assertEqual(restore_authored_source("demo", self.pin["manifestSHA256"],
                                                 self.library, self.archive), result)
        with self.assertRaisesRegex(ValueError, "unpinned"):
            restore_authored_source("demo", "0" * 64, self.library, self.archive)

    def test_selected_pack_relinks_offline_and_rejects_another_target(self):
        private = self.library.parent / "private"
        restore("demo", self.pin, private, self.archive)
        pin = {**self.pin, "authoredSourceManifestSHA256": "0"*64}
        result = restore_compact("demo", pin, self.library, private)
        self.assertEqual(self.path.resolve(), (private / self.pin["directory"]).resolve())
        self.assertEqual(restore_compact("demo", pin, self.library, private), result)
        with self.assertRaisesRegex(ValueError, "selected private pack"):
            restore_compact("demo", pin, self.library, private.parent / "other")
