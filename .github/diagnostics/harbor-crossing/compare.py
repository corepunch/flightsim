"""Analyze only observed native positions/graph states; never the intended route alone."""
import csv,sys,gzip,json,collections,math
from pathlib import Path
def observe(path):
    history=collections.defaultdict(list);buses=[]
    for row in open(path):
        c=row.rstrip().split('\t')
        if c[0]=='P':
            _,t,site,key,x,z,goal,node,kind,dwell,speed,age,back,home,work=c
            history[key].append((int(t),int(site),float(x),float(z),int(goal),int(node),int(kind),int(dwell),float(speed),float(age),int(back),int(home),int(work)))
        if c[0]=='B':buses.append(c)
    assert any(line.startswith('END real=460') for line in open(path)) and history and buses
    report={}
    for site,(z,e,w) in enumerate(((-140.9,43080,43081),(-11.1,43082,43083))):
        transitQueue=0;stalled=[];cross=[];dw=[];admitted=set();count=0;ageSecs=0
        for key,track in history.items():
            phase=0;last=0;maxFrozen=0;start=None;fref=None;lastgoal=None
            for t,si,x,y,goal,node,kind,dwell,spd,age,retreat,home,work in track:
                if si!=site:phase=0;start=None;continue
                if t-last>15:phase=0;start=None
                last=t;count+=1
                if .0<=x-818.<=24 and abs(y-z)<=1.3 and node in (e,w):admitted.add(key)
                if abs(y-z)>2.:phase=0
                elif phase==0:
                    if node==e and x>840.3:phase=1
                    elif node==w and x<819.7:phase=-1
                elif phase==1 and node==e and 823<x<833:phase=2
                elif phase==-1 and node==w and 827<x<838:phase=-2
                elif (phase==2 and node==w and x<819) or (phase==-2 and node==e and x>841):cross.append([key,round(t/60,1)]);phase=0
                if dwell:dw.append((key,t));start=None;continue
                if start is None or t-start<0 or lastgoal!=goal or math.dist((x,y),fref)>.6:
                    start=t;lastgoal=goal;fref=(x,y)
                frozen=(t-start)/60
                if frozen>=30:ageSecs+=.25;transitQueue+=kind==4
                maxFrozen=max(maxFrozen,frozen)
            if maxFrozen>=30:stalled.append([key,round(maxFrozen,2)])
        report[('south','north')[site]]=dict(seen=len({k for k,track in history.items() if any(q[1]==site for q in track)}),admitted=len(admitted),fullyCrossed=cross,personSeconds=count*.25,longWaitPersonSeconds=ageSecs,transitLongSeconds=transitQueue*.25,over30=sorted(stalled,key=lambda p:-p[1]),dwellSamples=len(dw))
    subject=history.get('resident-41280',[]);assert subject
    print('ORIGINAL',path.stem,'start',subject[0],'end',subject[-1],'goal-changes',list(dict.fromkeys((q[4],q[6],q[11],q[12]) for q in subject)))
    return report
a,b=map(Path,sys.argv[1:]);ra=observe(a);rb=observe(b)
for name,r in [('before',ra),('after',rb)]:
 for loc,site in r.items():print(name,loc,'fullyCrossed',len(site['fullyCrossed']),'admitted',site['admitted'],'longWaitingActorSeconds',site['longWaitPersonSeconds'],'transitLong',site['transitLongSeconds'],'persistentPeople',len(site['over30']),'worst',site['over30'][:5])
print(json.dumps(dict(before=ra,after=rb),indent=2))

# Exact selected waypoints at successful original strip calls before any
# newly admitted real room detour. The passive observer never chooses a route.
def chosen(path):
    picks={};rooms=[]
    for line in open(path):
        c=line.rstrip().split('\t')
        if c[0]=='J':picks[tuple(c[1:6])]=tuple(c[6:])
        elif c[0] in ('ROOMPASS','ROOMSHOULDER'):rooms.append(c)
    return picks,rooms
j0,r0=chosen(a);j1,r1=chosen(b)
firstChanged=min((k for k in j0.keys()&j1.keys() if j0[k]!=j1[k]),default=None)
print('ACTUAL CHOSEN STRIP MATCHES',sum(j0[k]==j1[k] for k in j0.keys()&j1.keys()),'of',len(j0.keys()&j1.keys()),'first changed at same pose',firstChanged,
      'old',j0.get(firstChanged),'new',j1.get(firstChanged))
