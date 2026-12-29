import json,tempfile,shutil,unittest
from pathlib import Path
from PIL import Image
from stage_industrial_surfaces import validate,SOURCE
class SharedSurfaces(unittest.TestCase):
    def test_only_allowed_assets_and_all_masks(self):
        validate()
        m=json.loads((SOURCE/'materials.json').read_text())
        for key,name in m.items():
            if not isinstance(name,str):continue
            with Image.open(SOURCE/name) as tile:tile.verify()
            if key.startswith(('lights/','andromeda-lamp/')) and not key.endswith('-emit'):
                with Image.open(SOURCE/m[key+'-emit']) as im:
                    self.assertEqual(im.getextrema()[0][0],0);self.assertGreater(im.getextrema()[0][1],75)
        for k in ('edge','sill','rust','cargo','trench','joint'):
            key='andromeda-trim/'+k;self.assertEqual(m['samplers'][key],['repeat','clamp'])
            with Image.open(SOURCE/m[key]) as im:self.assertEqual(im.size,(256,32 if k=='joint' else 64))
        with Image.open(SOURCE/m['industrial/service-panels']) as atlas:
            alpha=atlas.getchannel('A')
            for i in range(4):
                c,r=i%2,i//2
                self.assertEqual(alpha.crop((c*256,r*256,(c+1)*256,(r+1)*256)).getextrema(),(0,255) if i<2 else (255,255))
    def test_tamper_fails_validation(self):
        with tempfile.TemporaryDirectory() as t:
            src=Path(t)/'src';shutil.copytree(SOURCE,src);(src/'deck-bridge.jpg').write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError,'checksum'):validate(src)
if __name__=='__main__':unittest.main()
