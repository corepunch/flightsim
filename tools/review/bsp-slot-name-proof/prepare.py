from pathlib import Path
import subprocess
base='4a09a535b7d650485c26cc4906752ffedcaf2718'
def sub(file,a,b):
 p=Path(file);s=p.read_text();assert s.count(a)==1,(file,a);p.write_text(s.replace(a,b))
# Both arms use the same release compiler, engine, application, executable and loader ABI.
# The separate translation unit contains the exact pristine source with only its public name changed.
q='plugins/bsp/render/BSPQuake3.m';old=subprocess.check_output(['git','show',base+':'+q],text=True)
assert old.count('SCNNode *BSPQuake3World(')==1
p=Path('plugins/bsp/render/ShaderNamePristine.inc');p.write_text(old.replace('SCNNode *BSPQuake3World(','SCNNode *HQStockQ3World('))
s=Path('games/driftline/tests/DepartureEnvironmentWitness.m');v=s.read_text();assert v.count('int main(int argc, char **argv)')==1
s.write_text(v.replace('int main(int argc, char **argv)','static int HQNativeGameRoute(int argc, char **argv)')+'\n#import "../../../plugins/bsp/render/ShaderNamePristine.inc"\n#import "../../../tools/review/bsp-slot-name-proof/LoadProbe.inc"\n')
p='plugins/bsp/render/BSPWorld.m';a='_node=BSPQuake3World(file,scale,resolve,&visibility,_direct,_bindings,grid);'
sub(p,a,'extern SCNNode *HQStockQ3World(NSData *,float,BSPTextureMaterial,BSPVisibility **,BSPDirectFixture *,BSPMaterialBindings *,NSData *);\n        _node=(getenv("BSP_STOCK_Q3_NAME")?HQStockQ3World:BSPQuake3World)(file,scale,resolve,&visibility,_direct,_bindings,grid);')
p='games/driftline/tests/DepartureEnvironmentWitness.m'
a='#import "EnvironmentFrame.h"'
sub(p,a,a+'\n#import "../../../tools/review/bsp-slot-name-proof/OrderControl.inc"')
a='[out URLByAppendingPathComponent:[NSString stringWithFormat:@"environment-%02lu.png",(unsigned long)i]]);'
sub(p,a,a+'\n        HCLoadOrderControl(shot,cast.allValues,ticks/60.+.00001,size,out,i);')
