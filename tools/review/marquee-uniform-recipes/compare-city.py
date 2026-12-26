#!/usr/bin/env python3
"""Whole-city strict parity and real measured resource/actual pick receipts."""
import collections, json, pathlib, re, statistics, struct, sys
from PIL import Image,ImageDraw
root=pathlib.Path(sys.argv[1]);W,H=960,540
hours={'day':('baseline-day1','uniform-day1','uniform-day2','baseline-day2'), 'night':('baseline-night1','uniform-night1')}
phase_pattern=r'^MEM (\S+) physical=(\d+) resident=(\d+) liveHeap=(\d+) liveBlocks=(\d+) gpuAllocated=(\d+)$'
state_pattern=r'^STATE site=(\d+) nodes=(\d+) distinctGeometry=(\d+) digest=([0-9a-f]+) materials=(\d+) appRecipes=(\d+) marqueeRecipes=(\d+) marqueeIdentities=(\S+)$'

def log(label):return (root/f'{label}.log').read_text()
def memory(text):return {m[0]:tuple(map(int,m[1:])) for m in re.findall(phase_pattern,text,re.M)}
def rays(text):return re.findall(r'^(?:SITE|PICK) .*$',text,re.M)
def states(text):return re.findall(state_pattern,text,re.M)

def state_identity(text):
    # The only intended variation is app shader recipe counts; all actual
    # geometry/pose, material identities and finish-role identities must match.
    return [s[:5]+s[7:] for s in states(text)]

def raw(label,i):
    data=(root/f'{label}-site{i}.bgra').read_bytes();assert len(data)==W*H*4
    return data

def pixels(a,b):
    changed=0;total=0;maximum=0;pixel_changes=0
    for i in range(0,len(a),4):
        ds=[abs(a[i+j]-b[i+j]) for j in range(4)];pixel_changes+=any(ds);changed+=sum(d!=0 for d in ds);total+=sum(ds);maximum=max(maximum,*ds)
    return changed,pixel_changes,total/len(a),maximum

ok=True
# Actual canonical mesh material-role and 128² high precision triangle census.
slot_logs={n:(root/f'{n}-slots.log').read_text() for n in ('baseline','uniform')}
for name,text in slot_logs.items():
    print('REAL_MAP_CENSUS',name)
    print('\n'.join(re.findall(r'^(?:CENSUS|MARQUEE|REAL_SAMPLE).*$',text,re.M)))
assert re.findall(r'^(?:MARQUEE|REAL_SAMPLE).*$',slot_logs['baseline'],re.M)==re.findall(r'^(?:MARQUEE|REAL_SAMPLE).*$',slot_logs['uniform'],re.M),'Census triangle/finish/actual sample scope changed'
# All physical slot/identity totals unchanged; only recipe text identities vary.
normalize=lambda text: [re.sub(r'appRecipeDictionaries=\d+/\d+', 'appRecipeDictionaries=VALUE', row) for row in re.findall(r'^CENSUS .*$',text,re.M)]
assert normalize(slot_logs['baseline'])==normalize(slot_logs['uniform']) and len(normalize(slot_logs['baseline']))==4,'Actual whole-map palette identity/slot census mismatch'
left=(root/'baseline-slots.rgba').read_bytes();right=(root/'uniform-slots.rgba').read_bytes();assert len(left)==len(right)>0 and len(left)%(128*128*8)==0
print('REAL_MAP_NATIVE_RGBA16F',len(left)//(128*128*8),'captures',len(left)//2,'components; exact bytes',left==right);ok&=left==right

for hour,labels in hours.items():
    control=labels[0];reference=log(control);base_mem=collections.defaultdict(list);candidate_mem=collections.defaultdict(list)
    print('HOUR',hour,'actual full HRenderer',W,H)
    control_valid=len(rays(reference))==6 and len(states(reference))==3;print('CONTROL_COMPLETE',hour,control_valid,'site/pick rows',len(rays(reference)),'state rows',len(states(reference)));ok &= control_valid
    for label in labels:
        text=log(label);mem=memory(text);assert 'empty' in mem and 'site2-steady' in mem,label
        same_picks=(len(rays(text))==6 and rays(text)==rays(reference));same_state=len(states(text))==3 and state_identity(text)==state_identity(reference)
        print('STATE_MATCH',hour,label,'same_actual_sites_picks',same_picks,'same_scene_packet_digest',same_state,'recipe_counts',[s[5:7] for s in states(text)])
        ok &= same_picks and same_state
        for phase,v in mem.items():
            target=base_mem if label.startswith('baseline') else candidate_mem
            target[phase].append((v,tuple(x-y for x,y in zip(v,mem['empty']))))
        for site in range(3):
            a=raw(control,site);b=raw(label,site);difference=pixels(a,b)
            print('PIXEL',hour,site,control,label,'changedRGBA',difference[0],'changedPixels',difference[1],'MAE',f'{difference[2]:.9f}','max',difference[3]);ok &= difference[0]==0
            # Only one pair per hour, derived from actual matched framebuffer.
            if label in (control,labels[1]):
                Image.frombytes('RGBA',(W,H),b,'raw','BGRA').convert('RGB').save(root/f'{label}-site{site}.jpg',quality=90)
    for phase in ('world-loaded','site0-ready','site0-first','site0-steady','site1-steady','site2-steady','renderer-released'):
        for name,group in [('baseline',base_mem),('uniform',candidate_mem)]:
            rows=group[phase];absolute=tuple(int(statistics.median(col)) for col in zip(*(r[0] for r in rows)));delta=tuple(int(statistics.median(col)) for col in zip(*(r[1] for r in rows)))
            print('MEMMED',hour,phase,name,'absolute',absolute,'increment',delta,'all',rows)
for name in ('baseline','uniform'):
    text=log(name+'-trace');phase='site2-steady';obs=re.findall(r'^OBSERVE '+phase+r' .*$',text,re.M)
    assert len(obs)==1,(name,obs)
    print('PUBLIC_METAL',name,obs[0]);print('PUBLIC_METAL_RELEASED',name,*re.findall(r'^OBSERVE renderer-released .*$',text,re.M))
    reference=log(name+'-day1');same_picks=len(rays(text))==6 and rays(text)==rays(reference);same_state=len(states(text))==3 and state_identity(text)==state_identity(reference)
    print('TRACE_STATE',name,'sameActualPicks',same_picks,'sameSceneDigest',same_state);ok &= same_picks and same_state

print('Full city actual exact pixels + state + picks + actual sampled mesh parity:',ok)
assert ok,'No production promotion: actual matched native full scene or real sample parity not established'
