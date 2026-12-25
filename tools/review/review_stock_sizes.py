"""QA-only. Compare public stock Harbor NPC Body atlases without touching owner packs."""
from pathlib import Path
import argparse, io, json, os, hashlib, struct, zipfile, math
from PIL import Image,ImageDraw
N='street local woman hoodie cruz drew hank vera rico mara ruth'.split()
sha=lambda b:hashlib.sha256(b).hexdigest()
here=Path(__file__).parent
def derive(root,dest):
    import PIL
    pin=json.loads((here/'stock-512-source.json').read_text())
    if dest.resolve()==root.resolve(): raise ValueError('Refusing to overwrite original texture packages')
    out=[]
    for key in N:
        source=root/(key+'.usdz'); raw=source.read_bytes(); assert sha(raw)==pin[key]['package']
        with zipfile.ZipFile(io.BytesIO(raw)) as z:
            assert z.namelist()==['Actor.usdc','Body.jpg'] and z.testzip() is None
            mesh,jpg=(z.read(p) for p in z.namelist()); assert sha(mesh)==pin[key]['mesh'] and sha(jpg)==pin[key]['body']
            dates=[i.date_time for i in z.infolist()]
        body=Image.open(io.BytesIO(jpg));assert body.mode=='RGB' and body.size==(512,512) and body.format=='JPEG'
        encoded=io.BytesIO()
        body.resize((256,256),Image.Resampling.LANCZOS).save(encoded,format='JPEG',quality=95,subsampling=0,optimize=False,**({'icc_profile':body.info['icc_profile']} if body.info.get('icc_profile') else {}))
        buf=io.BytesIO()
        with zipfile.ZipFile(buf,'w',compression=zipfile.ZIP_STORED) as z:
            for name,b,date in zip(('Actor.usdc','Body.jpg'),(mesh,encoded.getvalue()),dates):
                info=zipfile.ZipInfo(name,date_time=date);extra=(-buf.tell()-30-len(name)-4)%64;info.extra=struct.pack('<HH',0xcafe,extra)+bytes(extra);z.writestr(info,b)
        data=buf.getvalue()
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            assert z.namelist()==['Actor.usdc','Body.jpg'] and not z.testzip() and z.read('Actor.usdc')==mesh
            for i in z.infolist():
                n,e=struct.unpack_from('<HH',data,i.header_offset+26);assert (i.header_offset+30+n+e)%64==0 and i.compress_type==zipfile.ZIP_STORED
            assert Image.open(io.BytesIO(z.read('Body.jpg'))).size==(256,256)
        dest.mkdir(exist_ok=True,parents=True);(dest/source.name).write_bytes(data)
        out.append(dict(id=key,before=len(raw),after=len(data),source=sha(raw),derived=sha(data),mesh=sha(mesh),bodyBefore=len(jpg),bodyAfter=len(encoded.getvalue())))
    return dict(pillow=PIL.__version__,profiles=out,before=sum(i['before'] for i in out),after=sum(i['after'] for i in out))
def compare(out):
    import numpy as np
    stats={}; canvas=Image.new('RGB',(4*170,len(N)*225),(22,28,30));draw=ImageDraw.Draw(canvas)
    for k,key in enumerate(N):
        for d in (0,1):
            masks={}
            def im(prof,n):return np.array(Image.open(out/prof/(key+'-'+n+'.png')).convert('RGB')).astype('int16')
            ma=im('base','uv-'+str(d));mb=im('small','uv-'+str(d)); assert (ma==mb).all(),(key,d,'geometry, camera or UV changed')
            masks['body']=((ma[:,:,0]>150)&(ma[:,:,1]<50))|((ma[:,:,1]>150)&(ma[:,:,0]<50))
            yy=np.nonzero(masks['body'])[0]; ys=np.ogrid[:ma.shape[0]][:,None]; masks['face']=masks['body'] & (ys<yy.min()+.16*(yy.max()-yy.min()))
            masks['shoes']=masks['body'] & (ys>(yy.min()+.90*(yy.max()-yy.min())))
            assert min(m.sum() for m in masks.values())>40,(key,d)
            for v in range(4):
                a=im('base',f'{v}-{d}'); b=im('small',f'{v}-{d}'); diff=a-b
                for m,mask in masks.items():
                    p=diff[mask].astype('float64');stats[f'{key}/{d}/{v}/{m}']={'samples':float(mask.sum()),'psnr':round(10*math.log10(255**2/max(.00001,np.mean(p*p))),3),'mae':round(np.abs(p).mean(),3),'p99':int(np.percentile(abs(p),99))}
                if v==0:
                    for side,arr in enumerate((a,b)):
                        x=(d*2+side)*170;y=k*225
                        draw.text((x+3,y+1),f'{key} {"512" if not side else "256"}'+(' back' if d else ' front'),fill='white')
                        img=Image.fromarray(arr.astype('uint8'));img.thumbnail((170,203));canvas.paste(img,(x+(170-img.width)//2,y+20))
    canvas.save(out/'stock-atlas-pair.jpg',quality=95)
    print('REGION', {m:min(i['psnr'] for name,i in stats.items() if name.endswith('/'+m)) for m in ('body','face','shoes')})
    return stats
if __name__=='__main__':
    import sys
    p=Path(sys.argv[2]); dest=Path(sys.argv[3])
    if sys.argv[1]=='derive':print(json.dumps(derive(p,dest),indent=2))
    else: (dest/'stock-native-stats.json').write_text(json.dumps(compare(p),indent=2))
