import json,pathlib,statistics,sys
w=pathlib.Path(sys.argv[1])
r={k:[json.loads((w/f'{k}-{i}.json').read_text()) for i in range(5)]for k in ('source','runtime')}
assert all(x['originalRecordsAfterRelease']==0 for arm in r.values()for x in arm)
assert all(x['originalModelRecordObjectsAlive']==37 for x in r['source'])
assert all(x['originalModelRecordObjectsAlive']==0 for x in r['runtime'])
assert {x['sharedInfluenceBytes']for x in r['source']}=={5721236}
assert {x['sharedInfluenceBytes']for x in r['runtime']}=={3080916}
def inc(x,stage,key):return x[stage][key]-x['before'][key]
summary={}
for stage in ('mounted','actors','after'):
 for key in ('liveMalloc','footprint','liveBlocks'):
  old,new=[sorted(inc(x,stage,key)for x in r[k])for k in ('source','runtime')]
  print(stage,key,old,'vs',new, 'median difference',statistics.median(old)-statistics.median(new))
  summary[f'{stage}.{key}']={'source':old,'compact':new,'medianSaved':statistics.median(old)-statistics.median(new)}
assert summary['mounted.liveMalloc']['medianSaved']>1500000,'expected a real, measurable native heap reduction from released source rows'
(w/'summary.json').write_text(json.dumps(summary,indent=2))
print('PASS: actual 37-model loader released every original plist influence on compact mount; no duplicate retained source, before/after measured separately')
