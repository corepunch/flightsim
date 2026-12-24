"""Original pressure-deck lettering. Fixed outlines: no OS font substitution."""
from PIL import Image,ImageDraw
# Pen coordinates use a 4x7 grid. Hyphens separate strokes; diagonal terminal
# cuts, counters and crossbars remain clear on a three-metre in-world plaque.
STROKES={
 'A':'07 02 20 42 47-04 44','B':'07 00 30 41 43 34 04-34 45 46 37 07',
 'C':'41 30 10 01 06 17 37 46','D':'00 30 42 45 27 07 00',
 'E':'40 00 07 47-04 34','F':'07 00 40-04 34','G':'41 30 10 01 06 17 37 46 44 24',
 'H':'00 07-40 47-04 44','I':'00 40-20 27-07 47','J':'10 40 46 37 17 06',
 'K':'00 07-40 04-13 47','L':'00 07 47','M':'07 00 23 40 47',
 'N':'07 00 47 40','O':'10 30 41 46 37 17 06 01 10','P':'07 00 30 41 43 34 04',
 'Q':'10 30 41 46 37 17 06 01 10-24 47','R':'07 00 30 41 43 34 04-24 47',
 'S':'41 30 10 01 03 14 34 45 46 37 17 06','T':'00 40-20 27',
 'U':'00 06 17 37 46 40','V':'00 04 27 44 40','W':'00 07 24 47 40',
 'X':'00 47-40 07','Y':'00 24 40-24 27','Z':'00 40 07 47',
 '0':'10 30 41 46 37 17 06 01 10-12 35','1':'02 20 27-07 47',
 '2':'01 10 30 41 43 04 07 47','3':'00 30 41 43 34 14-34 45 46 37 07',
 '4':'30 03 04 44-30 37','5':'40 00 03 33 44 46 37 07',
 '6':'30 10 01 06 17 37 46 44 33 03','7':'00 40 17','8':'10 30 41 42 33 13 02 01 10-13 04 06 17 37 46 44 33',
 '9':'40 10 01 03 14 44-40 46 37 17'}
def sign(label):
 S=3;w,h=512,128
 im=Image.new('RGB',(w*S,h*S),(16,27,34));d=ImageDraw.Draw(im)
 def rect(x0,y0,x1,y1,color):d.rectangle((x0*S,y0*S,x1*S,y1*S),fill=color)
 rect(0,0,511,2,(93,113,113));rect(0,124,511,127,(5,9,12))
 rect(8,12,17,115,(217,158,78));rect(21,12,24,115,(67,88,89))
 # An average long label still occupies 54+ source pixels vertically at master
 # resolution. Shorter labels share the same x-height, rather than tiny marks.
 advance=5.8;span=sum(3.2 if c==' ' else advance for c in label)-1.8
 scale=min(11.25,441/(span+.90));weight=.69*scale*S
 x=(35+(464-span*scale)/2)*S; top=(h-7*scale)/2*S
 for c in label:
  if c==' ':x+=3.2*scale*S;continue
  for seg in STROKES[c].split('-'):
   pts=[(round(x+int(p[0])*scale*S),round(top+int(p[1])*scale*S)) for p in seg.split()]
   d.line(pts,fill=(227,239,231),width=round(weight),joint='curve')
  x+=advance*scale*S
 return im.resize((w,h),Image.Resampling.LANCZOS)


# Placements, not geometry: the legacy Sign has a 2.55 m pole; its origin is
# the foot of the support. WallSign instead has a 9 cm half-depth backplate.
# Mount the main wayfinders to real pressure bulkheads outside the clear gates.
WALL_MARKERS = {
    'freeport': {'CREW MESS':(-5.7,3.8,23.71,3.141593), 'GALLEY':(5.7,3.8,23.71,3.141593), 'FREE PORT':(0,3.83,9.71,3.141593)},
    'helix': {'HELIX LAB':(0,3.95,9.71,3.141593)},
    'sluice': {'FILTER DECK':(0,2.4,25.71,3.141593), 'SLUICE':(0,3.83,9.71,3.141593)},
    'cinder': {'FURNACE FLOOR':(-18,3.96,25.71,3.141593), 'CINDER YARD':(0,3.83,7.71,3.141593)},
    'drift': {'DRIFT STATION':(0,4.52,47.71,3.141593), 'CUSTOMS':(-9.3,2.65,60.29,0)},
    'ship': {'FLIGHT DECK':(-3.10,2.20,14.91,3.141593)},
}

def mount(world, label, intended, yaw):
    plaque=WALL_MARKERS.get(world,{}).get(label)
    if plaque:
        return 'WallSign',list(plaque[:3]),plaque[3]
    x,_,z=intended
    # The market sign used to originate inside the terminal's 1.8 m volume.
    # Put the freestanding post next to the till, not inside it.
    if label=='EXCHANGE': x-=2.25
    floor=1.2 if world=='drift' and label=='LOUNGE' else 0.
    return 'Sign',[x,floor,z],yaw
