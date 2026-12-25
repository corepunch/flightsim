"""Portable policy tests; no game startup or renderer needed."""
import os,sys,unittest
from unittest.mock import patch
from review_workers import physical_memory,review_worker_count

class WorkerBudget(unittest.TestCase):
    def workers(self,memory,requested=None,limit=3):
        env={} if requested is None else {'HARBOR_REVIEW_JOBS':requested}
        with patch.dict(os.environ,env,clear=True),patch('review_workers.physical_memory',return_value=memory*1024**3):
            return review_worker_count(limit)

    def test_default_serial(self):
        self.assertEqual(self.workers(8),1)
        self.assertEqual(self.workers(64),1)

    def test_explicit_worker_limit(self):
        self.assertEqual(self.workers(8,'20'),1)
        self.assertEqual(self.workers(16,'3'),2)
        self.assertEqual(self.workers(32,'3'),3)
        self.assertEqual(self.workers(32,'20',2),2)
        self.assertEqual(self.workers(0,'3'),1)

    def test_bad_override(self):
        for option in ('','0','-1','1.5','2x',' 2','01',str(2**64)):
            with self.subTest(option=option),self.assertRaises(ValueError):
                self.workers(32,option)

def check_native_permit(exe):
    # Exercise the actual native lock without constructing a city. Holding
    # one real OS permit must block the independent child before it advances.
    import fcntl,subprocess,tempfile,time
    path=f'/tmp/harbor-review-{os.getuid()}-slot-0.lock'
    with open(path,'a+b') as lock,tempfile.TemporaryFile() as output:
        fcntl.flock(lock,fcntl.LOCK_EX)
        # On an 8 GiB machine, an oversized request must not bypass slot 0.
        requested='99' if physical_memory()<16*1024**3 else '1'
        env=dict(os.environ,HARBOR_REVIEW_JOBS=requested)
        child=subprocess.Popen([exe,'--permit-check'],stderr=output,stdout=output,env=env)
        try:
            started=time.monotonic()
            waiting=False
            while time.monotonic()-started<10 and child.poll() is None:
                output.seek(0);waiting=b'waiting for a full-city process permit' in output.read()
                if waiting:break
                time.sleep(.05)
            assert waiting and child.poll() is None,'native review bypassed another process permit'
            fcntl.flock(lock,fcntl.LOCK_UN)
            assert child.wait(timeout=10)==0,'native review failed after permit release'
            output.seek(0);assert b'permit 1/1' in output.read()
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
            print('PASS: independent native process waits for owner, obeys cap and releases permit on exit.')
        finally:
            if child.poll() is None:child.kill();child.wait()
            fcntl.flock(lock,fcntl.LOCK_UN)

if __name__=='__main__':
    if len(sys.argv)==2 and not sys.argv[1].startswith('-'):
        check_native_permit(sys.argv[1])
    else:
        unittest.main()
