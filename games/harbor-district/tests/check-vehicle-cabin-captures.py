"""Measure actual native paired camera images; never synthesize replacements."""
from PIL import Image,ImageChops,ImageDraw
from pathlib import Path
import sys
root=Path(sys.argv[1])
pairs=[]
for a in sorted(root.glob('*-before.png')):
    b=a.with_name(a.name.replace('-before.png','-after.png'))
    assert b.exists(),b
    before=Image.open(a).convert('RGB');after=Image.open(b).convert('RGB')
    assert before.size==after.size==(940,620)
    delta=ImageChops.difference(before,after)
    values=[max(p) for p in delta.getdata()]
    n=sum(v>3 for v in values);peak=max(values)
    mask=delta.convert('L').point(lambda k:255 if k>2 else 0)
    print(a.stem,n,'pixels delta>3',round(100*n/len(values),3),'percent, max',peak,'bbox',mask.getbbox())
    # Native before/after must show actual visible scene difference.
    assert n>=100 and peak>5,(a,n,peak)
    pairs.append((a.name.replace('-before.png',''),before,after))
assert len(pairs)==10
sheet=Image.new('RGB',(960,len(pairs)*344),'#222b31');draw=ImageDraw.Draw(sheet)
for i,(name,a,b) in enumerate(pairs):
    y=i*344
    draw.text((8,y+5),name+' | before',fill='white')
    draw.text((488,y+5),name+' | after',fill='white')
    sheet.paste(a.resize((470,310)),(5,y+24));sheet.paste(b.resize((470,310)),(485,y+24))
sheet.save(root/'cabin-contact.jpg',quality=90)
print('PASS: all ten actual matched camera pairs have visible pixel differences. Inspect contact sheet to judge aesthetic quality.')
