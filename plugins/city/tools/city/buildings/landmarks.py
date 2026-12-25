"""Authored civic landmarks, using the same physical building volume compiler.

New public sites reserve their actual footprint before landscaping and activity;
roof additions are appended after street life so they cannot create fictitious
addresses, parking or residents. Each raised part is supported by a certified
underlying footprint at exactly the previous part's roof elevation.
"""
from dataclasses import dataclass
import math
import numpy as np
import shapely as geo
from shapely.geometry.polygon import orient
from city.buildings.access import choose_entry
from city.buildings.compiler import lot_elevations
from city.terrain.mesh import rings

GRID=1/32
STYLES={'art-deco','grand-hotel','gothic','classical-civic','market-hall','heritage','modern-glass',
        'seaside-hotel','industrial-landmark','industrial-stack','industrial-silo','maritime',
        'maritime-lantern','civic-clock'}


def outline(row):
    p=geo.box(*row['box']) if 'box' in row else geo.Polygon(row['outline'])
    if not p.is_valid or p.area<16 or p.geom_type!='Polygon':
        raise ValueError(f'Invalid landmark footprint: {row}')
    return orient(geo.set_precision(p,GRID),sign=1)


def specs(plan):
    result=plan.get('landmarks',[])
    if len({s['id'] for s in result})!=len(result):
        raise ValueError('Duplicate landmark id')
    for spec in result:
        if spec['style'] not in STYLES or ('existing' in spec)==('ground' in spec) or type(spec.get('styleBase',True)) is not bool:
            raise ValueError(f'Unknown or ambiguous landmark: {spec}')
    return result


def reserve_ground(plan,survey,objects,doors,road,walk,protected):
    """Append a real non-residential civic building and accessible outdoor square.

    Preserve existing address selection and all old path geometry. The entrance
    is drawn as a closed door; this alone does not advertise an interior.
    """
    survey.landmark_squares=[];survey.landmark_entries={}
    for spec in specs(plan):
        if 'ground' not in spec: continue
        row=spec['ground']; p=outline(row); square=outline(row['square'])
        obstruction=geo.union_all([protected,road,*[shape for shape,_ in objects]])
        if (not survey.frame.covers(p.union(square)) or obstruction.intersection(p).area>.001 or
                walk.intersection(p).area>.001 or obstruction.intersection(square).area>.001 or
                p.intersection(square).area>.001 or not square.intersects(walk)):
            raise ValueError(f'Landmark ground site obstructs a real public surface: {spec["id"]}')
        blocked=geo.union_all([shape for shape,_ in objects])
        entry=choose_entry(p,square,blocked,road,(),frame=survey.frame)
        if not entry or not square.dwithin(entry.point,.05) or entry.path.intersection(road).area>.001:
            raise ValueError(f'Landmark has no real plaza-side entrance: {spec["id"]}')
        tags={'building':'cathedral','landmark_style':spec['style'],'landmark_id':spec['id'],
              'building:levels':str(row['floors']),'height':float(row['height']),'parking_demand':'public-walk',
              'roof:shape':'flat','authored_address':True}
        objects.append((p,tags));doors.append(entry.point)
        survey.main_doors.add(entry.point.coords[0]);survey.door_tags.append(dict(entrance='main',address_use='civic'))
        survey.entrance_paths.append(entry.path)
        survey.landmark_squares.append(square)
        survey.landmark_entries[spec['id']]=(square,entry)


@dataclass(frozen=True)
class RaisedPart:
    shape: object
    bottom: float
    top: float
    tags: dict
    relative_top: float
    relative_bottom: float

    @property
    def volume(self): return self.shape,self.relative_top,self.relative_bottom


