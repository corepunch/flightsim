import os,sys,pathlib,subprocess,re
r=subprocess.run([sys.argv[1]],capture_output=True,text=True)
s=r.stdout+'\n'+r.stderr
error=[l for l in s.splitlines() if 'reason:' in l]
counts=[l for l in s.splitlines() if l.startswith('Closed ')]
print('LIMIT',sys.argv[2],r.returncode,counts,error)
result=repr([r.returncode,counts,error])
path=pathlib.Path(os.environ['RUNNER_TEMP'])/'budget-result.txt'
if sys.argv[2]=='original':
    path.write_text(result)
else:
    assert path.read_text()==result,'baseline differs'
if r.returncode:
    assert counts and error and 'cost.body - cost.trim' in error[0],s[-800:]
    print('Existing triangle limit failed on',sys.argv[2])
