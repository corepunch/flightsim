from pathlib import Path
import struct,zlib,sys,json
a,b=map(Path,sys.argv[1:])
assert {p.name for p in a.iterdir() if p.is_file()}=={p.name for p in b.iterdir() if p.is_file()}
for p in a.iterdir():
 if p.is_file() and p.name not in ('buildings.plan','layout.json'):assert p.read_bytes()==(b/p.name).read_bytes(),p.name
x=json.loads((a/'layout.json').read_text());y=json.loads((b/'layout.json').read_text())
rec=next(s for s in x['landmarks'] if s['id']=='palace-theatre-house');assert rec['styleBase']==False and len(rec['parts'])==2
for i,style in enumerate(('theatre-fly-tower','palace-marquee')):
 assert rec['parts'][i]['style']=='art-deco';rec['parts'][i]['style']=style
assert x==y, 'Changed layout beyond existing two named raised-part finishes'
# Parse every actual VBP6 record, including variable-length tenant names and signed door geometry.
# Avoid the optional historical art-ID byte normalization; compare the exact original bytes.
helper=Path('plugins/city/tests/check-district-art.py').read_text().split('def digest')[0]
helper=helper.replace('assert style<=7','assert style<=23').replace('from city.buildings.art_direction import profiles,district_styles','')
helper=helper.replace('record=bytearray(raw[start:p]);record[19]&=127\n        if art:del record[24]','record=raw[start:p]')
ns={'__file__':str(Path('plugins/city/tests/check-district-art.py').resolve())};exec(helper,ns)
def records(m):return ns['read_plan'](m/'buildings.plan')[2]
A=records(a);B=records(b);assert len(A)==len(B)
changed=[]
for u,v in zip(A,B):
 assert u[:4]==v[:4]
 if u[-1]==v[-1]:continue
 assert u[0] in (1145716208,1466728528) and u[4]['style']==8 and v[4]['style'] in (22,23)
 assert u[4]['rings']==v[4]['rings'] and u[4]['top']==v[4]['top'] and u[4]['street']==v[4]['street']
 changed.append((u[0],v[4]['style']))
assert sorted(changed)==[(1145716208,22),(1466728528,23)],changed
base=next(r for r in A if r[0]==1414225537);assert b'Electronics' in base[-1] and len(base[4]['fronts'])==1 and base[-1]==next(r for r in B if r[0]==base[0])[-1]
print('PASS: all %d other actual VBP6 physical records unchanged, including the Electronics shop and its door. All original city data including traffic, collision, routes, activity and rasters byte-identical except only the two new upper-volume finishes.'%(len(A)-2))
