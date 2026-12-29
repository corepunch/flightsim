"""Exact production rules + event/action adapter, independent of graphics/Metal."""
import json, os, subprocess, tempfile
from pathlib import Path
from test_perihelion_playability import fixture, GAME, ROOT
def main():
    directory = GAME/'environment/cold-return'
    field = directory/'battlefield.json'
    with tempfile.TemporaryDirectory() as work:
        path = Path(work)
        (path/'WorldEventsBoard.h').write_text(fixture(json.loads(field.read_text())['tactics']))
        src = [GAME/'tests/WorldEventsRules.m',GAME/'game/BreachWorldEvents.m',GAME/'game/BreachTactics.m',
               ROOT/'plugins/grid/game/Grid.m',ROOT/'plugins/event-actions/game/ActionBindings.m',
               ROOT/'plugins/world-triggers/game/WorldTriggers.c',ROOT/'plugins/world-triggers/game/WorldMovers.c']
        subprocess.run([os.environ.get('CC','clang'),'-fobjc-arc','-O2','-Wall','-Wextra','-Wno-unused-function','-Wno-unused-parameter',
                        '-I',str(path),'-I',str(ROOT/'plugins/event-actions'),*map(str,src),'-framework','Foundation','-o',str(path/'check')],check=True)
        subprocess.run([str(path/'check'),str(field),str(directory/'world-events.json')],check=True)
if __name__=='__main__':main()
