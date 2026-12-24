#!/usr/bin/env python3
"""Compare only actual native captures, never synthesize their contents."""
import sys
from pathlib import Path
from PIL import Image,ImageChops
root=Path(sys.argv[1])
for hour in ('midnight','noon'):
    before=Image.open(root/hour/'before.png').convert('RGB')
    after=Image.open(root/hour/'after.png').convert('RGB')
    assert before.size==after.size==(1280,720)
    delta=ImageChops.difference(before,after)
    pairs=list(zip(before.getdata(),after.getdata()))
    changed=[(a,b) for a,b in pairs if max(abs(x-y) for x,y in zip(a,b))>4]
    gains=sum(sum(b)>sum(a)+8 for a,b in changed)
    print(hour,'changed',len(changed),'of',len(pairs),'brightened',gains,'difference bounds',delta.getbbox())
    if hour=='noon':
        assert len(changed)==0,'Noon must not change under sign uniform toggle'
    else:
        assert 32<=len(changed)<.045*len(pairs),'Emission missing or spans too much of scene'
        assert gains>=.85*len(changed),'Expected selective brightening, not broad grade change'
