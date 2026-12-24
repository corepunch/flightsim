"""Source-only synthetic compile tests; no native scene/actor corpus."""
import struct,zlib,base64,json
from pathlib import Path
import numpy as np,sys
sys.path.insert(0,str(Path(__file__).resolve().parents[3]/'plugins/city/tools/city/traffic'))
from resident_colors import _seeds,_pack,_unpack,_default,_mm,author_addresses,compile_colors
def graph(coords,edges,pads=()):
    raw=struct.pack('<4sIII',b'PWN1',len(coords),len(edges),0)+np.array(coords,'<f4').tobytes()+b''.join(struct.pack('<IIiB',a,b,-1,0)for a,b in edges)
    pad=zlib.compress(raw);return dict(randomIdentity='spatial-mm-v1',packed=base64.b64encode(pad[2:-4]).decode(),busQueuePads=list(pads))
def main():
    low=(-50,-50);coords=[(-20,0),(-14,0),(-8,0),(-2,0),(4,0)];g=graph(coords,[(0,1),(1,2),(2,3),(3,4)]);ids,xy,stamp=_seeds(g,low)
    C=np.array([1,3,2,1,0],'u1');t=dict(version=1,canonical='original-spatial-first-preference',palette=[f'base{i}'for i in range(11)],count=len(ids),seedLayout=stamp,packed=base64.b64encode(_pack(C)).decode())
    record=author_addresses(g,low,t);c=compile_colors(g,low,record);assert c['packed']==t['packed'] and c['seedLayout']==stamp
    g2=graph([(-26,0)]+coords,[(0,1),(1,2),(2,3),(3,4),(4,5)]);c2=compile_colors(g2,low,record);v=_unpack(c2['packed'],c2['count']);assert np.array_equal(v[1:],C)
    g3=graph(coords+[(5,1)],[(0,1),(1,2),(2,3),(3,4),(4,5)],[(4,5)]);assert compile_colors(g3,low,record)==c
    # A separately typed private exit on the SAME stop is not a new resident,
    # even if it is surveyed in a cell with a previously unoccupied address.
    g4=graph(coords+[(5,1),(24,17)],[(0,1),(1,2),(2,3),(3,4),(4,5),(3,6)],[(4,5)])
    g4['busExitPads']=[[4,6]];assert compile_colors(g4,low,record)==c
    for bad in ([[4,5]],[[6,6]],[[4,6],[4,7]],[[4]],{}):
        try:compile_colors({**g4,'busExitPads':bad},low,record)
        except (ValueError,TypeError):pass
        else:raise AssertionError(bad)
    for bad in (dict(rule='junk'),dict(count=record['count']+1),dict(addresses='abc!'),dict(palette=['bad'])):
        try:compile_colors(g,low,{**record,**bad})
        except (ValueError,TypeError,zlib.error):pass
        else:raise AssertionError(bad)
    print('PASS: exact 2-bit source round-trip, reindexed addresses stable, private bus leaves excluded, malformed metadata rejected.')
if __name__=='__main__':main()
