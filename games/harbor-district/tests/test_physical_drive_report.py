"""Pure parser fixtures, not a physical device or performance measurement."""
import json
from pathlib import Path
import tempfile
import unittest
from physical_drive_report import summarize

SHA="a"*40
def records():
    counters=dict(n=300,p50ms=14,p95ms=19,maxms=23,above50ms=0)
    out=[dict(event="start",machine="iPhone15,3",build=SHA,runtime="physical game callback",hour="12",gpu="test only",os="fixture")]
    for i in range(30):
        finish=i==29
        row=dict(event="arrived" if finish else "window",wallSec=(i+1)*5.,simSec=(i+1)*5.,routeNext=i,passed=min(i//6,4),drivenM=3500*i/29,
            fleet=120,peds=33,speed=0 if finish else 9,damage=0,window=counters.copy(),processPhysMiB=300,metalTotalAllocatedMiB=120,
            carsIn80m=11,pedsIn80m=9,thermal=0,selectedLOD=dict(fine=3,coarse=8))
        if finish: row["all"]={**counters,"n":300*30}
        out.append(row)
    return out

class ReportTests(unittest.TestCase):
    def read(self,rows):
        with tempfile.TemporaryDirectory() as t:
            p=Path(t)/"test.jsonl";p.write_text("".join(json.dumps(r)+"\n" for r in rows))
            return summarize(p,SHA)
    def test_complete_label_is_callback_not_screen_fps(self):
        r=self.read(records());self.assertEqual(r["gameCallbackMs"]["n"],9000);self.assertNotIn("fps",r)
    def test_rejects_host_stall_missing_windows_wrong_build_and_damage(self):
        for index,key,value in [(0,"machine","arm64"),(0,"build","b"*40),(-1,"event","stalled"),(-1,"passed",3),(-1,"speed",4),(-1,"damage",1),
                                (1,"selectedLOD",{}),(4,"routeNext",0),(-1,"drivenM",172),(8,"fleet",1)]:
            with self.subTest(key=key):
                rows=records();rows[index][key]=value
                with self.assertRaises(ValueError):self.read(rows)
        rows=records();rows[-1]["all"]["n"]-=1
        with self.assertRaises(ValueError):self.read(rows)

if __name__=="__main__":unittest.main()
