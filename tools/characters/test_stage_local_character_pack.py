import json
import plistlib
import struct
import tempfile
import unittest
from pathlib import Path
from stage_local_character_pack import checked_clips, digest, stage


class StageTests(unittest.TestCase):
    def make_inputs(self, root):
        bind = struct.pack("<16d", 1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1)
        pose = {"frames":[bind,bind],"fps":20,"duration":.1,"loop":True}
        gait = {**pose,"distanceMetresPerCycle":1.,"stancePhase":0.,"contactPhases":[0.,.5]}
        rig = {"privateLocalOnly":True,"names":["root"],"parents":[-1],"bindWorld":bind,
               "clips":{"idle":pose,"walk":gait,"run":gait}}
        model = {"privateLocalOnly":True,"names":["root"],"parents":[-1],
                 "rawPoseWorld":{"bind":bind,"idle-00":bind},
                 "vertexCount":3,"triangleCount":1,"starts":struct.pack("<4I",0,1,2,3),
                 "records":struct.pack("<I7f",0,1,0,0,0,0,1,0)*3,"uv":bytes(24),"rawToScene":bind,
                 "elements":[{"triangles":struct.pack("<3I",0,1,2)}],
                 "cpuPositions":{"bind":b"not runtime"}}
        def put(filename, doc):
            raw = plistlib.dumps(doc, fmt=plistlib.FMT_BINARY)
            (root/filename).write_bytes(raw)
            return {"path":filename,"sha256":digest(raw)}
        plan = {"schema":1,"privateLocalOnly":True,"comparisonOnly":True,
                "rigs":{"one":{**put("rig.plist",rig),"family":"demo"}},
                "profiles":{"one":{**put("model.plist",model),"rig":"one","height":1.88,
                                    "doubleSided":False}},
                "appearances":{"player":{"family":"demo","variants":["one"]}}}
        filename = root/"plan.json"
        filename.write_text(json.dumps(plan))
        return filename, model, plan

    def test_support_metadata(self):
        clip = dict(frames=[bytes(128)]*2, fps=30, duration=2/30, loop=True, continuousGroundContact=True)
        checked_clips({"walk": dict(clip, distanceMetresPerCycle=1., stancePhase=0., contactPhases=[0.,.5])}, 1)
        for override in (dict(loop=False,duration=1/30), dict(continuousGroundContact=1)):
            with self.assertRaises(ValueError):
                checked_clips({"idle": dict(clip, **override)}, 1)
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            plan, model, recipe = self.make_inputs(root)
            model["elements"][0]["groundSupport"] = "yes"
            data = plistlib.dumps(model, fmt=plistlib.FMT_BINARY)
            (root/"model.plist").write_bytes(data)
            recipe["profiles"]["one"]["sha256"] = digest(data)
            plan.write_text(json.dumps(recipe))
            with self.assertRaisesRegex(ValueError, "support"):
                stage(plan, root/"bad-support")

    def test_explicit_loop_endpoint(self):
        clip = dict(frames=[bytes(128)]*3, fps=30, duration=2/30, loop=True, includesLoopEnd=True)
        checked_clips({"idle": clip}, 1)
        for override in (dict(loop=False), dict(includesLoopEnd=1), dict(duration=3/30)):
            with self.assertRaises(ValueError):
                checked_clips({"idle": {**clip, **override}}, 1)

    def test_shared_rig_across_families(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            plan, _, recipe = self.make_inputs(root)
            recipe["rigs"]["one"].pop("family")
            recipe["profiles"]["one"]["family"] = "demo"
            recipe["profiles"]["other"] = dict(recipe["profiles"]["one"], family="other")
            recipe["appearances"]["other"] = dict(family="other", variants=["other"])
            plan.write_text(json.dumps(recipe))
            result = stage(plan, root/"out")
            self.assertEqual(len(result["rigs"]), 1)
            self.assertEqual(result["profiles"]["other"]["family"], "other")
            recipe["rigs"]["one"]["family"] = "demo"
            plan.write_text(json.dumps(recipe))
            with self.assertRaises(ValueError):
                stage(plan, root/"mismatch")

    def test_exact_mesh_and_shared_clip(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);plan, source, _ = self.make_inputs(root)
            output=root/"out";manifest=stage(plan,output)
            self.assertEqual(len(manifest["rigs"]),1)
            raw=(output/manifest["profiles"]["one"]["file"]).read_bytes()
            self.assertEqual(digest(raw),manifest["profiles"]["one"]["sha256"])
            model=plistlib.loads(raw)
            for key in ("starts","records","uv","rawToScene","names","parents"):
                self.assertEqual(model[key],source[key])
            self.assertNotIn("rawPoseWorld",model)
            self.assertNotIn("cpuPositions",model)
            self.assertEqual(model["elements"][0]["doubleSided"],False)
            self.assertEqual((output.stat().st_mode & 0o777),0o700)
            with self.assertRaises(ValueError):
                stage(plan,output)

    def test_invalid_source_rows_never_stage(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);plan, source, recipe=self.make_inputs(root)
            for i, patch in enumerate((
                {"records":struct.pack("<I7f",1,1,0,0,0,0,1,0)*3},
                {"records":struct.pack("<I7f",0,.5,0,0,0,0,1,0)*3},
                {"starts":struct.pack("<4I",0,1,1,3)},
                {"elements":[{"triangles":struct.pack("<3I",0,1,3)}]},
                {"uv":struct.pack("<6f",0,0,0,0,float("nan"),0)},
            )):
                raw=plistlib.dumps({**source,**patch},fmt=plistlib.FMT_BINARY)
                (root/"model.plist").write_bytes(raw)
                recipe["profiles"]["one"]["sha256"]=digest(raw)
                plan.write_text(json.dumps(recipe))
                with self.assertRaises(ValueError):
                    stage(plan,root/f"invalid-{i}")
                self.assertFalse((root/f"invalid-{i}").exists())

    def test_missing_action_set_and_gait_fields(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);plan,_,recipe=self.make_inputs(root)
            recipe["appearances"]["player"]["actionSet"]="missing"
            plan.write_text(json.dumps(recipe))
            with self.assertRaises(ValueError):
                stage(plan,root/"missing-action-set")
            recipe["appearances"]["player"].pop("actionSet")
            doc=plistlib.loads((root/"rig.plist").read_bytes())
            doc["clips"]["walk"].pop("distanceMetresPerCycle")
            raw=plistlib.dumps(doc,fmt=plistlib.FMT_BINARY)
            (root/"rig.plist").write_bytes(raw)
            recipe["rigs"]["one"]["sha256"]=digest(raw)
            plan.write_text(json.dumps(recipe))
            with self.assertRaises(ValueError):
                stage(plan,root/"missing-gait")

    def test_complete_semantic_motion_family(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);plan,_,recipe=self.make_inputs(root)
            rig=plistlib.loads((root/"rig.plist").read_bytes())
            rig["motionSets"]={"fitted-coat":{"idle":rig["clips"]["idle"]}}
            raw=plistlib.dumps(rig,fmt=plistlib.FMT_BINARY)
            (root/"rig.plist").write_bytes(raw)
            recipe["rigs"]["one"]["sha256"]=digest(raw)
            recipe["profiles"]["one"]["motionSet"]="fitted-coat"
            plan.write_text(json.dumps(recipe))
            manifest=stage(plan,root/"selected")
            self.assertEqual(manifest["profiles"]["one"]["motionSet"],"fitted-coat")
            recipe["profiles"]["one"]["motionSet"]="missing"
            plan.write_text(json.dumps(recipe))
            with self.assertRaises(ValueError):
                stage(plan,root/"missing-motion")
            recipe["profiles"]["one"]["motionSet"]="fitted-coat"
            rig["motionSets"]["fitted-coat"]["punch"]=rig["clips"]["idle"]
            raw=plistlib.dumps(rig,fmt=plistlib.FMT_BINARY)
            (root/"rig.plist").write_bytes(raw)
            recipe["rigs"]["one"]["sha256"]=digest(raw)
            plan.write_text(json.dumps(recipe))
            with self.assertRaises(ValueError):
                stage(plan,root/"invalid-family")

    def test_bad_checksum_and_repo_destination(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);plan,_,_ = self.make_inputs(root)
            (root/"model.plist").write_bytes(b"corrupt")
            with self.assertRaises(ValueError):
                stage(plan,root/"bad")
            self.assertFalse((root/"bad").exists())
            (root/".git").mkdir()
            with self.assertRaises(ValueError):
                stage(plan,root/"repo-output")


if __name__ == "__main__":
    unittest.main()
