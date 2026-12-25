"""Audit the real Q3 BSP draw triangles against every original static model corner.

A bake must preserve the authored winding-independent geometry, UVs and hard/
smooth normals, produce actual per-vertex irradiance and never turn a render
triangle into collision. PVS memberships are read from the compiled leaves,
not assumed from the source layout. Requires only NumPy.
"""
from pathlib import Path
import collections,itertools,json,math,struct,sys
import numpy as np
GAME=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME.parents[1]/'tools/bsp'))
from static_model_obj import read_obj,map_xyz,map_normal
PREFIX='textures/drift-props/'
PERM=list(itertools.permutations(range(3)))
VD=np.dtype([('pos','<f4',(3,)),('uv','<f4',(2,)),('lm','<f4',(2,)),('normal','<f4',(3,)),('color','u1',(4,))])

def check(bsp,sidecar,prelight=False):
    doc=json.loads(Path(sidecar).read_text());data=Path(bsp).read_bytes()
    assert data[:8]==b'IBSP'+struct.pack('<i',46)
    def lump(k):
        a,b=struct.unpack_from('<ii',data,8+8*k)
        assert a>=0 and b>=0 and a+b<=len(data)
        return data[a:a+b]
    shader=[(n.split(b'\0')[0].decode(),flag,content)for n,flag,content in struct.iter_unpack('<64sii',lump(1))]
    model=struct.unpack_from('<6f4i',lump(7));faces=np.frombuffer(lump(13),dtype='<i4').reshape(-1,26)
    vv=np.frombuffer(lump(10),dtype=VD);idx=np.frombuffer(lump(11),dtype='<i4')
    clusters=collections.defaultdict(set)
    leaffaces=np.frombuffer(lump(5),dtype='<i4')
    for leaf in struct.iter_unpack('<12i',lump(4)):
        cl=leaf[0]
        if cl>=0:
            for f in leaffaces[leaf[8]:leaf[8]+leaf[9]]:clusters[int(f)].add(cl)
    expected=collections.defaultdict(list);parsed={};static=dynamic=signs=0
    for p in doc['props']:
        should_bake=not p.get('sign')and not p.get('cargo')
        assert bool(p.get('baked'))==should_bake,(doc['id'],p)
        if not should_bake:
            signs+=bool(p.get('sign'));dynamic+=bool(p.get('cargo'));continue
        static+=1
        mesh=p['mesh'];assert '/'not in mesh
        if mesh not in parsed:parsed[mesh]=read_obj(GAME/'models/props'/f'{mesh}.obj')
        pos,uv,norm,groups=parsed[mesh];yaw=p['yaw'];at=p['pos']
        positions=[map_xyz(q,yaw,at)for q in pos];normals=[map_normal(q,yaw)for q in norm]
        for name,triangles in groups.items():
            for tr in triangles:
                expected[PREFIX+name.lower()].append(np.array([(*positions[i],uv[j][0],1-uv[j][1],*normals[k])for i,j,k in tr]))
    bins={};used={};total=0
    def cell(q):return tuple(np.floor(q/.01).astype(int))
    for name,lst in expected.items():
        bucket=collections.defaultdict(list)
        for i,t in enumerate(lst):bucket[cell(t[:,:3].mean(0))].append(i)
        bins[name]=bucket;used[name]=set()
    normal_dot=1.;uv_error=0.;pos_error=0.;all_colors=[];batch_count=0;unclustered=0
    static_roles=set();spatial=collections.defaultdict(lambda:[0,set(),False]);raw_faces=[]
    for i,f in enumerate(faces):
        name,flags,contents=shader[f[0]]
        if not name.startswith(PREFIX):continue
        static_roles.add(name);batch_count+=1
        assert model[6]<=i<model[6]+model[7] and f[2]==3 and f[7]<0,(doc['id'],name,f[2],f[7])
        assert not contents&1 and not flags&(4|128),(doc['id'],name,flags,contents)
        assert name in expected,(doc['id'],name)
        unclustered+=int(not clusters[i])
        vs=vv[f[3]:f[3]+f[4]];all_colors.append(vs['color'][:,:3])
        # Exact shared BSPQuake3 spatial grouping uses the Q3 face centre and
        # 16m. These are conservative PVS candidates, not GPU draw calls.
        spatial_key=(name,*np.floor(vs['pos'].mean(0)/(32*16)).astype(int))
        group=spatial[spatial_key];group[0]+=f[6]//3;group[1].update(clusters[i]);group[2]|=not bool(clusters[i])
        raw_faces.append((f[6]//3,clusters[i]))
        for tri in idx[f[5]:f[5]+f[6]].reshape(-1,3):
            v=vs[tri];actual=np.concatenate((v['pos'],v['uv'],v['normal']),axis=1)
            key=cell(v['pos'].mean(0))
            ids=[]
            for delta in itertools.product((-1,0,1),repeat=3):
                ids.extend(bins[name].get(tuple(a+b for a,b in zip(key,delta)),()))
            best=None
            for j in ids:
                if j in used[name]:continue
                t=expected[name][j]
                for order in PERM:
                    ordered=t[list(order)]
                    pe=float(np.max(abs(actual[:,:3]-ordered[:,:3])))
                    if pe>.002:continue
                    delta=actual[:,3:5]-ordered[:,3:5]
                    # Q3 recentres repeat tiles by a whole tile per surface.
                    # Clamp charts must stay absolutely registered; repeat
                    # charts may have one common integer translation only.
                    m=name.removeprefix(PREFIX)
                    fixed=m.startswith(('prophero','propscreen','light')) or m in {
                        'proplabel','propdetail','proppanel','propgalley','propmess','propclinic',
                        'propscanstatus','propvent','prophazard'}
                    if not fixed:
                        delta[:,0]-=round(float(delta[0,0]))
                        if not m.startswith('propshell'):delta[:,1]-=round(float(delta[0,1]))
                    ue=float(np.max(abs(delta)))
                    if ue>2e-5:continue
                    nd=float(np.min(np.sum(actual[:,5:8]*ordered[:,5:8],axis=1)))
                    if nd<.9999:continue
                    best=(j,pe,ue,nd);break
                if best:break
            assert best,(doc['id'],name,actual.tolist(),'compiled corner chart/normal differs from original')
            j,pe,ue,nd=best;used[name].add(j);total+=1
            normal_dot=min(normal_dot,nd);uv_error=max(uv_error,ue);pos_error=max(pos_error,pe)
    assert static_roles==set(expected)
    assert all(len(used[n])==len(q)for n,q in expected.items()),(doc['id'],'missing or repeated source triangle')
    # No solid or trigger volume is synthesized from visual model materials.
    assert not any(shader[b[2]][0].startswith(PREFIX)for b in struct.iter_unpack('<iii',lump(8)))
    assert unclustered==0,(doc['id'],'static model missing clustered PVS leaves')
    rgb=np.concatenate(all_colors);assert prelight or (rgb.min()<rgb.max() and np.unique(rgb,axis=0).shape[0]>16)
    # The first otherwise valid service-gallery bake had every visible teal
    # receiver vertex at raw ambient [5,5,5] because its opaque invisible
    # collision envelope swallowed actual mesh surfaces. Global station RGB
    # variation does not catch that failure. Check both actual upper shells
    # facing the working bridge (Q3 +Y normal = station -Z here).
    if doc['id']=='drift':
        receivers=[p for p in doc['props'] if p['mesh']=='ExchangeReceiver']
        assert len(receivers)==2
        teal=np.concatenate([vv[f[3]:f[3]+f[4]] for f in faces if shader[f[0]][0]==PREFIX+'propteal'])
        for p in receivers:
            x,_,z=p['pos'];mask=(abs(teal['pos'][:,0]/32-x)<.9)&(abs(-teal['pos'][:,1]/32-z)<.9)&(teal['pos'][:,2]>0)&(teal['normal'][:,1]>.10)
            brightness=np.max(teal['color'][mask,:3],axis=1);assert len(brightness)>=16,(p,'missing visible pressure shell')
            if not prelight:
                assert np.median(brightness)>32 and np.mean(brightness>12)>.70 and len(np.unique(brightness))>=8,(p,'unlit or flat receiver',brightness.tolist())
                print(f"PASS pressure shell at {x:+g}m: {len(brightness)} real bridge-facing vertices, median {np.median(brightness):g}, {np.mean(brightness>12):.1%} above ambient floor",flush=True)
        # Long vertex-lit metal needs real axial stations under the local
        # banks as well as between them; two endpoint rings make an otherwise
        # correct cylinder look uniformly dark/interpolated over 13 metres.
        steel=np.concatenate([vv[f[3]:f[3]+f[4]] for f in faces if shader[f[0]][0]==PREFIX+'propsteel'])
        for z,y in ((95.3,1.62),(104.1,3.54)):
            radius=np.hypot(steel['pos'][:,2]/32-y,-steel['pos'][:,1]/32-z)
            pipe=steel[(radius>.225)&(radius<.245)&(abs(steel['normal'][:,0])<.12)&(steel['normal'][:,1]>.10)]
            high=[]
            for x in (-6.37,-4.4,-2.2,0,2.2,4.4,6.37):
                values=np.max(pipe['color'][abs(pipe['pos'][:,0]/32-x)<.02,:3],axis=1)
                assert len(values)>=6,('missing axial light ring',z,x)
                high.append(int(values.max()))
            if not prelight:
                assert min(high[1],high[5])>high[3]+16,('flat process header under real workbanks',z,high)
                print(f"PASS axial pipe light pools at z{z:g}: visible maximum RGB by ring {high}",flush=True)

    pvs=lump(16);cluster_count,row_bytes=struct.unpack_from('<ii',pvs)
    pvs=np.frombuffer(pvs[8:],dtype=np.uint8).reshape(cluster_count,row_bytes)
    def visible(i,cl):return any(pvs[i,c>>3]&(1<<(c&7))for c in cl)
    exact=[sum(tris for tris,cl in raw_faces if visible(i,cl))for i in range(cluster_count)]
    grouped=[sum(tris for tris,cl,always in spatial.values() if always or visible(i,cl))for i in range(cluster_count)]
    assert all(a<=b<=total for a,b in zip(exact,grouped))
    result=dict(station=doc['id'],staticInstances=static,movableSlots=dynamic,wallInk=signs,
                exactTriangles=total,compiledModelSurfaces=batch_count,unclusteredSurfaces=unclustered,
                spatialCandidateGroups=len(spatial),clusterCount=cluster_count,
                rawPVSCandidateTriangles=[int(v)for v in np.percentile(exact,[0,50,100])],
                groupedPVSCandidateTriangles=[int(v)for v in np.percentile(grouped,[0,50,100])],
                maxPositionErrorMetres=pos_error/32,maxUVError=uv_error,minNormalDot=normal_dot,
                rgbRange=[int(rgb.min()),int(rgb.max())],uniqueRGB=int(np.unique(rgb,axis=0).shape[0]))
    print(json.dumps(result),flush=True);return result
def authored_layout(folder):
    # Rebuild actual source placement/geometry without rerasterizing existing
    # wall ink or modifying checked-in files. This is the same input that the
    # production Q3 cook receives, not an independently invented map.
    sys.path.insert(0,str(GAME/'art'))
    import build_interiors as b
    from station_static_models import runtime_models
    worlds=[b.build_drift(),b.outpost('sluice','andromeda-floor/loading-lane','industrial/ceramic'),
            b.outpost('cinder','industrial/grate','industrial/ochre'),
            b.outpost('helix','andromeda-floor/pressure','industrial/ceramic'),
            b.outpost('freeport','andromeda-floor/loading-lane','industrial/oxide'),b.build_ship()]
    for w in worlds:
        assert json.loads(json.dumps(w.world_json()))==json.loads((GAME/'maps'/(w.name+'.world.json')).read_text()),w.name
        assert json.loads(json.dumps(w.gameplay()))==json.loads((folder/(w.name+'.json')).read_text()),w.name
    assert runtime_models(folder)==['Crate'],'duplicate independent static model in runtime resource set'
    marks=sum(bool(p.get('sign')) for w in worlds for p in w.gameplay()['props'])
    print(f'PASS all six actual generated layouts, {marks} painted wall markings and only the movable Crate runtime model',flush=True)
if __name__=='__main__':
    folder=Path(sys.argv[1])if len(sys.argv)>1 else GAME/'maps'
    authored_layout(folder)
    for name in ('drift','sluice','cinder','helix','freeport','ship'):
        check(folder/(name+'.bsp'),folder/(name+'.json'))
