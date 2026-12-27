from pathlib import Path
exec(Path(__file__).with_name('heap.py').read_text().split('env = dict(')[0])
child=subprocess.Popen(sys.argv[1:],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,
                       env=dict(os.environ,CELL_HEAP='1'))
for line in child.stdout:
    if line.startswith(('CELL ','RAIL phase=','HEAP ')):print(line.strip(),flush=True)
    if line.startswith('HEAP '):
        heap(str(child.pid));vmmap(str(child.pid))
        child.stdin.write('\n');child.stdin.flush()
assert child.wait()==0
