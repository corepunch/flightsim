"""Verify the brush materials that q3map2 sees at bake time."""
from pathlib import Path
import re
import tempfile
import unittest

from compile_q3_world import stage_game, write_map
from compile_world import box_faces


class CollisionShaders(unittest.TestCase):
    def test_invisible_proxies_pass_light_and_keep_their_collision_masks(self):
        faces = [[(*v, *uv) for v, uv in zip(face, ((0, 0), (1, 0), (0, 1)))]
                 for face in box_faces((0, 0, 0), (1, 1, 1))]
        for kind in ('solidclip', 'playerclip', 'collisionOnly'):
            with self.subTest(kind=kind), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                solid = dict(material='steel', faces=faces)
                world = dict(solids=[solid], start=(2, 1, 1), lights=[])
                if kind == 'collisionOnly':
                    solid['collisionOnly'] = True
                else:
                    world['clip_boxes'] = [dict(kind=kind, min=(3, 0, 0), max=(4, 1, 1))]
                write_map(world, root/'world.map')
                stage_game(world, root/'textures', root)
                name = '_playerclip' if kind == 'playerclip' else '_solidclip'
                self.assertEqual((root/'world.map').read_text().count('depot/' + name), 6)
                shader = (root/'scripts/depot.shader').read_text()
                block = shader.split('textures/depot/' + name + '\n', 1)[1].split('}', 1)[0]
                flags = set(re.findall(r'surfaceparm\s+(\w+)', block))
                mask = 'playerclip' if kind == 'playerclip' else 'trans'
                self.assertEqual(flags, {'nodraw', 'nolightmap', mask})
                steel = shader.split('textures/depot/steel\n', 1)[1].split('}', 1)[0]
                self.assertNotIn('surfaceparm trans', steel)


if __name__ == '__main__':
    unittest.main()
