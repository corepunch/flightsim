"""Package validated Q3 sections and original compact City residuals.

The runtime receives the original q3map2 BSP, exact source residual float
streams and a validated compatibility/dependency catalog. It never needs the
full selected source mesh or a second collision database. No BSP bytes are
changed by packaging.
"""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import struct
import sys
import tempfile

# Shared compiler/roundtrip validation stays in the BSP tool. The City
# package policy owns material palette, shadow/decal and source dependency
# descriptors, not the renderer.
sys.path.insert(0,str(Path(__file__).resolve().parents[3]/'tools'/'bsp'))
from cook_authored_section import ROLE,asset,read_section,read_bsp,compare,compare_float4,float4_document


def digest(data):
    return hashlib.sha256(data).hexdigest()


def json_bytes(doc):
    return (json.dumps(doc,sort_keys=True,indent=2,ensure_ascii=True,allow_nan=False)+'\n').encode('utf-8')


def checked(path,expected):
    b=path.read_bytes()
    if not isinstance(expected,str) or len(expected)!=64 or digest(b)!=expected:
        raise ValueError(f'Source digest mismatch: {path.name}')
    return b


def write_blob(root,name,b):
    p=root/name;p.write_bytes(b)
    return {'file':name,'sha256':digest(b),'bytes':len(b)}


def expected_triangles(streams):
    expected=defaultdict(list)
    for _,rows,_,groups in streams:
        for name,tris in groups:
            expected['textures/'+name].extend(tuple(rows[v]for v in tri)for tri in tris)
    return expected


def compact_residual(manifest,stream,root):
    ident=stream['id'];role=stream['role'];palette=stream['palette']
    if not ROLE.fullmatch(ident) or (role,palette) not in (('ground','street'),('shell','building')):
        raise ValueError(f'Unsupported host stream descriptor {ident}')
    # Host flag follows original mesh node, not a generic "ground doesn't cast" rule.
    casts=ident!='ground-base'
    vertices=checked(asset(manifest.parent,stream['vertices']),stream['verticesSHA256'])
    colors=checked(asset(manifest.parent,stream['colors']),stream['colorsSHA256'])
    count=stream['vertexCount']
    if len(vertices)!=count*32 or len(colors)!=count*16:
        raise ValueError('Source stream size mismatch')
    seen=set();groups=[];used=set();selected_used=set();triangles=0
    for selection in ('groups','excludedGroups'):
        for group in stream[selection]:
            slot=group['slot']
            if isinstance(slot,bool) or not isinstance(slot,int) or not 0<=slot<=99999 or slot in seen:
                raise ValueError(f'Duplicate/invalid group slot {ident}/{slot}')
            seen.add(slot)
            b=checked(asset(manifest.parent,group['indices']),group['sha256'])
            if len(b)!=group['triangles']*12:
                raise ValueError(f'Source index count mismatch {ident}/{slot}')
            tris=list(struct.iter_unpack('<3I',b))
            if any(max(tri)>=count for tri in tris):
                raise ValueError(f'Source index out of bounds {ident}/{slot}')
            indices={i for t in tris for i in t}
            if selection=='groups':selected_used.update(indices);continue
            groups.append((group,tris));used.update(indices);triangles+=len(tris)
    if triangles!=stream['retainedTriangles'] or sum(g['triangles']for g in stream['groups'])!=stream['selectedTriangles']:
        raise ValueError('Source partition count mismatch')
    # Original LCMeshBatch groups sort by material slot. Partitioning can
    # append failed groups after the earlier exclusions; restore original order.
    groups.sort(key=lambda pair:pair[0]['slot'])
    vertices_used=sorted(used);remap={old:new for new,old in enumerate(vertices_used)}
    out={'id':ident,'role':role,'palette':palette,'castsShadow':casts,'vertexCount':len(used),
         'triangles':triangles,'groups':[],'sharedSourceVertices':len(used&selected_used)}
    if not used:
        # Explicit empty stream (whole original node was selected). No data files.
        return out
    v=write_blob(root,ident+'.vertices.f32',b''.join(vertices[i*32:(i+1)*32]for i in vertices_used))
    c=write_blob(root,ident+'.colors.f32',b''.join(colors[i*16:(i+1)*16]for i in vertices_used))
    out.update({'vertices':v['file'],'verticesSHA256':v['sha256'],'colors':c['file'],'colorsSHA256':c['sha256']})
    for group,tris in groups:
        slot=group['slot'];payload=b''.join(struct.pack('<3I',*(remap[i]for i in tri))for tri in tris)
        idx=write_blob(root,f'{ident}-slot-{slot:03d}.indices.u32',payload)
        decal=ident=='building-shell' and group['reason']=='decal'
        out['groups'].append({'slot':slot,'indices':idx['file'],'sha256':idx['sha256'],'triangles':len(tris),
            'reason':group['reason'],'sourceIndexSHA256':group['sha256'],'castsShadow':casts and not decal,
            'renderingOrder':2 if decal else 0,'categoryBitMask':1,'decal':decal})
    return out


