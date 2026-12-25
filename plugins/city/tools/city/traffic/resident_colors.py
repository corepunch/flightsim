"""Pack stable cloth colorways by permanent surveyed resident address.
Only a two-bit decorative class is cooked; canonical base cast, logical
resident population, routes and movement families are not altered.
"""
import base64,struct,zlib
import numpy as np
_REC=np.dtype([('x','<i4'),('z','<i4'),('cloth','u1')]);_MASK=0xffffffff
_RULE='survey-mm-cloth-v1';_CANONICAL='original-spatial-first-preference'
def _mm(xy):
    v=np.asarray(xy,'f4').astype('f8')*1000
    return np.where(v>=0,np.floor(v+.5),np.ceil(v-.5)).astype('<i4')
def _mix(x):
    x=np.asarray(x,dtype='u4');x=x^(x>>16);x*=np.uint32(0x7feb352d);x^=x>>15;x*=np.uint32(0x846ca68b);return x^(x>>16)
def _seeds(graph,low):
    if graph.get('randomIdentity')!='spatial-mm-v1':raise ValueError('Spatial resident origins required')
    d=zlib.decompress(base64.b64decode(graph['packed'],validate=True),-15)
    magic,n,e,places=struct.unpack_from('<4sIII',d)
    if magic!=b'PWN1' or len(d)!=16+8*n+e*13+places*5:raise ValueError('Invalid native pedestrian data')
    xy=np.frombuffer(d,'<f4',2*n,16).reshape((-1,2))
    E=np.frombuffer(d,dtype=[('a','<u4'),('b','<u4'),('signal','<i4'),('flags','u1')],count=e,offset=16+8*n)
    a,b,w=E['a'],E['b'],E['signal']
    if (a>=n).any() or (b>=n).any() or not np.isfinite(xy).all():raise ValueError('Invalid public path')
    active=np.zeros(n,bool);active[a]=active[b]=1;cross=np.zeros(n,bool);cross[a[w>=0]]=cross[b[w>=0]]=1
    # Appended private bus waiting leaves never create new logical residents.
    pads=graph.get('busQueuePads',[])
    if not isinstance(pads,list)or len(pads)>256 or len(pads)>=n:raise ValueError('Invalid private bus leaves')
    public=n-len(pads);seen_stops=set()
    for i,row in enumerate(pads):
        if not isinstance(row,(list,tuple))or len(row)!=2 or any(type(v)is not int for v in row):raise ValueError('Invalid private bus pair')
        stop,pad=row
        if not 0<=stop<public or stop in seen_stops or pad!=public+i:raise ValueError('Noncanonical private bus bay')
        seen_stops.add(stop)
    origin_stop=public
    if graph.get('visitOnly') is not None:
        from city.traffic.visit_tail import origin_limit
        origin_stop=origin_limit(d,graph['visitOnly'],public)
    ids=np.flatnonzero(active[:origin_stop]&~cross[:origin_stop])
    tile=np.floor((xy[ids]-np.asarray(low,'f4'))/np.float32(3.8)).astype('i4')
    _,first=np.unique(tile,axis=0,return_index=True);ids=np.sort(ids[first]);points=xy[ids].copy()
    stamp=2166136261
    for i,(px,pz)in zip(ids,points.view('<u4')):
        for v in(int(i),int(px),int(pz)):stamp=((stamp^v)*16777619)&_MASK
    mm=_mm(points)
    if len(np.unique(mm,axis=0))!=len(ids):raise ValueError('Ambiguous surveyed resident address')
    return ids,points,stamp
def _palette(palette):
    if not isinstance(palette,list)or len(palette)!=11 or any(not isinstance(x,str)or not x for x in palette)or len(set(palette))!=11 or 'player'in palette:raise ValueError('Unknown original civilian base list')
    return palette
def _default(mm):
    x,z=mm.view('<u4').T
    # A stable default for newly surveyed addresses, not a QA camera or
    # transient index; reviewed original addresses below are pinned explicitly.
    return (_mix(_mix(x^_mix(z^np.uint32(0x9e3779b9)))^np.uint32(0xc6ef3720))&3).astype('u1')
def _pack(C):
    p=np.zeros((len(C)+3)//4,'u1')
    for j in range(4):p[:len(C[j::4])]|=(C[j::4]<<(2*j)).astype('u1')
    return p
def _unpack(data,n):
    p=np.frombuffer(base64.b64decode(data,validate=True),'u1')
    if len(p)!=(n+3)//4 or (n%4 and p[-1]>>(2*(n%4))):raise ValueError('Invalid packed colorway data')
    return np.stack([(p>>(2*j))&3 for j in range(4)],axis=1).reshape(-1)[:n]
def author_addresses(graph,low,table):
    ids,xy,stamp=_seeds(graph,low);mm=_mm(xy);palette=_palette(table['palette'])
    if table.get('version')!=1 or table.get('canonical')!=_CANONICAL or table['seedLayout']!=stamp or table['count']!=len(ids):raise ValueError('Reviewed native graph changed')
    C=_unpack(table['packed'],len(ids));order=np.lexsort((mm[:,1],mm[:,0]))
    rows=np.zeros(len(ids),_REC);rows['x'],rows['z']=mm[order].T;rows['cloth']=C[order]
    return dict(rule=_RULE,canonical=_CANONICAL,palette=palette,count=len(rows),addresses=base64.b64encode(zlib.compress(rows.tobytes(),9)).decode('ascii'))
def compile_colors(graph,low,source):
    if source.get('rule')!=_RULE or source.get('canonical')!=_CANONICAL:raise ValueError('Unknown resident cloth rule')
    palette=_palette(source['palette']);m=source.get('count');encoded=source.get('addresses')
    if type(m)is not int or not 0<=m<=200000 or not isinstance(encoded,str)or len(encoded)>(m*_REC.itemsize+1024)*2:raise ValueError('Invalid cloth source size')
    decoder=zlib.decompressobj();raw=decoder.decompress(base64.b64decode(encoded,validate=True),m*_REC.itemsize+1)
    if len(raw)!=m*_REC.itemsize or not decoder.eof or decoder.unused_data or decoder.unconsumed_tail:raise ValueError('Invalid cloth source encoding')
    rows=np.frombuffer(raw,_REC);lookup={};last=None
    for x,z,v in rows:
        key=(int(x),int(z));c=int(v)
        if c>=4 or(last is not None and key<=last):raise ValueError('Repeated, unordered or unknown reviewed colorway')
        last=key;lookup[key]=c
    ids,xy,stamp=_seeds(graph,low);mm=_mm(xy);C=_default(mm)
    for i,(x,z) in enumerate(mm):
        key=(int(x),int(z))
        if key in lookup:C[i]=lookup[key]
    return dict(version=1,canonical=_CANONICAL,palette=palette,variantCount=4,count=len(C),seedLayout=stamp,packed=base64.b64encode(_pack(C)).decode('ascii'))
