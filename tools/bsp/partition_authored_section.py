"""Conservatively partition immutable source groups by IBSP UNORM8 support.

This never modifies source streams, clamps colors, or enables an already
excluded group. Unsupported groups remain in the host renderer, with the
original index file and checksums. The resulting manifest is the only input
to the authored section cooker and the runtime residual mesh partition.
"""
import argparse
import copy
import hashlib
import json
from math import isfinite
from pathlib import Path
from cook_authored_section import asset, records


def partition(source,retain=()):
    doc=json.loads(source.read_text())
    if doc.get('schema')!=1:raise ValueError('Expected immutable authored section schema 1')
    out=copy.deepcopy(doc);moved=[];remaining=dict(retain)
    for stream in out['streams']:
        path=asset(source.parent,stream['colors']);colors=records(path,'<4f')
        if stream.get('colorsSHA256') and hashlib.sha256(path.read_bytes()).hexdigest()!=stream['colorsSHA256']:
            raise ValueError(f'Color stream checksum mismatch: {path.name}')
        selected=[];original_selected=0
        for group in stream['groups']:
            path=asset(source.parent,group['indices']);tris=records(path,'<3I')
            if group.get('sha256') and hashlib.sha256(path.read_bytes()).hexdigest()!=group['sha256']:
                raise ValueError(f'Index stream checksum mismatch: {path.name}')
            if len(tris)!=group['triangles'] or any(max(t)>=len(colors) for t in tris):
                raise ValueError(f'Invalid index count/range: {path.name}')
            original_selected+=len(tris)
            ids={v for t in tris for v in t}
            if any(not all(isfinite(x) for x in colors[i]) for i in ids):
                raise ValueError('Non-finite source color')
            reason=remaining.pop((stream['id'],group['slot']),None)
            if any(any(x<0 or x>1 for x in colors[i])for i in ids):reason='float-color-out-of-unorm8'
            elif any(abs(colors[i][3]-1)>1e-6 for i in ids):reason='nonopaque-alpha'
            if reason:
                stream.setdefault('excludedGroups',[]).append(dict(group,reason=reason))
                moved.append((stream['id'],group['slot'],len(tris)))
            else:selected.append(group)
        if original_selected!=stream['selectedTriangles']:
            raise ValueError('Source selected triangle count mismatch')
        before=stream['selectedTriangles']+stream['retainedTriangles']
        stream['groups']=selected
        stream['selectedTriangles']=sum(g['triangles']for g in selected)
        stream['retainedTriangles']=sum(g['triangles']for g in stream.get('excludedGroups',[]))
        if before!=stream['selectedTriangles']+stream['retainedTriangles']:
            raise ValueError('Source partition count mismatch')
    if remaining:raise ValueError(f'Explicit retained group not in selected source: {list(remaining)}')
    out['representability']={'policy':'exact source vertex color unorm8 domain; out-of-range groups remain original host mesh',
        'moved':moved,'selectedTriangles':sum(s['selectedTriangles']for s in out['streams']),
        'retainedTriangles':sum(s['retainedTriangles']for s in out['streams'])}
    return out


def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('source',type=Path);p.add_argument('output',type=Path)
    p.add_argument('--retain-group',action='append',default=[],metavar='STREAM:SLOT:REASON',help='Retain a complete group that failed a real compiler attribute audit')
    a=p.parse_args()
    if a.source.resolve()==a.output.resolve() or a.source.resolve().parent!=a.output.resolve().parent:
        raise ValueError('Write a distinct manifest beside unchanged source streams')
    retain={}
    for spec in a.retain_group:
        ident,slot,reason=spec.split(':',2);key=(ident,int(slot))
        if not reason or key in retain:raise ValueError('Invalid explicit retained group')
        retain[key]=reason
    out=partition(a.source,retain);a.output.write_text(json.dumps(out,indent=2)+'\n')
    print(json.dumps(out['representability'],indent=2))

if __name__=='__main__':main()
