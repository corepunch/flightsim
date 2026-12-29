"""Validate city district art portfolios before cooking optional VBP6 metadata."""
import json
from pathlib import Path
import re

TEXTURES = Path(__file__).resolve().parents[4] / 'buildings/textures'


def validate_ground_sections(sections,facades):
    # Optional cladding is keyed by real calibrated ground-floor images. Unlisted
    # images stay flush; these are design dimensions, not a random depth per lot.
    sashes={f['name'][:-7]:f for f in facades if f.get('columns') and f['name'].endswith('-facade')}
    names=set();seen=set()
    for row in sections:
        if set(row)!={'name','masonryPx','face','cap','bandHeight'} or not isinstance(row['name'],str) or not row['name'] or row['name'] in names or not isinstance(row['masonryPx'],dict) or not row['masonryPx']:
            raise ValueError(f'Invalid ground section {row}')
        names.add(row['name'])
        f,c,h=(row[n] for n in ('face','cap','bandHeight'))
        if not (all(type(v) in (float,int) for v in (f,c,h)) and 0<f<=c<=.20 and 0<=h<=.25 and (h>0)==(c>f)):
            raise ValueError(f'Invalid ground section dimensions {row}')
        for name,rect in row['masonryPx'].items():
            if name in seen or name not in sashes:
                raise ValueError(f'Unknown or repeated ground section grid {name}')
            photo=sashes[name]
            if not isinstance(rect,list) or len(rect)!=4 or any(type(x) is not int for x in rect):
                raise ValueError(f'Invalid masonry crop {name}')
            l,t,r,b=rect; w,h=photo['size']
            if not (0<=l<r<=w and 0<=t<b<=h and r-l>=2 and b-t>=2):
                raise ValueError(f'Ground masonry crop outside {name}')
            # The swatch must be solid stone, not glazing or an emissive pane.
            dx=w/photo['columns'];dy=h/photo['rows']
            for i in range(photo['columns']):
                for j in range(photo['rows']):
                    a,z=(i+photo['left'])*dx,(i+1-photo['left'])*dx
                    u,v=(j+photo['head'])*dy,(j+photo['sill'])*dy
                    if min(r,z)>max(l,a) and min(b,v)>max(t,u):
                        raise ValueError(f'Ground masonry crop crosses glass on {name}')
            seen.add(name)


def profiles(directory=TEXTURES):
    """One runtime/source table, IDs stay stable across releases and districts."""
    catalog = json.loads((directory/'catalog.json').read_text())
    definition = json.loads((directory/'district-art.json').read_text())
    names = {re.sub(r'_[a-z]$', '', f['name']) for f in catalog['facades'] if f.get('floorStrips')}
    sashes = {f['name'][:-7] for f in catalog['facades'] if f.get('columns') and f['name'].endswith('-facade')}
    panels = {p['name']:p['finish'] for p in catalog['panels']}
    roofs = {p['name'] for p in catalog['panels'] if p.get('roofKind')}
    surfaces = {'brick','concrete','plaster'}
    if definition.get('version')!=1 or set(definition['familyBlind']) != names or not set(definition['familyBlind'].values()) <= surfaces:
        raise ValueError('District material families must refer to the measured photo catalogue')
    validate_ground_sections(definition.get('groundSectionsMetres',[]),catalog['facades'])
    result, ids = {},set()
    for style in definition['profiles']:
        name,code=style['name'],style['id']
        if not isinstance(name,str) or not name or type(code) is not int or not 1<=code<=255 or name in result or code in ids:
            raise ValueError(f'Invalid duplicate district facade profile {style}')
        if not style.get('description') or style['blind'] not in surfaces:
            raise ValueError(f'Invalid physical finish in {name}')
        if 'windowRepair' in style:
            repair = style['windowRepair']
            if (not isinstance(repair, dict) or set(repair) != {'boardedAddresses', 'refittedAddresses'}
                    or any(type(v) is not int or v < 0 for v in repair.values()) or sum(repair.values()) > 100):
                raise ValueError(f'Window repair address percentages must total at most 100 in {name}')
        for field in ('upper','office','tower','base'):
            choices=style[field]
            if not isinstance(choices,list) or not choices or len(set(choices))!=len(choices) or not set(choices) <= (sashes if field=='base' else names):
                raise ValueError(f'Invalid {field} choices in {name}: {choices}')
        for use,options in style.get('houseWalls',{}).items():
            if use not in ('bungalow','cottage','shack') or not options or not set(options)<=panels.keys() or set(options)&roofs or any(panels[p] not in ('residential','mineral') for p in options):
                raise ValueError(f'Invalid detached material palette {name}:{use}')
        roof_rows=style.get('houseRoofs')
        if roofs and (not isinstance(roof_rows,dict) or set(roof_rows)!={'bungalow','cottage'} or
                      any(not isinstance(options,list) or not options or not set(options)<=roofs-{'roof-zinc-seam'} for options in roof_rows.values())):
            raise ValueError(f'Invalid pitched house roof palette {name}')
        industrial=style.get('industrialBase',[])
        if bool(industrial)!=bool(style.get('industrialPanels')) or not set(industrial)<=sashes:
            raise ValueError(f'Invalid industrial sash vocabulary in {name}')
        villas=style.get('villaFamilies')
        if villas is not None and (set(villas)!= {'mediterranean','traditional','modern'} or
                any(type(v) is not int or v<1 for v in villas.values()) or sum(villas.values())!=100):
            raise ValueError(f'Invalid villa family weights in {name}')
        if any(panels.get(p)!='metal' for p in style.get('industrialPanels',())):
            raise ValueError(f'Invalid industrial finish in {name}')
        result[name]=code;ids.add(code)
    return result


def district_styles(plan):
    selected=plan.get('districtFacadeStyles')
    if selected is None:
        return {} # Other cities and old survey records retain their original selection.
    known=profiles()
    districts=set(plan.get('districts',{})) | set(plan.get('autoDistricts',{}))
    if set(selected)!=districts or not set(selected.values())<=known.keys():
        raise ValueError('Every actual district must select one known facade portfolio')
    return {district:known[name] for district,name in selected.items()}