def design(plan,survey,city,volumes,walk=None,road=None,bays=()):
    """Resolve existing surveyed base, then exact physically supported setbacks.

    Compiled BLD2 and VBP6 come from the standard compiler; no scene-only
    towers or roof overlays, separate collision, or hand-painted skylines.
    """
    result={}; base_styles={}; records=[]
    for spec in specs(plan):
        selector=spec.get('existing',spec.get('ground'))
        anchor=geo.Point(selector['anchor']); expected=outline(selector) if 'ground' in spec else None
        candidates=[(i,p,h,m) for i,(p,h,m) in enumerate(volumes) if not m and p.covers(anchor)]
        if len(candidates)!=1:
            raise ValueError(f'Landmark base selector not unique: {spec["id"]}')
        i,p,h,m=candidates[0]
        if expected is not None and not p.equals(expected):
            raise ValueError(f'Civic landmark footprint drift: {spec["id"]}')
        if expected is None and (list(p.bounds)!=selector['bounds'] or survey.building(p).get('building')!=selector['use']):
            raise ValueError(f'Existing landmark lot no longer matches authored survey: {spec["id"]}')
        terrain=city.elevation(np.concatenate(list(rings(p))))
        tags=survey.building(p)
        _,top=lot_elevations(tags,h,m,terrain)
        if tags.get('roof:shape','flat')!='flat' or float(tags.get('roof:height',0))>0:
            raise ValueError('Can only place raised landmark geometry on a flat certified support roof')
        # Existing ground frontage owns legal entrance and premise geometry.
        # Crown-only additions intentionally retain that prior style and use.
        if spec.get('styleBase',True):base_styles[p.wkb]=spec['style']
        stack={'base':(p,top,True)}; local=[]
        for row in spec['parts']:
            key=row['id']; parent=stack.get(row['on']); shape=outline(row)
            floors=row['floors']; wall=float(row['wall']); rise=float(row.get('rise',0)); roof=row.get('roof','flat')
            if (key in stack or not parent or not parent[2] or not parent[0].covers(shape) or
                    parent[0].boundary.distance(shape)<.15 or not isinstance(floors,int) or floors<1 or
                    wall/floors<2.69 or not math.isfinite(wall+rise) or rise<0 or (roof=='flat')!=(rise==0)):
                raise ValueError(f'Unsupported or invalid landmark setback {spec["id"]}:{row}')
            low=parent[1]; high=low+wall+rise
            if any(shape.intersection(part.shape).area>.001 and min(high,part.top)-max(low,part.bottom)>.001 for part in local):
                raise ValueError(f'Overlapping occupied landmark volume {spec["id"]}:{key}')
            y=city.elevation(np.concatenate(list(rings(shape))))
            style=row.get('style',spec['style'])
            if style not in STYLES:raise ValueError(f'Unknown authored landmark component style: {style}')
            material=row.get('material','zinc' if style in ('grand-hotel','seaside-hotel','classical-civic','maritime-lantern','civic-clock') else 'slate' if style in ('gothic','heritage') else 'metal')
            t={'building':tags['building'],'building:levels':str(floors),'landmark_style':style,
               'landmark_id':spec['id'],'roof:shape':roof,'roof:height':rise,'roof:material':material,
               'district_art':tags.get('district_art',0),'authored_address':True,'platted':True}
            part=RaisedPart(shape,low,high,t,float(high-y.max()),float(low-y.min()))
            if part.relative_bottom<=0 or shape.wkb in result:
                raise ValueError('Invalid raised landmark datum or duplicate footprint')
            result[shape.wkb]=part; local.append(part);stack[key]=(shape,high,roof=='flat')
        record=dict(id=spec['id'],name=spec['name'],style=spec['style'],base=list(p.bounds),
                            existing='existing' in spec,baseRoof=round(top,4),
                            crest=round(max([top,*[part.top for part in local]]),4),
                            parts=[dict(id=row['id'],bounds=list(part.shape.bounds),bottom=round(part.bottom,4),top=round(part.top,4)) for row,part in zip(spec['parts'],local)])
        if not spec.get('styleBase',True):
            record['styleBase']=False
            for row,part in zip(record['parts'],local):row['style']=part.tags['landmark_style']
        if spec['id'] in getattr(survey,'landmark_entries',{}):
            square,entry=survey.landmark_entries[spec['id']]
            record['square']=dict(bounds=list(square.bounds),area=square.area,door=list(entry.point.coords[0]),
                                  approach=list(map(list,entry.centerline.coords)) if entry.centerline else [])
        if spec.get('publicInterior'):
            # Use the *existing* legal public address, not the separate garage
            # opening or the visual facade centre. Prove a standing hull on
            # real paving before a transition can be offered at runtime.
            civic=getattr(survey,'landmark_entries',{}).get(spec['id'])
            # Civic forecourts deliberately have no commercial address/trip.
            # Select their real surveyed entrance, not a fictional premise.
            entries=[civic[1]] if civic else [e for e in survey.addresses if p.boundary.distance(e.point)<.015 and
                     e.point.coords[0] in survey.main_doors]
            if len(entries)!=1 or walk is None or road is None:
                raise ValueError(f'No unique legal public interior doorstep: {spec["id"]}')
            entry=entries[0]; door=np.asarray(entry.point.coords[0]); inward=entry.inward
            if not p.covers(geo.Point(door+inward*.4)):
                raise ValueError('Public entry points outside its own building')
            pos=door-inward*.95; stance=geo.Point(pos); hull=stance.buffer(.40)
            paving=walk.union(entry.path)
            if civic:paving=paving.union(civic[0])
            if not paving.buffer(.001).covers(hull) or road.intersects(hull) or any(
                    shape.intersects(hull) for shape,_,_ in volumes):
                raise ValueError(f'Public interior doorstep lacks unobstructed paving: {spec["id"]}')
            interior=spec['publicInterior'];width=float(interior['width']);depth=float(interior['depth'])
            if not math.isfinite(width+depth) or min(width,depth)<5:
                raise ValueError('Invalid authored local-interior physical dimensions')
            side=np.array([-inward[1],inward[0]])*width*.5
            footprint=geo.Polygon([door-side,door+side,door+inward*depth+side,door+inward*depth-side])
            # Optional wings are surveyed in local (right, inward) metres.
            # Certify the actual concave occupied outline, not the extent box.
            right=side/(width*.5)
            for xmin,ymin,xmax,ymax in interior.get('wings',()):
                if not all(map(math.isfinite,(xmin,ymin,xmax,ymax))) or xmin>=xmax or ymin<0 or ymax<=ymin:raise ValueError('Invalid public room wing')
                extension=geo.Polygon([door+right*x+inward*y for x,y in ((xmin,ymin),(xmax,ymin),(xmax,ymax),(xmin,ymax))])
                if extension.intersection(footprint).area<=0:raise ValueError('Disconnected public room wing')
                footprint=footprint.union(extension)
            if not p.buffer(.001).covers(footprint) or any(bay.footprint(.4).intersects(footprint) for bay in bays):
                raise ValueError('Local interior overlaps garage or leaves its existing physical building')
            record['publicInterior']={'id':interior['id'],'door':door.tolist(),
                                      'footprint':list(map(list,footprint.exterior.coords)),
                                      'inward':inward.tolist(),'stance':pos.tolist(),
                                      'approach':list(map(list,entry.centerline.coords)) if entry.centerline else []}
        records.append(record)
    return result,base_styles,records
