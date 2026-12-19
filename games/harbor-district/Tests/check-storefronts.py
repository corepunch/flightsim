"""Verify the mapping from measured source pixels to complete street bays."""
import csv
from pathlib import Path
from PIL import Image

root = Path(__file__).resolve().parents[1]
kit = root.parents[1]/'plugins/buildings'
sheets = kit/'art/building-sheets'
tools = root/'Tools/Textures'


def rows(path):
    with path.open() as stream:
        return list(csv.DictReader(stream))


def check_photos():
    names = set()
    for name in ('street','shops','narrow','wide','fronts','docks'):
        source = 'ground-floors' if name=='street' else name
        raw = rows(tools/(source+'.csv'))
        cells = rows(sheets/(name+'.csv'))
        assert len(raw)==len(cells)
        for row,cell in zip(raw,cells):
            key = row['file']
            assert key not in names
            names.add(key)
            for field in ('file','kind','trades','sign'):
                assert row.get(field,'')==cell[field], key
            with Image.open(kit/'textures/architecture'/(key+'.jpg')) as image:
                image.load()
                w,h = image.size
            l,t,r,b = map(int,row['bounds'].split(':'))
            assert 0<=l<r and 0<=t<b
            if row.get('sign'):
                assert (w,h) in ((256,256),(512,256))
                assert abs((r-l)/(b-t)-w/h)<0.05, key
            for field in ('outer','opening'):
                coords = []
                for i,value in enumerate(filter(None,row[field].split(':'))):
                    start,end,span = (l,r,w) if i%2==0 else (t,b,h)
                    assert start<=int(value)<=end, key
                    coords.append(str(round((int(value)-start)*(span/(end-start)))))
                assert ':'.join(coords)==cell[field], key


if __name__=='__main__':
    check_photos()