# The pinned stock trace predates this observer. Only candidate rows provide
# direct evidence of successful native shoulder recovery.
print('CANDIDATE SIGNED ROOM RECOVERY',len(r1),'examples',r1[:30])
north_recoveries=[row for row in r1 if row[0]=='ROOMSHOULDER'
                  and abs(float(row[8])-818.0)<1.5 and abs(float(row[9])+11.1)<1.1]
print('NORTH WEST SIGNED APPROACH RECOVERY',north_recoveries[:12])
# Independent route-level diagnostic is observation only. Every reported
# signed gate and lane comes from a natural resident's actual path.
for label,path in [('before',Path(sys.argv[1])),('after',Path(sys.argv[2]))]:
    ids=collections.defaultdict(set)
    for line in open(path):
        c=line.rstrip().split('\t')
        if c[0]!='L':continue
        _,tick,site,key,x,z,sx,sz,nx,nz,gate,nxt,wait=c
        center=-140.9 if site=='0' else -11.1
        direction='east' if float(nx)>float(sx) else 'west'
        offset=round(float(sz)-center,2)
        assert abs(float(nz)-float(sz))<=.12+1e-4
        ids[site,direction,offset].add(key)
    print('ACTUAL NATURAL SIGNED GATES',label,sorted((k,len(v)) for k,v in ids.items()))
for label,path in [('before',Path(sys.argv[1])),('after',Path(sys.argv[2]))]:
    moves=collections.defaultdict(list)
    for line in open(path):
        c=line.rstrip().split('\t')
        if c[0]!='Y':continue
        _,tick,site,key,x,z,qx,qz,lead,index=c
        moves[(site,key,lead,qx,qz,index)].append((float(tick)/60,float(x),float(z)))
    print('ACTUAL RECIPROCAL YIELD ROUTES',label,[(k,round(v[0][0],1),round(v[-1][0],1),round(math.dist(v[0][1:],v[-1][1:]),3)) for k,v in sorted(moves.items()) if len(v)>2][:18])
# Audit the real grant/eligible-denial sequence and measured CPU (not FPS).
# Same fixed actors, 60Hz and observer. Timestamps/positions printed to 1mm.
for label,path in [('before',Path(sys.argv[1])),('after',Path(sys.argv[2]))]:
    owner=None;live=[];remote=collections.Counter();examples=[];unjustified=[];grants=denials=0;mode=None;cost=None
    for line in open(path):
        if line.startswith('BYPASS_COST '):
            cost=dict(x.split('=',1) for x in line.split()[1:]);continue
        c=line.rstrip().split('\t')
        if c[0]!='R':continue
        _,tick,site,key,x,z,old,new,retry,granted,result,nxt,end=c
        now=float(tick);point=(float(x),float(z));local=float(new)<0
        if mode is None:mode='local' if local else 'global'
        assert (mode=='local')==local
        live=[q for q in live if q[0]>now-.0011]
        if granted=='1':
            grants+=1
            if local:
                # The review only rounds native grant time and position.
                # A physically overlapping second grant before expiry
                # is never allowed.
                assert not any(q[0]>now+.0011 and math.dist(q[2:],point)<9.997 for q in live)
                live.append((now+.07,key,*point))
            else:owner=(float(new),key,site,*point)
        else:
            denials+=1
            if local and not any(math.dist(q[2:],point)<=10.004 for q in live) and len(live)<140:
                unjustified.append((tick,key,point))
            elif not local and owner and abs(owner[0]-float(old))<.002 and now<owner[0] and math.dist(point,owner[3:])>24:
                remote[(site,owner[2])]+=1
                if len(examples)<12:examples.append((tick,key,owner[1],round(math.dist(point,owner[3:]),2)))
    assert cost and mode==cost['mode'] and grants==int(cost['grants']) and denials==int(cost['eligibleDenials'])
    assert not unjustified,unjustified[:20]
    print('ACTUAL PASSING CPU / GRANTS',label,cost)
    print('ACTUAL DISTANT GLOBAL BYPASS DENIALS',label,dict(remote),'examples',examples)
