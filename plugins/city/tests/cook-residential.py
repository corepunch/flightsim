"""Small deterministic four-house fixture. Use ResidentialReview to test/render the cooked game mesh."""
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import shapely as geo
import numpy as np
from city.buildings.facades import DistrictBuildings
from city.buildings.houses import HOUSES, house_roof_height, sheltered_door
from city.buildings.architecture import Elevation
from city.buildings.compiler import EntranceGround
from city.district import terrain
from city.survey import Survey
from city.terrain.mesh import WALK,ROAD

def check_clearances():
    city=terrain([[0,0],[0,0]])
    home=HOUSES['villa']; shape=geo.box(0,0,9,7)
    plan=Elevation(np.array([0.,0.]),np.array([1.,0.]),9,0,0,3.2,1,home.style,71,False,(4.5,),0,shape)
    plan.door_tags={4.5:{'entrance':'main'}}
    def fit(patches,neighbors):
        solids=[]
        result=sheltered_door(plan,home,EntranceGround(city,patches),geo.STRtree([shape,*neighbors]),
                             lambda p,b,t:solids.append((p,b,t)))
        return result,solids
    normal,posts=fit([],[])
    assert normal and normal.post and len(posts)==len(normal.supports)+1
    for geometry,b,t in posts[:-1]:
        assert not geometry.intersects(geo.box(3.55,-4,5.45,0)) and b<=0<t
    # Shared sidewalk across the yard: no posts in the walk, no floating two-metre canopy.
    short,solids=fit([(geo.box(0,-3,9,-.08),WALK)],[])
    assert short and short.post==0 and short.depth<=1.06 and len(solids)==1
    # A neighbor or actual carriageway against the door precludes *all* porch geometry/solids.
    obstruction=geo.box(0,-3,9,-.13)
    for patches,neighbors in (([(obstruction,ROAD)],[]),([],[obstruction])):
        missing,solids=fit(patches,neighbors)
        assert not missing and not solids

def cook(output, *, slope=False):
    check_clearances()
    survey=Survey(); city=terrain([[0,0],[90,90]] if slope else [[0,0],[0,0]])
    road=geo.box(-10,-13,110,-7); walk=geo.box(-10,-7,110,-5)
    paving=[(road,ROAD),(walk,WALK)]
    rows=[]; objects=[]; doors=[]
    for i,(use,w,d,n,roof) in enumerate((
        ('villa',13,10,2,'hipped'),('bungalow',10,8,1,'hipped'),
        ('cottage',8,7,1,'gabled'),('shack',6,6,1,'gabled'))):
        x=i*24
        # A villa with a short street-facing return beside its projecting wing.
        corners=([(x,0),(x+w-1.65,0),(x+w-1.65,1.58),(x+w,1.58),(x+w,d),(x,d)]
                 if i==0 else [(x,0),(x+w,0),(x+w,d),(x,d)])
        shape=geo.Polygon(corners)
        rise=house_roof_height(use,shape)
        h=3.35*n+rise
        objects.append((shape,{'building':use,'building:levels':str(n),'roof:shape':roof,
            'roof:height':rise,'height':h,'platted':True,'authored_address':True}))
        rows.append((shape,h,0))
        cx=x+w*(.5 if i!=1 else .32)
        point=geo.Point(cx,0)
        doors.append(point); survey.main_doors.add(point.coords[0])
        survey.door_tags.append(dict(entrance='main',address_use=use))
        paving.append((geo.box(cx-.7,-5,cx+.7,0),WALK))
    survey.set_buildings(objects); survey.doors=geo.STRtree(doors)
    c=DistrictBuildings(city,dict(poi=[],landuse=[],water=[]),
                        [(geo.LineString([(-10,-10),(110,-10)]),'residential')],survey,paving)
    output.mkdir(exist_ok=True,parents=True)
    c.compile(output,rows)
    assert c.counts['residential porches']==4,c.counts

if __name__=='__main__': cook(Path(sys.argv[1]),slope='--slope' in sys.argv[2:])
