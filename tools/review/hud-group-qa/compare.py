from pathlib import Path
import math,struct,subprocess,sys,os,json
exe,out=Path(sys.argv[1]),Path(sys.argv[2])
def bmp(p):
 b=p.read_bytes();off=struct.unpack_from('<I',b,10)[0]
 _,w,h,planes,bits,_=struct.unpack_from('<IiiHHI',b,14);assert bits==32
 p=b[off:off+w*abs(h)*4];return b''.join(p[y*w*4:(y+1)*w*4] for y in (reversed(range(h)) if h>0 else range(-h)))
def read(name,scale,ext):
 return (out/f'{name}-{scale}.{ext}').read_bytes()
result={}
for s in (1,2,3):
 for mode in ('snapshot','snapshot-world','world','alias','layer','band','tile'):
  base=out/f'{mode}-{s}';env=dict(os.environ,MTL_DEBUG_LAYER='1')
  with base.with_suffix('.log').open('wb') as log:
   try:rc=subprocess.run([exe,mode,base,str(s)],stdout=log,stderr=subprocess.STDOUT,timeout=50,env=env).returncode
   except subprocess.TimeoutExpired:rc='timeout'
  print('NATIVE',s,mode,rc,base.with_suffix('.log').read_text(errors='replace')[-1000:],flush=True)
  result[f'{s}-{mode}']={'exit':rc}
  if rc!=0:continue
  if mode.startswith('snapshot'):
   subprocess.run(['sips','-s','format','bmp',str(base)+'.png','--out',str(base)+'.bmp'],check=True,stdout=subprocess.DEVNULL);continue
  if mode=='world':continue
  ref=bmp((out/f'snapshot-{s}').with_suffix('.bmp'));legacyBare=bmp((out/f'snapshot-world-{s}').with_suffix('.bmp'));world=read('world',s,'bgra');p=read(mode,s,'bgra')
  assert len(ref)==len(world)==len(p);hud=0;total=outer=maximum=inter=visible=0;ph=[0]*256
  for i in range(0,len(p),4):
   a=max(abs(ref[i+j]-legacyBare[i+j]) for j in range(3))>4;b=max(abs(p[i+j]-world[i+j]) for j in range(3))>4
   errs=[abs(ref[i+j]-p[i+j]) for j in range(3)]
   if a or b:hud+=1;total+=sum(errs);maximum=max(maximum,max(errs));inter+=a and b;ph[max(errs)]+=1
   elif max(errs)>3:outer+=1
   visible+=b
  ds=all(read('world',s,ext)==read(mode,s,ext) for ext in ['depth','stencil'])
  r=dict(exit=rc,pixels=hud,newVisible=visible,IoU=inter/max(1,hud),mae=total/max(1,hud*3),max=maximum,over4=sum(ph[5:]),depthStencilExact=ds,outside=outer)
  result[f'{s}-{mode}']=r;print(s,mode,r,flush=True)
 (out/'results.json').write_text(json.dumps(result,indent=2))
# Hardware failure for exploratory two-attachment SpriteKit is reportable, not an accepted production configuration.
assert all(result[f'{s}-layer'].get('depthStencilExact') and result[f'{s}-layer']['IoU']>.97 and result[f'{s}-layer']['mae']<2 for s in (1,2,3)),result