def write_section(root,manifest,bsp,receipt_path,namespace):
    raw=json.loads(manifest.read_text());is_float=raw.get('lighting')=='authored-float4-v1'
    doc,streams=read_section(manifest,namespace,is_float);receipt=json.loads(receipt_path.read_text())
    key=doc['key']
    # The first certified native schema-1 source receipts predate the ABI
    # field and are this exact ABI. New exports emit it explicitly; reject
    # unknown versions and boolean aliases before packaging geometry.
    geometry_abi=doc.get('geometryABI',1)
    if (isinstance(key,bool) or not isinstance(key,int) or key<0 or doc['retainedBalconies'] or
        type(geometry_abi) is not int or geometry_abi!=1):
        raise ValueError('Unsupported section owner or retained balcony stream')
    if receipt['sourceManifestSHA256']!=digest(manifest.read_bytes()) or receipt['sectionKey']!=key or receipt['origin']!=doc['origin']:
        raise ValueError('BSP cook receipt does not match source owner')
    if receipt.get('shaderNamespace',namespace)!=namespace:
        raise ValueError('BSP shader namespace mismatch')
    actual,verified=read_bsp(bsp,indexed=is_float)
    if receipt['sha256']!=verified['sha256'] or receipt['bytes']!=verified['bytes']:
        raise ValueError('BSP bytes do not match verified cook receipt')
    companion=None
    if is_float:
        attrs,rows=compare_float4(expected_triangles(streams),actual,verified['drawVertices']);verified.update(attrs)
        companion=bsp.with_suffix('.vertex4f').read_bytes()
        if receipt.get('authoredVertexFormat')!='float4-v1' or receipt.get('authoredVertexSHA256')!=digest(companion) or companion!=float4_document(bsp.read_bytes(),rows):
            raise ValueError('Authored float4 companion does not match verified source mapping')
    else:
        if 'authoredVertexFormat' in receipt:raise ValueError('Unexpected float4 cook receipt on byte-color section')
        verified.update(compare(expected_triangles(streams),actual))
    if verified['triangles']!=receipt['triangles'] or verified['materials']!=receipt['materials']:
        raise ValueError('BSP roundtrip receipt mismatch')
    sub=root/str(key);sub.mkdir()
    bsp_blob=write_blob(sub,'section.bsp',bsp.read_bytes())
    companion_blob=write_blob(sub,'section.vertex4f',companion) if companion is not None else None
    if bsp_blob['sha256']!=receipt['sha256']:raise ValueError('BSP copy changed')
    residual=[];bindings=[];material_order=[];seen=set()
    for stream in doc['streams']:
        ident=stream['id'];palette=stream['palette']
        if ident in seen:raise ValueError('Duplicate stream identity')
        seen.add(ident)
        residual.append(compact_residual(manifest,stream,sub))
        selected_slots=sorted(g['slot']for g in stream['groups'])
        retained_slots=sorted(g['slot']for g in stream['excludedGroups'])
        material_order.append({'stream':ident,'palette':palette,'originalSlots':sorted(selected_slots+retained_slots),
            'selectedSlots':selected_slots,'retainedSlots':retained_slots})
        for group in stream['groups']:
            slot=group['slot'];shader=f'textures/{namespace}/{ident}-slot-{slot:03d}'
            bindings.append({'shader':shader,'stream':ident,'palette':palette,'slot':slot,'triangles':group['triangles'],
                'sourceIndexSHA256':group['sha256'],'castsShadow':ident!='ground-base','renderingOrder':0,'categoryBitMask':1})
    if len(bindings)!=verified['materials'] or len({b['shader']for b in bindings})!=len(bindings):
        raise ValueError('BSP shader binding manifest mismatch')
    selected=sum(s['selectedTriangles']for s in doc['streams']);retained=sum(s['retainedTriangles']for s in doc['streams'])
    if selected!=verified['triangles'] or selected!=sum(g['triangles']for g in bindings) or retained!=sum(s['triangles']for s in residual):
        raise ValueError('BSP+residual triangle partition mismatch')
    source=doc['source']
    packet=source['mapPacketSHA256']
    if not packet or any(Path(name).name!=name or name in ('.','..') for name in packet):
        raise ValueError('Unsafe source dependency basename')
    hashes=list(packet.values())+[source['buildingCatalogueSHA256'],source['districtArtSHA256']]
    if any(not isinstance(sha,str) or len(sha)!=64 or any(c not in '0123456789abcdef' for c in sha) for sha in hashes):
        raise ValueError('Invalid source dependency digest')
    source_hash=digest(json_bytes(source))
    out={'schema':1,'geometryABI':1,'key':key,'origin':doc['origin'],'bounds':doc['bounds'],'source':source,'sourceAggregateSHA256':source_hash,
        'sourceManifestSHA256':receipt['sourceManifestSHA256'],'plans':doc['plans'],'lighting':'authored-float4-v1' if is_float else 'authored-vertex','bsp':bsp_blob,
        'selectedBindings':bindings,'residualStreams':residual,'materialOrder':material_order,'selectedTriangles':selected,'retainedTriangles':retained,'originalTriangles':selected+retained,
        'originalVertexCount':sum(s['vertexCount']for s in doc['streams']),'residualVertexCount':sum(s['vertexCount']for s in residual),
        'retainedBalconies':0,'cookVerification':verified}
    out['bsp'].update({'triangles':verified['triangles'],'materials':verified['materials']})
    if companion_blob is not None:out['authoredVertex']=companion_blob
    (sub/'section.json').write_bytes(json_bytes(out))
    return key,source,source_hash,{'manifest':f'{key}/section.json','sha256':digest((sub/'section.json').read_bytes())}


