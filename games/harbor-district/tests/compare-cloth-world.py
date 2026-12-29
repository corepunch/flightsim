"""Gate actual paired native campaigns. A base-cast change cannot hide a
motion, seat or identity-set difference, nor average out a local clone increase.
"""
import argparse,json,collections
from pathlib import Path
import numpy as np
def main():
 a=argparse.ArgumentParser(description=__doc__);a.add_argument('stock',type=Path);a.add_argument('candidate',type=Path);a.add_argument('--out',type=Path,required=True);a.add_argument('--pilot',action='store_true');q=a.parse_args()
 def load(d):return {p.stem:json.loads(p.read_text())for p in d.glob('*.json')}
 old,new=load(q.stock),load(q.candidate);assert old.keys()==new.keys() and old
 if not q.pilot:assert len(old)==82,(len(old),len(new))
 exact=[];fail=[];severe=[];allknown={};coldOverlap=0;revisited=set();totals=collections.defaultdict(lambda:[np.zeros(4,'i8'),np.zeros(4,'i8')]);changedBase=0;changedFamily=0;benchChanges=[]
 male={'street','local','hoodie','cruz','drew','hank','rico'}
 for site in sorted(old):
  a,b=old[site],new[site];assert a['control'] and not b['control'];assert a['site']==b['site']==site
  # The actual originally authorized stance, cadence and contact radius.
  for k in ('stance','seconds','radius','interval','sampleCount'):assert a[k]==b[k],(site,k,a[k],b[k])
  for k in ('motion','extended','vehicles','personSamples','carSamples','gaitSamples','pairs','maxActive','benchSamples'):
   if a[k]!=b[k]:fail.append([site,k,a[k],b[k]])
  if a['benchIDs']!=b['benchIDs']:benchChanges.append([site,a['benchSamples'],b['benchSamples'],a['benchIDs'],b['benchIDs']])
  A,B=a['identities'],b['identities'];shared=set(A)&set(B)
  if A.keys()!=B.keys():fail.append([site,'actual resident IDs',len(A),len(B),len(shared)])
  for k in shared:
   changedBase+=int(A[k][0]!=B[k][0]);changedFamily+=int((A[k][0]in male)!=(B[k][0]in male))
  for k,val in B.items():
   if k in allknown:assert allknown[k]==val,(site,k,'cold canonical reroll');coldOverlap+=1
   allknown[k]=val
  revisited.update(b['revisited'])
  for j in (0,1):
   if b['same'][j]-a['same'][j]>max(50,.20*a['same'][j]):severe.append([site,j,a['same'][j],b['same'][j]])
  group='fresh' if site.startswith('fresh-')else 'archive'
  totals[group][0]+=a['same'];totals[group][1]+=b['same']
  if all(a[k]==b[k]for k in('motion','extended','vehicles','personSamples','carSamples','gaitSamples','pairs')) and A.keys()==B.keys():exact.append(site)
  print(site,'actual pairs6/9',a['pairs'][:2],b['pairs'][:2],'same visual',a['same'][:2],b['same'][:2],'bench',a['benchSamples'],b['benchSamples'],'identity-set',len(A),len(B),'exact motion',a['motion']==b['motion'],flush=True)
 for group,(a,b)in totals.items():print(group,'stock',a.tolist(),'canonical visual',b.tolist(),flush=True)
 res=dict(sites=len(old),exactSites=exact,physicalDifferences=fail,severeWarnings=severe,benchDifferences=benchChanges,canonicalColdRepeat=coldOverlap,actualRevisited=len(revisited),
          existingAdaptiveAppearanceDifferences=changedBase,existingAdaptiveFamilyDifferences=changedFamily,totals={g:[a.tolist(),b.tolist()]for g,(a,b)in totals.items()})
 q.out.write_text(json.dumps(res,indent=2));print(json.dumps({k:v for k,v in res.items()if k not in ('exactSites','physicalDifferences')},indent=2),flush=True)
 # Candidate intentionally stabilizes previously unassigned source base; any
 # resulting physical/bench or identity roster difference is reported and
 # fails this unchanged gate rather than silently waived.
 if not q.pilot:
  assert coldOverlap>0 and revisited
  assert sum(b['materialShown'] for b in new.values() if b['site'].startswith('fresh-'))>0
 assert not fail and not severe,(fail[:10],severe[:10])
 for group,(a,b)in totals.items():
  if q.pilot:assert np.all((b[:2]<a[:2])|(a[:2]==0)&(b[:2]==0)),(group,a,b)
  else:assert all(b[:2]<a[:2]),(group,a,b)
if __name__=='__main__':main()
