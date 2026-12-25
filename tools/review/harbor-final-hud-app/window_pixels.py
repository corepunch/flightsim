"""Read only this stock test application's window. Each count is a real WindowServer pixel receipt."""
import argparse,io,json,subprocess,sys,time,threading,hashlib
from pathlib import Path
import numpy as np
from PIL import Image

def decode(a):
    # Find this frame's solid magenta horizontal rails, not a hardcoded desktop
    # position. The body carries a fixed 0xd6 signature, stage, per-frame serial
    # and independent check byte. Game pixels are retained, never regenerated.
    h,w=a.shape[:2];lo=max(0,h-136);b=a[lo:,:min(480,w),:3]
    mask=(b[:,:,0]>200)&(b[:,:,1]<85)&(b[:,:,2]>180)
    for yy in np.flatnonzero(mask.sum(1)>120):
      ix=np.flatnonzero(np.diff(np.r_[False,mask[yy],False].astype('int8')))
      for left,right in zip(ix[::2],ix[1::2]):
       width=right-left
       if width<120 or width>360:continue
       xx=np.asarray(left+(4+3+np.arange(32)*6)*width/200,dtype=int)
       for y in range(max(0,yy-14),min(b.shape[0],yy+15)):
        v=b[y,xx]
        red=(v[:,0]>170)&(v[:,1]<95)&(v[:,2]<95)
        green=(v[:,1]>150)&(v[:,0]<110)&(v[:,2]<110)
        if not (red|green).all():continue
        code=0
        for bit in green:code=(code<<1)|int(bit)
        seq=(code>>9)&4095;phase=(code>>21)&7
        if code>>24==0xd6 and code&256 and seq and (code&255)==(seq*29+phase*47+13)&255:
          return phase,seq
    return None

def observe(dest,stop):
    dest=Path(dest);window=None;readouts=[{} for _ in range(8)];counts=[0]*8;attempts=0;bad=0;start=time.monotonic();error='';transient=''
    tmp=dest/'window-wip.png'
    try:
      while not stop.is_set():
        if window is None:
          try:window=int((dest/'window.txt').read_text())
          except (OSError,ValueError):time.sleep(.03);continue
        if window<=0:raise ValueError('invalid native window owner')
        tmp.unlink(missing_ok=True)
        req=time.monotonic_ns()
        q=subprocess.run(['/usr/sbin/screencapture','-x','-o','-l'+str(window),str(tmp)],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=8)
        end=time.monotonic_ns();attempts+=1
        if q.returncode or not tmp.is_file():
          bad+=1;transient=q.stdout.decode(errors='replace')[-250:];time.sleep(.03);continue
        with Image.open(tmp) as im: a=np.asarray(im.convert('RGB'))
        got=decode(a)
        if got is None:
          bad+=1
          if bad==1:tmp.replace(dest/'first-unrecognized.png')
          continue
        phase,seq=got;d=readouts[phase]
        if seq in d:continue
        d[seq]=[req,end];counts[phase]+=1
        # Ensure the approved witness contains an actual detailed world, not a
        # valid tag on a blank drawable, before acknowledging the stage.
        if counts[phase]==1:
          area=a[80:-120:9,20:-20:9,:]
          if area.size==0 or len(np.unique(area.reshape(-1,3),axis=0))<85:raise ValueError('native world appears blank')
        if counts[phase] in (88,178):
          # Only save the two distinct views plus settled, to bound evidence.
          if phase in (1,2,7):
            im=Image.fromarray(a);im.thumbnail((768,520));im.save(dest/f'public-window-stage-{phase}.jpg',quality=90)
        out=dest/f'stage-{phase}.count';swap=out.with_suffix('.tmp');swap.write_text(str(counts[phase]));swap.replace(out)
        if counts[7]>=178 and min(counts[:7])>=88:break
    except Exception as e:
      error=repr(e);print('WINDOW OBSERVER:',error,flush=True)
    finally:
      tmp.unlink(missing_ok=True)
      (dest/'window-server.json').write_text(json.dumps({'window':window,'elapsed':time.monotonic()-start,'captures':attempts,'unrecognized':bad,'actualDistinct':counts,'error':error,'lastCaptureWarning':transient,'frames':readouts},separators=(',',':')))

def selftest():
    im=np.zeros((220,680,3),dtype='uint8');im[170:190,16:216]=[255,0,255]
    for phase in range(8):
      for seq in (1,8,198,1500,2598):
        code=(0xd6<<24)|(phase<<21)|(seq<<9)|256|((seq*29+phase*47+13)&255)
        for i in range(32):im[175:185,20+i*6:26+i*6]=[0,255,0] if code&(1<<(31-i)) else [255,0,0]
        assert decode(im)==(phase,seq)
    im[:]=0;assert decode(im) is None
if __name__=='__main__':selftest()
