"""Run native game on temporary QA-only copies; never alters the built app or shipping level."""
import hashlib,json,os,plistlib,shutil,subprocess,sys,tempfile
from pathlib import Path
def main():
    app,binary,out=map(lambda p:Path(p).resolve(),sys.argv[1:])
    out.mkdir(parents=True,exist_ok=True)
    source=app/'Contents/Resources'
    choices=list(source.rglob('freight-transfer/battlefield.json'));assert len(choices)==1,choices
    original=choices[0].read_bytes();pre=hashlib.sha256(original).hexdigest()
    for role in (('roller','crawler','prism') if binary.name=='BreachCombatNative' else ('titan','regent')):
        with tempfile.TemporaryDirectory(prefix='breach-qa-',dir=out.parent) as tmp:
            root=Path(tmp)/'FootprintsPlay.app/Contents';res=root/'Resources'
            # Hard links for the large immutable blobs. Replace only the *link*
            # to the one QA JSON, never open a shared inode for writing.
            shutil.copytree(source,res,copy_function=os.link)
            path=res/choices[0].relative_to(source)
            data=json.loads(original);roles=data['tactics']['roles']
            subject=next(i for i,row in enumerate(data['tactics']['units']) if row[3])
            assert roles[subject]=='skitter';roles[subject]=role
            assert data['tactics']['units'][subject][:3] == [18,3,0]
            assert data['tactics']['units'][subject][:3] not in sum(data['tactics']['encounters'],[])
            if binary.name=='BreachCombatNative':
                data['tactics']['units'][subject][:3]=[9,6,0]  # real entrance, one legal step to reach contact range for the small melee types
            else:
                data['tactics']['units'][subject][1]+=1  # closed BSP hull requires clearance from north wall
                data['tactics']['units'][0][:3]=[15,5,0]  # marine on the actual broad chamber approach
            replacement=path.with_suffix('.qa');replacement.write_text(json.dumps(data));replacement.replace(path)
            info=plistlib.loads((app/'Contents/Info.plist').read_bytes());info['CFBundleExecutable']=binary.name
            (root/'Info.plist').write_bytes(plistlib.dumps(info))
            exe=root/'MacOS'/binary.name;exe.parent.mkdir();shutil.copy2(binary,exe)
            subprocess.run([str(exe),str(out),'--breach-level','freight-transfer',role],check=True)
            assert hashlib.sha256(choices[0].read_bytes()).hexdigest()==pre
if __name__=='__main__':main()
