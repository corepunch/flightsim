"""Causal comparison of the same actual driver input and original street.
The observer records the real native controller's row and returned demands.
"""
import sys,json,collections
from pathlib import Path
root=Path(sys.argv[1])
def load(label):
    log=(root/(label+'.log')).read_text();rows=[]
    for l in log.splitlines():
        p=l.split('\t')
        if p[0]!='CONTROLLER':continue
        assert len(p)==24,p
        (_,t,npc,driver,x,z,yaw,speed,px,pz,pyaw,pspeed,along,side,oldWidth,actualWidth,gap,old,actual,drive,brake,clear,halfY,pHalfY)=p
        rows.append(dict(t=float(t),npc=npc,driver=driver,pose=tuple(map(float,(x,z,yaw,speed,px,pz,pyaw,pspeed))),along=float(along),side=float(side),oldWidth=float(oldWidth),actualWidth=float(actualWidth),gap=float(gap),old=int(old),actual=int(actual),drive=float(drive),brake=float(brake),clear=float(clear)))
    assert rows and all(r['driver']=='sitepark-223939433' for r in rows)
    event=[r for r in rows if r['actual'] and not r['old'] and r['gap']<=.9]
    print(label,'actual controlled samples',len(rows),'oriented near conflicts',len(event),'braking',sum(r['brake']>0 for r in event),'propulsion',sum(r['drive']>0 for r in event))
    print(label,'actual actor conflicts',collections.Counter(r['npc'] for r in event))
    for l in log.splitlines():
        if l.startswith(('ACTUAL DRIVE BLOCK','PASS REAL VEHICLE','FAILED PRIVATE','DRIVE PHYSICAL','ACTUAL FITTED CARS')):print(label,l)
    return rows,log
a,la=load('before');b,lb=load('after')
first=None
for old,new in zip(a,b):
    if old!=new:
        first=(old,new);break
assert first, 'no real native control difference'
u,v=first
print('FIRST ACTUAL CONTROLLER DIFFERENCE',json.dumps(first))
assert (u['t'],u['npc'],u['driver'],u['pose'])==(v['t'],v['npc'],v['driver'],v['pose']), 'actual world diverged before recorded controller change'
assert not u['old'] and u['actual'] and v['actual'] and u['side']>=u['oldWidth'] and u['side']<u['actualWidth']
assert v['drive']<=u['drive'] and v['brake']>=u['brake'] and (v['drive']!=u['drive'] or v['brake']!=u['brake'])
assert 'FAILED PRIVATE RETURN sitepark-223939433' in la or 'FAILED PRIVATE OUT sitepark-223939433' in la,'baseline real driveway failure did not reproduce'
assert (root/'before.rc').read_text().strip()=='1' and (root/'after.rc').read_text().strip()=='0'
assert 'PASS REAL VEHICLE sitepark-223939433' in lb and 'ACTUAL FITTED CARS 1 attempted, 1 entered, 1 physical cold boundaries restored, 0 failures' in lb
# Same actual motorist should continue after the player's body leaves its lane.
actor=v['npc'];post=[r for r in b if r['npc']==actor and r['t']>v['t'] and not r['actual'] and r['pose'][3]>.5]
print('ACTUAL SAME ACTOR CLEARED BODY',actor,len(post),'remaining actual speed samples',[(r['t'],r['pose'][3]) for r in post[:5]])
assert post,'same ordinary traffic actor never seen resuming after physical clearance'
print('PASS: identical real first body state; only actual oriented lane conflict begins earlier braking, real NPC later moves on; ordinary player physically returns.')
