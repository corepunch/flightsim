"""Draw north-up Harbor plans and optional equal-scale PC placement comparisons."""
import argparse
import json
from html import escape
from pathlib import Path

SYMBOLS = {
    'Bench': '#345897', 'Lamp': '#b46b0e', 'Life ring': '#c13a33',
    'Parasol': '#008b82', 'Picnic table': '#744c8d', 'Beach hut': '#607a39', 'Food cart': '#934367'
}
KIT = {'bench':'Bench', 'pierBench':'Bench', 'transitBench':'Bench', 'lamp':'Lamp',
       'pierLight':'Lamp', 'lifeRing':'Life ring', 'parasol':'Parasol', 'picnicTable':'Picnic table'}
INK = '#183339'
SEA = '#d6e8ed'
SAND = '#f6edda'
DECK = '#d1b187'


def points(seq):
    return ' '.join(f'{x:.2f},{y:.2f}' for x,y in seq)


def rect(x,y,w,h,color):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{color}"/>'


def text(x,y,label,size=16):
    return f'<text x="{x}" y="{y}" font-size="{size}" fill="{INK}">{escape(label)}</text>'


def symbol(kind, x, y, radius):
    color = SYMBOLS[kind]
    r = radius
    if kind == 'Bench':
        shape = rect(-r,-.65*r,2*r,1.3*r,color)
    elif kind == 'Life ring':
        shape = f'<circle r="{r*.75}" stroke="{color}" stroke-width="{r*.53}" fill="white"/>'
    elif kind == 'Picnic table':
        shape = f'<polygon points="0,{-r} {r},0 0,{r} {-r},0" fill="{color}"/>'
    else:
        shape = f'<circle r="{r*.85}" fill="{color}"/>'
    return f'<g transform="translate({x},{y})"><title>{kind}</title>{shape}</g>'


def harbor(data, roads, radius, details=False, overview=False):
    min_x,min_z,max_x,max_z = data.get('crop',[-data['limit'],-data['limit'],data['limit'],data['limit']])
    yield rect(min_x,min_z,max_x-min_x,max_z-min_z,SEA)
    for shore in data['shores']:
        yield (f'<polygon points="{points(shore)}" fill="#e2dfd3" '
               'stroke="#bcae91" stroke-width="1.1" stroke-linejoin="round"/>')
    if overview:
        frame = points([(min_x,min_z),(max_x,min_z),(max_x,max_z),(min_x,max_z)])
        yield f'<polygon points="{frame}" fill="none" stroke="#71858a" stroke-width="2" stroke-dasharray="12 8"/>'
        yield (f'<line x1="0" y1="{min_z}" x2="0" y2="{max_z}" '
               'stroke="#71858a" stroke-width="2" stroke-dasharray="10 8"/>')
    yield rect(-116.5,-110,15,203,'#929d9e')
    yield '<path d="M-109,-107 v196" stroke="#fffdf8" stroke-dasharray="4 5" stroke-width=".7"/>'
    for walk in roads['walks']:
        yield f'<polyline points="{points(walk)}" fill="none" stroke="#fdf9ea" stroke-width="2.5"/>'
    for outline in data.get('blocks',[]):
        if len(outline) >= 3:
            yield (f'<polygon points="{points(outline)}" fill="#d7dfd9" '
                   'stroke="#aab7b0" stroke-width=".8" stroke-linejoin="round"/>')
    for link in roads['links']:
        path = points(row[:2] for row in link['samples'])
        if link['surface']=='bridge':
            yield f'<polyline points="{path}" fill="none" stroke="#68858c" stroke-width="{link["width"]}"/>'
        yield f'<polyline points="{path}" fill="none" stroke="#fffdf8" stroke-width="{link["width"]-.9}" stroke-linecap="round"/>'
    if overview and data.get('route'):
        yield (f'<polyline points="{points(data["route"])}" fill="none" stroke="#b8512c" '
               'stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/>')
        for x,y in (data['route'][0],data['route'][-1]):
            yield f'<circle cx="{x}" cy="{y}" r="8" fill="#b8512c" stroke="white" stroke-width="2"/>'
    for m in data['marks']:
        x,y = m['center']
        kind = m['kind']
        if kind in ('building','berth','pier'):
            color = {'building':'#a2b1ad','berth':'#89adb8','pier':DECK}[kind]
            if kind == 'building' and m.get('outline'):
                yield (f'<polygon points="{points(m["outline"])}" fill="{color}" '
                       'stroke="#71827b" stroke-width=".65" stroke-linejoin="round"/>')
            else:
                w,h = m['half']
                yield rect(x-w,y-h,2*w,2*h,color)
        if kind in ('tree','shrub','circle'):
            r = {'tree':1.9,'shrub':.64,'circle':m.get('half',[0])[0]}[kind]
            yield f'<circle cx="{x}" cy="{y}" r="{r}" fill="#789966"/>'
    for m in data['marks']:
        if m['kind'] in KIT and (not details or m['onDeck'] or m['kind']=='lifeRing'):
            yield symbol(KIT[m['kind']],*m['center'],radius)


def panel(body, x,y,w,h, cx,cy,scale):
    return (f'<svg x="{x}" y="{y}" width="{w}" height="{h}" overflow="hidden">'
            +rect(0,0,w,h,SEA)+f'<g transform="translate({w/2-cx*scale},{h/2-cy*scale}) scale({scale})">'
            +''.join(body)+'</g></svg>')


def start(w,h,title):
    return [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" '
            'font-family="Helvetica Neue,Arial,sans-serif">',f'<title>{escape(title)}</title>',
            rect(0,0,w,h,'#fffdf8'),text(28,44,title,25),text(w-81,44,'N ↑',18)]


