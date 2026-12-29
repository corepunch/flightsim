#!/usr/bin/env python3
"""Real Git histories in disposable repos, no fixture binary checked in."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

from check_asset_history import (LARGE_BLOB, PolicyError, check,
                                 git, load_policy)


class AssetHistoryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.repo = Path(self.tmp.name) / "repo"
        self.repo.mkdir()
        git(self.repo, "init", "-q")
        git(self.repo, "config", "user.name", "Asset Test")
        git(self.repo, "config", "user.email", "asset@example.invalid")
        git(self.repo, "config", "commit.gpgsign", "false")
        self.base = self.commit({"code.m": b"source", "legacy-large.obj": b"x" * (LARGE_BLOB + 1)}, "baseline")

    def commit(self, files, message):
        for name, content in files.items():
            p = self.repo / name
            if content is None:
                p.unlink()
            else:
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(content)
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-qm", message)
        return git(self.repo, "rev-parse", "HEAD").decode().strip()

    def violations(self, head=None, exceptions=None):
        h = head or git(self.repo, "rev-parse", "HEAD").decode().strip()
        _, _, rejected, _ = check(self.repo, self.base, h, exceptions or {})
        return {r[0]: r[-1] for r in rejected}

    def test_existing_large_is_grandfathered(self):
        self.commit({"code.m": b"edited source", "tools/review/Review.m": b"source",
                     "games/driftline/art/characters/basemesh-pack.json": b'{"manifestSHA256":"pin"}',
                     "games/driftline/packaging/apple/Info.plist": b"ordinary platform metadata"},
                    "small source/pin")
        self.assertEqual(self.violations(), {})

    def test_private_and_true_temporary_paths_never_allowed(self):
        names = [
            "LocalCharacterPacks/v2/anything", "scratch/MODEL-character.PLIST",
            "archive/harbor-roster-v6-compact512.zip", "scratch/driftline-roster-v4/manifest.json",
            "art/rig-crowd.plist", "source/figure.skb", "source/motion.SKA",
            "resources/ts_andromeda/image.jpg", "build/Review/capture.png",
            "games/harbor-district/DerivedData/app", "review-output/result.mov",
            "Tools/GUI/ReleaseReview/phone.png", "misc/secret.p8",
        ]
        self.commit({name: b"small private data" for name in names}, "private and temporary")
        self.assertEqual(set(self.violations()), set(names))
        for name in names:
            with self.assertRaises(PolicyError):
                load_policy(json.dumps({"schema": 1, "largeBlobExceptions": [
                    {"path": name, "maxBytes": LARGE_BLOB + 10, "reason": "not permitted"}]}))

    def test_private_manifest_even_outside_named_folder(self):
        self.commit({"staged-copy/manifest.json": json.dumps({
            "schema": 2, "privateLocalOnly": True, "profiles": {}, "rigs": {}
        }).encode(), "public/manifest.json": b'{"schema":1,"files":[]}'}, "manifest")
        self.assertEqual(set(self.violations()), {"staged-copy/manifest.json"})

    def test_large_asset_requires_specific_path_and_cap(self):
        bsp = "games/driftline/maps/drift.bsp"
        self.commit({bsp: b"a" * (LARGE_BLOB + 1),
                     "source/new-large.bin": b"b" * (LARGE_BLOB + 1),
                     "legacy-large.obj": b"z" * (LARGE_BLOB + 1)},
                    "real new large blobs")
        exceptions = {bsp: (LARGE_BLOB + 2, "production BSP")}
        self.assertEqual(set(self.violations(exceptions=exceptions)),
                         {"source/new-large.bin", "legacy-large.obj"})
        self.commit({bsp: b"c" * (LARGE_BLOB + 3)}, "exceed cap")
        self.assertIn("exceeds approved", self.violations(exceptions=exceptions)[bsp])

    def test_transient_private_and_large_blobs_are_not_hidden_by_deletion(self):
        self.commit({"scratch/rig-crowd.plist": b"bad",
                     "temporary-video.mov": b"u" * (LARGE_BLOB + 1)}, "temporary bad asset")
        self.commit({"scratch/rig-crowd.plist": None, "temporary-video.mov": None}, "remove before final tip")
        self.assertEqual(set(self.violations()), {"scratch/rig-crowd.plist", "temporary-video.mov"})

    def test_new_path_cannot_hide_behind_identical_existing_blob(self):
        self.commit({"LocalCharacterPacks/v2/renamed": b"source"}, "copy existing source into forbidden dir")
        self.assertIn("LocalCharacterPacks/v2/renamed", self.violations())

    def test_merge_side_commit_and_conflict_resolution(self):
        git(self.repo, "checkout", "-qb", "side")
        self.commit({"review-captures/raw.png": b"small"}, "side bad")
        self.commit({"review-captures/raw.png": None}, "side removes")
        git(self.repo, "checkout", "--detach", self.base)
        self.commit({"code.m": b"other path"}, "base branch")
        git(self.repo, "merge", "--no-ff", "--no-commit", "side")
        (self.repo / "rig-merged.plist").write_bytes(b"added during merge")
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-qm", "merge")
        self.assertEqual(set(self.violations()), {"review-captures/raw.png", "rig-merged.plist"})

    def test_history_only_rewrite_never_introduces_new_path_blob_pair(self):
        self.commit({"review-output/old.png": b"historic"}, "old temporary")
        old_tip = self.commit({"review-output/old.png": None}, "remove old temporary")
        git(self.repo, "checkout", "--detach", self.base)
        self.commit({"review-output/old.png": b"historic"}, "rewritten old history")
        new_tip = self.commit({"review-output/old.png": None}, "rewritten removal")
        _, _, rejected, _ = check(self.repo, old_tip, new_tip, {})
        self.assertEqual(rejected, [])
        self.commit({"review-output/old.png": b"different bad content"}, "new transient")
        latest = self.commit({"review-output/old.png": None}, "delete new transient")
        _, _, rejected, _ = check(self.repo, old_tip, latest, {})
        self.assertEqual(len(rejected), 1)
        self.assertEqual(rejected[0][0], "review-output/old.png")

    def test_shallow_history_fails_closed(self):
        self.commit({"rig-intermediate.plist": b"bad"}, "bad")
        latest = self.commit({"rig-intermediate.plist": None}, "remove")
        shallow = Path(self.tmp.name) / "shallow"
        subprocess.check_call(["git", "clone", "-q", "--depth=1", self.repo.as_uri(), str(shallow)])
        git(shallow, "fetch", "-q", "--depth=1", "origin", self.base)
        with self.assertRaisesRegex(PolicyError, "shallow boundary"):
            check(shallow, self.base, latest, {})

    def test_partial_clone_checks_transient_blob_without_fetching_baseline_asset(self):
        git(self.repo, "config", "uploadpack.allowFilter", "true")
        git(self.repo, "config", "uploadpack.allowAnySHA1InWant", "true")
        legacy = git(self.repo, "rev-parse", self.base + ":legacy-large.obj").decode().strip()
        for i in range(13):
            files = {"counter.txt": str(i).encode()}
            if i == 3:
                files["rig-intermediate.plist"] = b"private"
            elif i == 4:
                files["rig-intermediate.plist"] = None
            latest = self.commit(files, f"change {i}")
        git(self.repo, "update-ref", "refs/heads/base-fixture", self.base)
        partial = Path(self.tmp.name) / "partial"
        partial.mkdir()
        git(partial, "init", "-q")
        git(partial, "remote", "add", "origin", self.repo.as_uri())
        git(partial, "config", "remote.origin.promisor", "true")
        git(partial, "config", "remote.origin.partialclonefilter", "blob:none")
        git(partial, "fetch", "--no-tags", "--filter=blob:none", "--depth=2", "origin", self.base, latest)
        with self.assertRaisesRegex(PolicyError, "shallow boundary"):
            check(partial, self.base, latest, {})
        for count in (8, 16, 32):
            shallow = partial / ".git/shallow"
            if not shallow.exists():
                break
            introduced = set(git(partial, "rev-list", latest, "^" + self.base).decode().splitlines())
            if not introduced.intersection(shallow.read_text().splitlines()):
                break
            git(partial, "fetch", "--no-tags", "--filter=blob:none", "--deepen=" + str(count),
                "origin", self.base, latest)
        commits, _, rejected, _ = check(partial, self.base, latest, {})
        self.assertEqual(len(commits), 13)
        self.assertEqual([r[0] for r in rejected], ["rig-intermediate.plist"])
        git(partial, "update-ref", "refs/heads/fixture", latest)
        missing = git(partial, "rev-list", "--objects", "--all", "--missing=print").decode()
        self.assertIn("?" + legacy, missing)

    def test_invalid_exception_policy(self):
        for path in ("*.bsp", "games/*/maps/fake.bsp", "../foo", "/absolute.bin", "games//asset.bin", "."):
            with self.subTest(path=path), self.assertRaises(PolicyError):
                load_policy(json.dumps({"schema": 1, "largeBlobExceptions": [
                    {"path": path, "maxBytes": LARGE_BLOB + 100, "reason": "invalid wildcard/escape"}]}))
        valid = load_policy(json.dumps({"schema": 1, "largeBlobExceptions": [
            {"path": "games/driftline/maps/drift.bsp", "maxBytes": LARGE_BLOB + 2,
             "reason": "production BSP"}]}))
        self.assertEqual(valid["games/driftline/maps/drift.bsp"][0], LARGE_BLOB + 2)


if __name__ == "__main__":
    unittest.main()
