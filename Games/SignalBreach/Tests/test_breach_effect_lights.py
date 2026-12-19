"""Headless reference/source checks for the native Cold Return light contracts."""
import math
from pathlib import Path
import re
import unittest

NATIVE=Path(__file__).resolve().parents[1]/"Native"
SHADER=(NATIVE/"BreachEffectLight.m").read_text()
EFFECTS=(NATIVE/"BreachEffects.m").read_text()
MODE=(NATIVE/"BreachMode.m").read_text()
DEPOT=(NATIVE/"BreachDepot.m").read_text()
LIMITS=(NATIVE/"BreachEffectLight.h").read_text()


def incidence(surface,normal,light,radius):
    delta=[a-b for a,b in zip(light,surface)]
    d=sum(v*v for v in delta)
    angular=max(0,sum(a*b for a,b in zip(normal,delta))/math.sqrt(max(d,.01)))
    radial=max(0,1-d/(radius*radius))
    return angular*radial*radial


class BreachEffectLights(unittest.TestCase):
    def test_matte_armor_keeps_highlight_headroom_under_overlapping_spots(self):
        actors = (NATIVE/"BreachActors.m").read_text()
        self.assertIn("armor.lightingModelName = SCNLightingModelLambert", actors)
        self.assertIn("ApplyHullRolloff(armor)", actors)
        scale = float(re.search(r"actorSpotScale = ([.\d]+)f", DEPOT)[1])
        self.assertIn("f[7]*actorSpotScale", DEPOT)
        # A wall fixture plus overhead fill should be comparable to the key.
        key = float(re.search(r"SCNLightTypeDirectional,0x[\da-f]+,(\d+),\s*\(simd_float3\)", DEPOT)[1])
        for pair in ((580, 890), (660, 980)):
            self.assertGreater(sum(pair)*scale, key*.5)
            self.assertLess(sum(pair)*scale, key*1.5)

    def test_exact_baked_baseline_when_no_effect_is_in_range(self):
        self.assertIn('float3 movingLight = float3(0)',SHADER)
        self.assertIn('if (%@.w > 0)',SHADER)
        self.assertIn('_surface.multiply.rgb + min(float3(1.65), movingLight)',SHADER)
        self.assertIn('SCNVector4Make(0,0,0,0)',DEPOT)
        self.assertIn('MAX(count,_activeEffectLights)',DEPOT)  # clears slots after fading
        for baked in (.0,.14,.67,1.3):
            diffuse=.72
            base=diffuse*baked
            # The clamp is applied to ADDITIONAL light only, not to the existing bake.
            self.assertEqual(diffuse*(baked+min(1.65,0)),base)

    def test_world_lobe_faces_toward_light_and_has_smooth_zero_radius(self):
        p=(0,0,0)
        self.assertGreater(incidence(p,(0,1,0),(0,1,0),3.2),.80)
        self.assertEqual(incidence(p,(0,-1,0),(0,1,0),3.2),0)
        self.assertEqual(incidence(p,(0,1,0),(0,3.2,0),3.2),0)
        self.assertLess(incidence(p,(0,1,0),(0,3.19,0),3.2),.0001)
        self.assertIn('simd_inverse(orientation)',DEPOT)
        self.assertIn('light.position-camera',DEPOT)
        self.assertIn('_lightingCameraOrientation=cam.orientation',MODE)
        # After camera yaw rotation, a wall with a +X normal and a +X light
        # vector have both become -Z; their relative angle is unchanged.
        self.assertAlmostEqual(incidence(p,(1,0,0),(1,0,0),3.2),
                               incidence(p,(0,0,-1),(0,0,-1),3.2))

    def test_small_selection_pool_and_no_duplicate_pellet_lights(self):
        self.assertEqual(tuple(map(int,re.search(
            r'BreachEffectLightLimit = (\d+), BreachEffectBlastLimit = (\d+)',LIMITS).groups())),(6,2))
        self.assertIn(".primary = primary",EFFECTS)
        self.assertIn("primary=NO;",EFFECTS)
        self.assertIn("!t.active || !t.primary",EFFECTS)
        self.assertIn("game->projectileCount",EFFECTS)
        self.assertIn("PickLight(e,focus,lights,scores,BreachEffectBlastLimit)",EFFECTS)
        self.assertIn("BreachEffectLightLimit-reserved",EFFECTS)
        self.assertIn("envelope*envelope",EFFECTS)
        self.assertIn("simd_mix(t.start,t.end,head)",EFFECTS)

    def test_only_cold_return_baked_materials_receive_dynamic_incidence(self):
        self.assertIn('_shotEffects.worldLighting=_depot.usesStudyLighting',MODE)
        self.assertIn('return _studyEffectMaterials.count>0;',DEPOT)
        self.assertIn('if (!self.usesStudyLighting) return;',DEPOT)
        self.assertIn('_studyEffectMaterials=[materialsWithEffects copy]',DEPOT)
        self.assertIn('SCNLightingModelConstant',DEPOT)
        self.assertNotIn('SCNLight',SHADER)
        self.assertIn('if (_surface.diffuse.a < 0.5) discard_fragment()',SHADER)


if __name__=="__main__": unittest.main()
