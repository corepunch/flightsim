"""Compile the original native tactical rules and exercise the new exact board.

This is a low-cost rules/playability gate, not evidence of renderer playback.
The real native mission witness reuses the same non-seed-peeking player policy.
"""
import json,os,subprocess,sys,tempfile,unittest
from pathlib import Path
GAME=Path(__file__).resolve().parents[1];ROOT=GAME.parents[1]
sys.path.insert(0,str(GAME/'tools'))
from perihelion_relay import load
from cold_return_tactics import compile_grid


def vector(values):return '{'+','.join(map(str,values))+'}'


def fixture(grid):
    origin=grid['origin'];units=grid['units'];goals=grid['destinations']
    starts=','.join('{'+vector(row[:3])+(','+'3,0,true' if row[3] else ',5,4,false')+'}'for row in units)
    return '\n'.join((f'static const char tiles[]={json.dumps(grid["tiles"])};',
        'static const uint8_t movement[]='+vector(grid['edges'])+';',
        'static const uint8_t sight[]='+vector(grid['sightEdges'])+';',
        f'static const BreachTacticsMap map={{.width={grid["width"]},.height={grid["height"]},.levels=1,',
        f'.originX={origin[0]}f,.originZ={origin[1]}f,.tiles=tiles,.edgeMask=movement,.sightMask=sight,',
        f'.unitCount={len(units)},.corporal={grid["corporal"]},.exit={vector(grid["exit"])},',
        f'.destinationCount={len(goals)},.destinations={{{",".join(map(vector,goals))}}},.requireExtraction=true,',
        '.starts={'+starts+'}};',''))


class Playability(unittest.TestCase):
    def test_exact_native_rules_source_board(self):
        level=load();grid=compile_grid(level,level['actorSlots'],level['enemySlotsPerGate'])
        self.assertEqual(sum(row[3]for row in grid['units']),4)
        with tempfile.TemporaryDirectory()as tmp:
            out=Path(tmp);(out/'PerihelionBoardFixture.h').write_text(fixture(grid))
            subprocess.run([os.environ.get('CC','clang'),'-O2','-x','c','-I',str(out),str(GAME/'tests/PerihelionPlayability.c'),
                str(GAME/'game/BreachTactics.m'),str(ROOT/'plugins/grid/game/Grid.m'),'-lm','-o',str(out/'rules')],check=True)
            result=subprocess.run([str(out/'rules')],capture_output=True,text=True,check=True,timeout=20)
            self.assertRegex(result.stdout,r'wins=\d+/32');print(result.stdout.strip())


if __name__=='__main__':unittest.main()