# Actual reciprocal/wait-for body dependency cycles. C already uses exact
# native <.64 contact; its printed .001 rounding can legitimately give
# .640. This is diagnostic only, never a substitute for complete rides or
# the predefined absolute/proportional wait gates below.
def classify(rows):
 snapshots=collections.defaultdict(dict)
 for l in rows:
  a=l.split('\t');k=a[0]
  if k not in ('P','C','Y'):continue
  t=int(a[1]);site=int(a[2]);person=a[3]
  if site<0 or t%60:continue
  snapshots[t,site].setdefault(person,{})[k]=a
 cycles=collections.Counter();records=[]
 for (t,s),people in sorted(snapshots.items()):
  dep={}
  for name,k in people.items():
   p=k.get('P');c=k.get('C');y=k.get('Y')
   if not p or float(p[10])>.05 or int(p[9]):continue
   if c and int(c[11])==0 and c[13]!='-' and float(c[14])<=.640:
    dep[name]=c[13]
   elif y and math.dist(tuple(map(float,y[4:6])),tuple(map(float,y[6:8])))<.06 and y[8] in people:
    other=people[y[8]].get('P')
    if other and math.dist(tuple(map(float,p[4:6])),tuple(map(float,other[4:6])))<=2.35:
     dep[name]=y[8]
  done=set()
  for p in dep:
   if p in done:continue
   chain=[];seen={}
   while p in dep and p not in done and p not in seen:
    seen[p]=len(chain);chain.append(p);p=dep[p]
   if p in seen:
    cycle=tuple(sorted(chain[seen[p]:]));cycles[s,cycle]+=1;records.append((t//60,s,cycle))
   done.update(chain)
 return cycles,records
for label,path in [('before',Path(sys.argv[1])),('after',Path(sys.argv[2]))]:
    cycles,records=classify(open(path))
    print('ACTUAL RECIPROCAL BODY CYCLE-SECONDS',label,sum(cycles.values()),[(key,n) for key,n in cycles.most_common(12)])
# Find the first observed position difference and the preceding real
# city-wide grant in each trace, independently for each crossing.
def positions_and_grants(path):
    positions,grants={},[]
    with open(path) as trace:
        for line in trace:
            row=line.rstrip().split('\t')
            if row[0]=='P' and row[2] in ('0','1'):
                positions[(int(row[1]),row[2],row[3])]=row[4:6]
            elif row[0]=='R' and row[9]=='1':
                grants.append((float(row[1]),row[2],row[3],row[4:6]))
    return positions,grants

stock_positions,stock_grants=positions_and_grants(sys.argv[1])
candidate_positions,candidate_grants=positions_and_grants(sys.argv[2])
tracked=stock_positions.keys()|candidate_positions.keys()
for site,name in (('0','south'),('1','north')):
    first=min((key for key in tracked if key[1]==site and
               stock_positions.get(key)!=candidate_positions.get(key)),default=None)
    if first is None:
        print('FIRST POSITION DIFFERENCE',name,'none')
        continue
    seconds=first[0]/60
    print('FIRST POSITION DIFFERENCE',name,first,stock_positions.get(first),candidate_positions.get(first))
    for label,grants in (('stock',stock_grants),('candidate',candidate_grants)):
        owners=[grant for grant in grants if grant[0]<=seconds]
        print('PRECEDING RECOVERY GRANT',name,label,owners[-1] if owners else None)

historical={
    'south': (1.05*3177.75, .6720, 3),
    'north': (3455.50, .6764878621769773, 1),
}
failures=[]
for node,(historic_limit,historic_share,historic_crossings) in historical.items():
    stock,candidate=ra[node],rb[node]
    stock_wait,candidate_wait=stock['longWaitPersonSeconds'],candidate['longWaitPersonSeconds']
    stock_share=stock_wait/stock['personSeconds']
    candidate_share=candidate_wait/candidate['personSeconds']
    crossings=len(candidate['fullyCrossed'])
    print('COMPARE',node,'absolute long-wait seconds',stock_wait,candidate_wait,
          'fraction of person-seconds',stock_share,candidate_share)
    if crossings<max(len(stock['fullyCrossed']),historic_crossings):
        failures.append(f'{node}: fewer natural complete crossings')
    if candidate_wait>1.05*stock_wait and candidate_share>stock_share:
        failures.append(f'{node}: current stock wait limits exceeded')
    if candidate_wait>historic_limit and candidate_share>historic_share:
        failures.append(f'{node}: historical wait limits exceeded')
if not north_recoveries:
    failures.append('north-west: no witnessed successful signed-mouth recovery')
assert not failures, failures
