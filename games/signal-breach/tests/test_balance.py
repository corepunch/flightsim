"""One authoritative config; negative schema cases, native C rules and no project-wide defaults."""
import copy,json,os,subprocess,sys,tempfile
from pathlib import Path
base=Path(__file__).resolve().parents[1];sys.path.insert(0,str(base/'tools'))
import compile_balance as build
def main():
    subprocess.run([sys.executable,str(base/'tools/compile_balance.py'),'--check'],check=True)
    data=json.loads((base/'config/balance.json').read_text())
    for path,bad in [(('schemaVersion',),2),(('enemies','crawler','range'),2),(('enemies','prism','move'),1),
                      (('enemies','regent','side'),4),(('enemies','prism','attack'),'magic'),(('enemies','titan','id'),1),
                      (('enemies','crawler','rig'),'Titan'),(('enemies','crawler','hp'),0),(('playerWeapons','pulseRifle','apCost'),False),
                      (('playerWeapons','pulseRifle','ammo'),64),(('difficulty','hard'),{}),(('attacks','contact','durationMs'),10)]:
        mutant=copy.deepcopy(data);q=mutant
        for key in path[:-1]:q=q[key]
        q[path[-1]]=bad
        try:build.render(json.dumps(mutant))
        except ValueError:pass
        else:raise AssertionError(path)
    with tempfile.TemporaryDirectory() as work:
        exe=Path(work)/'combat'
        subprocess.run([os.environ.get('CC','cc'),'-std=c17','-pedantic','-Wall','-Wextra','-Werror','-O2','-x','c',
                        str(base/'tests/BreachInsectCombat.c'),str(base/'game/BreachTactics.m'),str(base.parents[1]/'plugins/grid/game/Grid.m'),
                        '-lm','-o',str(exe)],check=True)
        subprocess.run([str(exe)],check=True)
    # Real downstream proof: repainting *squad* weapon/cover stats must not
    # accidentally change how much damage a *hostile* ranged attack inflicts.
    with tempfile.TemporaryDirectory() as work:
        root=Path(work);d=root/'games/signal-breach/game';d.mkdir(parents=True)
        (root/'plugins').symlink_to(base.parents[1]/'plugins',target_is_directory=True)
        for name in ('BreachTactics.h','BreachTactics.m'):(d/name).write_bytes((base/'game'/name).read_bytes())
        alternate=copy.deepcopy(data);alternate['playerWeapons']['pulseRifle'].update(damage=4,damageAgainstCover=2)
        alternate['enemies']['regent']['damage']=2
        for name,value in build.render(json.dumps(alternate)).items():(d/name).write_text(value)
        (d/'proof.c').write_text('''#include "BreachTactics.h"
#include <assert.h>
int main(void){ char t[]=".C..E";BreachTacticsMap m={.width=5,.height=1,.levels=1,.tiles=t};BreachTacticsUnit a={.cell={0,0,0},.hp=5},b={.cell={2,0,0},.hp=3,.enemy=true,.role=BreachSentryRole};BreachTactics g={.map=&m,.unitCount=2,.units={a,b}};
assert(BreachTacticsAttackLine(&g,0,a.cell,1).damage==2 && BreachTacticsAttackLine(&g,1,b.cell,0).damage==1);
t[1]='.';assert(BreachTacticsAttackLine(&g,0,a.cell,1).damage==4 && BreachTacticsAttackLine(&g,1,b.cell,0).damage==2 && BreachRoles[BreachRegentRole].damage==2);return 0;}''')
        exe=root/'modified';subprocess.run([os.environ.get('CC','cc'),'-std=c17','-O2','-x','c',str(d/'proof.c'),str(d/'BreachTactics.m'),str(root/'plugins/grid/game/Grid.m'),'-lm','-o',str(exe)],check=True);subprocess.run([str(exe)],check=True)
if __name__=='__main__':main()
