"""Headless reference/source checks for the native Cold Return light contracts."""
import math
from pathlib import Path
import re
import unittest

NATIVE=Path(__file__).resolve().parents[1]/"cgame"
SHADER=(NATIVE/"BreachEffectLight.m").read_text()
MODE=(NATIVE/"BreachTacticsMode.m").read_text()
DEPOT=(NATIVE/"BreachDepot.m").read_text()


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

    def test_overhead_keys_and_emissive_guides(self):
        self.assertIn("(simd_float3){-M_PI_2,0,0}",DEPOT)
        self.assertIn('hasPrefix:@"andromeda-lamp/guide-"',DEPOT)
        self.assertIn('FSGameProviderIdentifier(@"world")', DEPOT)
        self.assertIn('material.multiply.mappingChannel=1', (NATIVE.parents[2]/'plugins/bsp/render/BSPGeometry.m').read_text())
        self.assertIn('BreachBakedSurfaceShader(grille,range)',DEPOT)
        # Spatial batches share the same static material. Configure each real
        # binding once; checking only the first material in each node no
        # longer covers multi-material geometry or the shared BSP registry.
        self.assertIn('WorldEnumerateStaticMaterials(_levelRenderer,',DEPOT)
        self.assertIn('if (!m.multiply.contents) return;',DEPOT)
        provider=(NATIVE.parents[2]/'plugins/bsp/render/BSPWorld.m').read_text()
        self.assertIn('[_bindings enumerateMaterials:visitor]',provider)
        self.assertIn('DepotEnableEffects(m,[roles[m.name] isEqual:@"industrial/service-panels"],1,plan[@"propPaint"][m.name],materialsWithEffects)',DEPOT)

    def test_no_extra_light_when_no_effect_is_in_range(self):
        self.assertIn('float3 movingLight = float3(0)',SHADER)
        self.assertIn('if (effectPosition.w > 0)',SHADER)
        self.assertIn('_surface.multiply.rgb * %.6f + min(float3(1.65), movingLight)',SHADER)
        self.assertIn('SCNVector4Make(0,0,0,0)',DEPOT)
        self.assertIn('if (!active && !_effectActive) return;',DEPOT)  # clear the last pulse once

    def test_world_lobe_faces_toward_light_and_has_smooth_zero_radius(self):
        p=(0,0,0)
        self.assertGreater(incidence(p,(0,1,0),(0,1,0),3.2),.80)
        self.assertEqual(incidence(p,(0,-1,0),(0,1,0),3.2),0)
        self.assertEqual(incidence(p,(0,1,0),(0,3.2,0),3.2),0)
        self.assertLess(incidence(p,(0,1,0),(0,3.19,0),3.2),.0001)
        self.assertIn('simd_inverse(orientation)',DEPOT)
        self.assertIn('light.position-camera',DEPOT)
        self.assertIn('orientation:_shownCamera.orientation',MODE)
        # After camera yaw rotation, a wall with a +X normal and a +X light
        # vector have both become -Z; their relative angle is unchanged.
        self.assertAlmostEqual(incidence(p,(1,0,0),(1,0,0),3.2),
                               incidence(p,(0,0,-1),(0,0,-1),3.2))

    def test_shot_pulse_fades_with_the_tactical_tracer(self):
        self.assertIn('_pulseLight=(BreachEffectLight){.position=origin',MODE)
        self.assertIn('_pulseLight.position=position;',MODE)
        self.assertIn('_impactTime/_pulseDuration',MODE)
        self.assertIn('BreachBulletWallImpact(&bullet',MODE)
        self.assertIn('if (!round->hit && !bullet->wallImpact) return;',MODE)
        self.assertIn('pulse.energy*=envelope*envelope;',MODE)
        self.assertIn('updateEffectLight:pulse',MODE)
        self.assertIn('BOOL active=light.energy>0;',DEPOT)
        self.assertIn('_effectActive=active;',DEPOT)

    def test_only_cold_return_baked_materials_receive_dynamic_incidence(self):
        self.assertIn('_bspEffectMaterials=[materialsWithEffects copy]',DEPOT)
        self.assertIn('SCNLightingModelConstant',DEPOT)
        self.assertNotIn('SCNLight',SHADER)
        self.assertIn('if (_surface.diffuse.a < 0.5) discard_fragment()',SHADER)


if __name__=="__main__": unittest.main()