def write_package(output,sections,namespace):
    if output.exists():raise ValueError('Package output must not already exist')
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.sections-',dir=output.parent) as tmp:
        root=Path(tmp);entries={};common=None;source_hash=None
        for manifest,bsp,receipt in sections:
            # Detect duplicate before writing any second owner directory.
            key=json.loads(manifest.read_text())['key']
            if str(key) in entries:raise ValueError('Duplicate section owner')
            key,source,sha,entry=write_section(root,manifest,bsp,receipt,namespace)
            if common is not None and (common!=source or source_hash!=sha):
                raise ValueError('Mixed source revisions or map dependency digests')
            common=source;source_hash=sha;entries[str(key)]=entry
        if not entries:raise ValueError('Empty section package')
        catalog={'schema':1,'geometryABI':1,'shaderNamespace':namespace,'source':common,'sourceAggregateSHA256':source_hash,'sections':entries}
        (root/'catalog.json').write_bytes(json_bytes(catalog))
        # The package is committed only after every source and BSP check passes.
        root.rename(output)
    return {'catalogSHA256':digest((output/'catalog.json').read_bytes()),'sections':entries}


def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('output',type=Path)
    p.add_argument('--section',nargs=3,action='append',type=Path,required=True,metavar=('MANIFEST','BSP','RECEIPT'))
    p.add_argument('--shader-namespace',default='section')
    a=p.parse_args();print(json.dumps(write_package(a.output,a.section,a.shader_namespace),indent=2))

if __name__=='__main__':main()
