"""Rectify generated sheets into equal, independently filterable cells."""
import json
from pathlib import Path
import sys
from PIL import Image

tools = Path(__file__).resolve().parent
output = tools.parents[3]/'plugins/buildings/art/building-sheets'
families = ('poor','mid','rich','industrial')
photos = json.loads((output/'photo-records.json').read_text())


def axis(intervals, limit):
    spans = [tuple(map(int,p.split(':'))) for p in intervals.split()]
    assert all(0<a<b<limit for a,b in spans)
    gaps = sorted(c-b for (_,b),(c,_) in zip(spans,spans[1:]))
    assert gaps[0]>0
    opening = sorted(b-a for a,b in spans)[len(spans)//2]
    gap = gaps[len(gaps)//2]
    # Centre every opening on a 128 px bay. Keep masonry above and below
    # every window, even where the sheet's row divider drifted off centre.
    margin = max(16,round(64*gap/(gap+opening)))
    knots = [(0,spans[0][0]-gap/2)]
    for i,(a,b) in enumerate(spans):
        knots.extend([(128*i+margin,a),(128*(i+1)-margin,b)])
    knots.append((128*len(spans),spans[-1][1]+gap/2))
    assert 0<=knots[0][1] and knots[-1][1]<=limit
    return margin,knots


def rectify(image, knots):
    result = Image.new('RGB',(knots[-1][0],image.height))
    for (u,a),(v,b) in zip(knots,knots[1:]):
        box = (a,0,b,image.height)
        result.paste(image.resize((v-u,image.height),Image.Resampling.LANCZOS,box=box),(u,0))
    return result.transpose(Image.Transpose.TRANSPOSE)


def elevations(files):
    for family,path in zip(families,files):
        image = Image.open(path).convert('RGB')
        sheet = Image.new('RGB',(1024,1024))
        rows = [r for r in photos['facades'] if r.get('family')==family]
        assert len(rows)==8
        for i,row in enumerate(rows):
            left,x = axis(row['sourceColumns'],image.width)
            head,y = axis(row['sourceRows'],image.height)
            tile = rectify(rectify(image,x),y)
            assert tile.size==(256,512)
            sheet.paste(tile,(i%4*256,i//4*512))
            assert (left,head)==(row['left'],row['head']), row['name']
        sheet.save(output/(family+'.png'))


def ground(path, name, columns, rows, width, height):
    image = Image.open(path).convert('RGB')
    sheet = Image.new('RGB',(columns*width,rows*height))
    entries = [row for row in photos['storefronts'] if row['source']==name]
    assert len(entries)==columns*rows
    for i,row in enumerate(entries):
        box = row['bounds']
        assert 0<=box[0]<box[2]<=image.width and 0<=box[1]<box[3]<=image.height
        tile = image.crop(box)
        sheet.paste(tile.resize((width,height),Image.Resampling.LANCZOS),(i%columns*width,i//columns*height))
    sheet.save(output/(name+'.png'))


def windows(path):
    image = Image.open(path).convert('RGB')
    # The source has taller sash windows than industrial panes.
    xs = (0,156,313,470,627,784,941,1097,1254)
    ys = (0,183,366,522,679,836,993,1124,1254)
    sheet = Image.new('RGB',(1024,1024))
    for j,(t,b) in enumerate(zip(ys,ys[1:])):
        for i,(l,r) in enumerate(zip(xs,xs[1:])):
            window = image.crop((l+2,t+2,r-2,b-2))
            sheet.paste(window.resize((128,128),Image.Resampling.LANCZOS),(i*128,j*128))
    sheet.save(output/'windows.png')


if __name__=='__main__':
    if len(sys.argv)!=10:
        sys.exit('Usage: import-building-sheets.py poor mid rich industrial street windows shops narrow wide')
    output.mkdir(parents=True,exist_ok=True)
    elevations(sys.argv[1:5])
    ground(sys.argv[5],'street',2,4,512,256)
    windows(sys.argv[6])
    ground(sys.argv[7],'shops',4,8,256,128)
    ground(sys.argv[8],'narrow',4,4,256,256)
    ground(sys.argv[9],'wide',4,4,512,256)
