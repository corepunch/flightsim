"""Station-local prop placement. Separate models, shared BSP clearance.

Existing collision proxies and inventory slots are never shifted. Extra
detail is deliberately hosted by a named existing table, rack, roller bed,
or wall with its physical surface and ordinary pedestrian lanes preserved.
"""
from math import cos,sin,pi


def dress_props(w):
    # All crate variants occupy the original 1.4m storage envelope. Keep the
    # dynamic inventory slots identical, including their order.
    crate_types={
      'drift':['FreightCase','MedSupply','CryoCanister','Crate','FreightCase','CryoCanister','FreightCase','MedSupply','Crate'],
      'sluice':['CryoCanister','FreightCase','Crate'],
      'cinder':['FreightCase','CryoCanister','Crate','MedSupply'],
      'helix':['MedSupply'],
    }
    crate_index=0
    for row in w.props:
        mesh=row['mesh'];pos=tuple(row['pos'])
        if mesh=='Crate' and not row.get('cargo'):
            variants=crate_types.get(w.name,[])
            if crate_index<len(variants):row['mesh']=variants[crate_index]
            crate_index+=1
        if w.name=='drift':
            # Authored lift/pallet overlays raise these two exact host decks.
            # Only the visual origin changes; the original foot collision
            # boxes were created before dressing and keep their full envelope.
            if pos==(27.4,0,12.5) and mesh=='CargoLoader':row['pos'][1]=.08
            if pos==(-33.2,0,40.5) and mesh=='Crate':row['pos'][1]=.18
        if w.name=='helix':
            if mesh=='Console' and pos==(-19.45,0,22.28):row['mesh']='MedConsole'
            if mesh=='Console' and pos in ((-1.9,1.,41.),(1.9,1.,41.)):row['mesh']='BridgeConsole'
            if mesh=='CargoLoader':row['mesh']='ToolCart'
        if w.name=='sluice' and mesh=='CargoLoader':row['mesh']='ToolCart'
        if w.name=='ship' and mesh=='Console':row['mesh']='BridgeConsole'
    def mount(mesh,pos,yaw,host):
        w.place(mesh,pos,yaw=yaw)
        w.props[-1]['mount']=host
    # Cups / hot drink machine on the actual bar top; the counter's original
    # 3.6m collision proxy stays as the walkway boundary.
    for row in list(w.props):
        if row['mesh']!='BarCounter' or w.name=='freeport':continue
        x,y,z=row['pos'];a=row['yaw'];c,s=cos(a),sin(a)
        for mesh,dx,dz in (('GalleyUrn',-.90,-.05),('MugTray',.68,.04)):
            mount(mesh,(round(x+c*dx+s*dz,6),y+1.14,round(z-s*dx+c*dz,6)),a,'bar-counter')
    n=w.name
    if n=='drift':
        mount('FreightCase',(-22.74,1.49,51.62),0,'receiving-rack-middle')
        mount('FreightCase',(-19.25,1.0,51.53),0,'receiving-roller-bed')
        mount('ReceivingDeskControls',(-14.855,0,52.94),0,'receiving-console-skin')
        for side in (-1,1):
            x=side*8.15
            mount('DeskTerminal',(x,1.03,74.10),pi,'customs-counter')
            mount('InstrumentTray',(x+side*.56,1.03,74.60),pi,'customs-counter')
        # The four story hangar support columns are already authored solid.
        # Small wall units are kept beyond the port flight aperture.
        mount('ServiceJunction',(-35.795,1.12,35.6),pi/2,'hangar-west-wall')
        mount('Extinguisher',(35.795,1.12,33.4),-pi/2,'hangar-east-wall')
    elif n=='sluice':
        mount('ValvePanel',(-6.0,1.20,39.795),pi,'filtration-north-wall')
        mount('ServiceJunction',(6.0,1.20,39.795),pi,'filtration-north-wall')
    elif n=='cinder':
        # The previous wall valve at z30.5 faced the open pit, not a
        # personnel floor. Actual operator rounds use the existing rear deck.
        mount('FurnaceServicePanel',(-23.795,1.24,37.3),pi/2,'foundry-west-wall')
        mount('WallToolBoard',(-23.795,1.16,35.0),pi/2,'foundry-west-wall')
    elif n=='helix':
        mount('ClinicalAnalyzer',(-20.24,.98,13.89),0,'infirmary-worktop')
        mount('SampleCase',(-19.20,.98,13.87),0,'infirmary-worktop')
    elif n=='freeport':
        # The physical mess has actual recessed wash, cooker and chilled
        # storage; fit separate Scener hardware to those existing surfaces,
        # not overlapping the original queue, steward lane or practicals.
        mount('GalleyWashKit',(5.50,0,28),-pi/2,'galley-wash-fitted')
        mount('GalleyDishRack',(6.87,.99,28),-pi/2,'galley-wash-counter')
        mount('GalleyHotLine',(5.50,0,31.25),-pi/2,'galley-hot-fitted')
        mount('GalleyCookware',(6.20,1.05,31.25),-pi/2,'galley-hot-counter')
        mount('GalleyChiller',(7.06,0,29.61),-pi/2,'galley-chiller-fitted')
        mount('GalleyUrn',(7.10,.99,34.07),-pi/2,'galley-serving-top')
        mount('MugTray',(6.11,1.77,34.40),-pi/2,'galley-serving-high-shelf')
        for z,y in ((33.99,.40),(34.57,.40),(33.96,1.44)):
            mount('GalleyTrayStack',(6.05,y,z),-pi/2,'galley-serving-shelf')
        mount('GalleyMealTray',(6.06,1.44,34.77),-pi/2,'galley-serving-shelf')
        mount('GalleyTrayStack',(7.51,.31,32.85),-pi/2,'galley-pantry-shelf')
        mount('MugTray',(7.46,.93,32.85),-pi/2,'galley-pantry-shelf')
        mount('GalleyTrayStack',(7.58,1.61,32.85),-pi/2,'galley-pantry-shelf')
        mount('GalleyMealTray',(-6.02,.82,32.54),.18,'galley-table')
        mount('GalleyMealTray',(-5.30,.82,32.96),-2.85,'galley-table')
        mount('MugTray',(-5.7,.82,33.42),0,'galley-table')
        mount('GalleyTrayStack',(-1.84,.82,28.76),-.12,'galley-table')
        mount('GalleyUrn',(-1.22,.82,29.24),pi,'galley-table')
        mount('TrayReturnBadge',(.88,.65,34.90),pi,'galley-tray-return')
        mount('MessNotice',(-4.4,1.25,35.795),pi,'mess-north-wall')
        mount('MessWasteSort',(-7.75,.57,35.27),pi,'mess-return-trunk')
    elif n=='ship':
        # Cargo sideboard positions are between (not in front of) the large
        # BSP lashing machinery. Main aisle and doors remain untouched.
        mount('WallToolBoard',(-4.795,1.10,9.70),pi/2,'hold-west-wall')
        mount('Extinguisher',(4.795,1.10,13.65),-pi/2,'hold-east-wall')
        mount('ServiceJunction',(3.395,1.15,25.15),-pi/2,'bridge-east-wall')
