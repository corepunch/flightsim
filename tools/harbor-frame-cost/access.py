"""Audit the candidate on the exact in-memory Dijkstra rows of this city."""
from pathlib import Path
p=Path('games/harbor-district/cgame/HPedestrians.m')
s=p.read_text()
needle='        HWalkStoreAccess(packed.mutableBytes,packed.length,d,n);'
assert s.count(needle)==1
p.write_text(s.replace(needle,needle+r'''
        if(getenv("QA_ACCESS")) {
            NSUInteger reached=0;
            for(NSUInteger check=0;check<n;++check){
                uint16_t ref=isfinite(d[check])?(uint16_t)ceilf(d[check]*100.f):UINT16_MAX;
                if(ref!=HWalkAccessAt(packed.bytes,packed.length,n,check))abort();
                reached+=ref!=UINT16_MAX;
            }
            printf("ACCESS checked=%lu reached=%lu dense=%lu packed=%lu\n",n,reached,n*sizeof(uint16_t),packed.length);
        }'''))