def legend(names,y):
    for i,kind in enumerate(names):
        x = 36+158*i
        yield symbol(kind,x,y-5,6)
        yield text(x+13,y,kind)


def ruler(x,y,metres,scale):
    return rect(x,y,metres*scale,3,INK)+text(x+metres*scale+8,y+6,f'{metres} m',14)


def plan(data, roads):
    out = start(1130,875,'Harbor District  /  Streets and waterfront')
    out.extend(legend(list(SYMBOLS)[:5],79))
    out.append('<g id="map-core">'+panel(harbor(data,roads,1.55),28,105,724,724,15,-10,1.65)+'</g>')
    out.append('<g id="map-overview" style="display:none">'+panel(harbor(data,roads,1.55,overview=True),28,286,724,362,0,0,.46)+'</g>')
    out.append('<g id="scale-core">'+ruler(48,805,50,1.65)+'</g>')
    out.append('<g id="scale-overview" style="display:none">'+ruler(48,805,250,.46)+'</g>')
    out.append('<g onclick="showMap(\'core\')" style="cursor:pointer">'
               '<rect x="530" y="112" width="96" height="32" rx="8" fill="#fffdf8" stroke="#9aa8a6"/>'
               '<text x="578" y="133" text-anchor="middle" font-size="14" fill="#183339">Core</text></g>')
    out.append('<g onclick="showMap(\'overview\')" style="cursor:pointer">'
               '<rect x="634" y="112" width="104" height="32" rx="8" fill="#fffdf8" stroke="#9aa8a6"/>'
               '<text x="686" y="133" text-anchor="middle" font-size="14" fill="#183339">Two cells</text></g>')
    out.append('<script><![CDATA[function showMap(which){document.getElementById("map-core").style.display=which==="core"?"inline":"none";document.getElementById("map-overview").style.display=which==="overview"?"inline":"none";document.getElementById("scale-core").style.display=which==="core"?"inline":"none";document.getElementById("scale-overview").style.display=which==="overview"?"inline":"none";}]]></script>')
    piers = [m for m in data['marks'] if m['kind']=='pier']
    for i,m in enumerate(piers):
        x,y = m['center']
        w,h = m['half']
        top = 105+i*371
        out.append(text(782,top+18,f'{"Launch" if i==0 else "Liner"} pier    {2*h:g} × {2*w:g} m',18))
        out.append(panel(harbor(data,roads,.44,True),782,top+32,320,321,x,y,9))
        out.append(ruler(794,top+333,5,9))
    return ''.join(out)+'</svg>\n'


def overview(data, roads):
    out = start(1130,875,'Harbor District  /  Two 750 m cells')
    out.extend(legend(list(SYMBOLS)[:5],79))
    out.append(text(220,112,'Cell 27  ·  West',16))
    out.append(text(720,112,'Cell 28  ·  East',16))
    out.append(panel(harbor(data,roads,1,overview=True),28,128,1074,536,0,0,.70))
    out.append(ruler(48,706,250,.70))
    route = data['route']
    length = sum(((a[0]-b[0])**2+(a[1]-b[1])**2)**.5 for a,b in zip(route,route[1:]))
    out.append(rect(48,752,42,5,'#b8512c'))
    out.append(text(103,760,f'West gate to east gate  ·  {length/1000:.2f} km along the navigation graph',18))
    out.append(text(48,800,'The dashed line marks the shared cell boundary at X = 0. North is toward negative Z.',15))
    return ''.join(out)+'</svg>\n'


def reference(data):
    for faces in data['pierSurfaces'].values():
        for x,y,u,v,s,t,*_ in faces:
            tri = points([(x,-y),(x+u,-y-v),(x+s,-y-t)])
            yield f'<polygon points="{tri}" fill="{DECK}" stroke="{DECK}" stroke-width=".3"/>'
    for row in data['placements']:
        x,y = float(row['X (m)']),-float(row['Y (m)'])
        if not row['Map symbol']:
            yield f'<circle cx="{x}" cy="{y}" r="1.25" fill="#adbfc2"/>'
    for row in data['placements']:
        kind = row['Map symbol']
        if kind:
            yield symbol(kind,float(row['X (m)']),-float(row['Y (m)']),2.7)


def comparison(data, roads, pc):
    out = start(1460,858,'Beach piers  /  Static placements at the same scale')
    out.extend(legend(SYMBOLS,80))
    for i,(name,cx,cy) in enumerate([('Santa Maria Beach',360,1860),('Verona Beach',856,1860),
                                     ('Harbor District',50,0)]):
        x = 28+i*475
        out.append(text(x,130,name,20))
        body = reference(pc) if i<2 else harbor(data,roads,2.7)
        out.append(panel(body,x,150,452,624,cx,cy,.88))
        out.append(ruler(x,798,100,.88))
    out.append(text(28,838,'Shared-scale waterfronts  ·  Gold shows deck surfaces. Grey dots show other PC object origins. The PC crops omit terrain.',15))
    return ''.join(out)+'</svg>\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('snapshot',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--reference',type=Path)
    args = parser.parse_args()
    data = json.loads(args.snapshot.read_text())
    roads = json.loads((Path(__file__).resolve().parents[1]/'Data/roads.json').read_text())
    args.output.write_text(plan(data,roads))
    print(args.output)
    overview_path = args.output.with_name('harbor-overview.svg')
    overview_path.write_text(overview(data,roads))
    print(overview_path)
    if args.reference:
        path = args.output.with_name('pier-comparison.svg')
        path.write_text(comparison(data,roads,json.loads(args.reference.read_text())))
        print(path)


if __name__ == '__main__':
    main()
