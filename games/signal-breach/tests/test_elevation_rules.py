"""Portable feature fixtures; strict C, no SceneKit substitutes."""
import os,subprocess,tempfile
from pathlib import Path
BASE=Path(__file__).resolve().parents[1]
def main():
 with tempfile.TemporaryDirectory() as work:
  out=Path(work)/'elevation'
  subprocess.run([os.environ.get('CC','cc'),'-std=c17','-x','c','-O2','-Wall','-Wextra','-Werror','-pedantic',
                  str(BASE/'tests/BreachElevation.c'),str(BASE/'game/BreachTactics.m'),str(BASE.parents[1]/'plugins/grid/game/Grid.m'),
                  '-lm','-o',str(out)],check=True)
  subprocess.run([str(out)],check=True)
if __name__=='__main__':main()
