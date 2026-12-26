"""Actual matched cold native receiving/loader route and image parity."""
from pathlib import Path
import argparse,itertools,json
from review_native_map import pixels,pixel_difference,retained


def compare(out, *, require_changed_bsp=False):
    out=Path(out); runs={v:[out/v/f'repeat-{i}'for i in range(3)]for v in ('before','after')}
    receipts=[json.loads((p/'native.json').read_text())for paths in runs.values()for p in paths]
    first=receipts[0]
    assert first['moveGoals']==14 and first['finalZone']=='driftline.zone.hangar'
    assert len(first['goalReceipts'])==14 and len(first['camera'])==2 and first['travelMetres']>45
    assert first['castExcluded']>1
    assert first['camera'][0]['file']=='receiving-game.png' and first['camera'][1]['file']=='loader-game.png'
    assert all(r==first for r in receipts), 'Real cold native route, goal, crew, camera or time changed'
    source={v:[(p/'sources.sha256').read_text().splitlines()for p in paths]for v,paths in runs.items()}
    for v in runs:
        assert source[v][0]==source[v][1]==source[v][2],('Cold-run source mismatch',v)
        assert all((p/'native.complete').is_file()for p in runs[v]),('Missing native run',v)
    # Only the actual compiled map/its q3curve certificate may differ. The
    # gameplay, props and materials are intentionally identical at this seam.
    assert source['before'][0][2:]==source['after'][0][2:],'Freight repair changed gameplay or material dependencies'
    changed=source['before'][0][0].split()[0]!=source['after'][0][0].split()[0]
    if require_changed_bsp and not changed:
        raise ValueError('Freight source changed but all native walks used the original BSP')
    report={'coldRunsPerVersion':3,'bspChanged':changed,
            'route':first,'frames':{}}
    for name in ('receiving-game.png','loader-game.png'):
        imgs={v:[pixels(p/name)for p in paths]for v,paths in runs.items()};stats={}
        for v in runs:
            stats[v+'ColdPairs']=[pixel_difference(imgs[v][i],imgs[v][j])for i,j in itertools.combinations(range(3),2)]
        stats['crossVersion']=[pixel_difference(a,b)for a in imgs['before']for b in imgs['after']]
        # A joined material face may choose the intended colour previously
        # lost to z-fighting. Preserve the actual entire visible receiving
        # room and loader control; no new light/geometry design or global shift.
        assert all(retained(s)for s in stats['afterColdPairs']+stats['crossVersion']),(name,'native visual regression',stats)
        report['frames'][name]=stats
    (out/'native-freight-comparison.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report),flush=True)
    return report


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('out',type=Path)
    p.add_argument('--require-changed-bsp',action='store_true')
    args=p.parse_args()
    compare(args.out,require_changed_bsp=args.require_changed_bsp)
