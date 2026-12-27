"""Count terrain-contact misses at startup and after simulation in QA only."""
from pathlib import Path
terrain=Path('plugins/city/src/TerrainPlan.m')
s=terrain.read_text()
needle='        tile=[[LCGroundContacts alloc] initWithPatch:'
assert s.count(needle)==1 and s.count('    LCGroundContacts *tile=_patches[key];')==1
s=s.replace('    LCGroundContacts *tile=_patches[key];', '''    ++QAQueries;
    LCGroundContacts *tile=_patches[key];''')
s=s.replace(needle,'        ++QAMisses;\n'+needle)
s=s.replace('if (_patchOrder.count==64)', 'if (_patchOrder.count==QAContactLimit)')
s='unsigned long long QAQueries,QAMisses;unsigned long QAContactLimit=64;\n'+s
terrain.write_text(s)
