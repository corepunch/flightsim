"""Verify the mapping from measured source pixels to complete street bays."""
import json
from pathlib import Path
from PIL import Image

root = Path(__file__).resolve().parents[1]
kit = root.parents[1]/'plugins/buildings'


def check_photos():
    raw = json.loads((kit/'art/building-sheets/photo-records.json').read_text())['storefronts']
    bays = json.loads((kit/'textures/catalog.json').read_text())['bays']
    names = [row['name'] for row in raw]
    assert len(set(names))==len(names) and names==[bay['name'] for bay in bays]
    for row,bay in zip(raw,bays):
        key = row['name']
        assert bay['kind']==row['kind'] and bay['source']==row['source']+('.jpg' if row.get('packedSurvey') else '.png'), key
        assert [{k:v for k,v in m.items() if k!='edgeRGB'} for m in bay['features']]==row['features'], key
        with Image.open(kit/'textures'/(key+'.jpg')) as image:
            image.load()
            w,h = image.size
        assert bay['size']==[w,h], key
        l,t,r,b = row['bounds']
        assert 0<=l<r and 0<=t<b, key

        def calibrated(field):
            x0,y0,x1,y1 = row[field]
            assert l<=x0<x1<=r and t<=y0<y1<=b, (key,field)
            return [round((x0-l)*(w/(r-l))),round((y0-t)*(h/(b-t))),
                    round((x1-l)*(w/(r-l))),round((y1-t)*(h/(b-t)))]

        opening = calibrated('opening')
        x0,y0,x1,y1 = opening
        assert 0<=x0<x1<=w and 0<=y0<y1<=h, key
        if bay['kind']=='shop':
            assert bay['glass']==opening and bay['frame']==calibrated('outer'), key
            assert 3<x0<x1<w-2 and 3<y0<y1<h-4, key
            left,top,right,bottom = bay['frame']
            assert 0<=left<x0-3 and x1<right<=w and 0<=top<y0-1 and y1+2<bottom<=h, key
            assert bay['aspect']==w/h and bay['trades']==row['trades'], key
        else:
            assert bay['opening']==opening and 'glass' not in bay and 'aspect' not in bay, key


if __name__=='__main__':
    check_photos()
