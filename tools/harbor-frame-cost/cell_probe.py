"""Inject per-stage counters only into the isolated attribution build."""
from pathlib import Path
src=Path('plugins/city/render/CityMapRenderer.m')
s=src.read_text()
a=s.index('void LCRenderMember')
s=s[:a]+r'''
#import <mach/mach.h>
#include <malloc/malloc.h>
#include <stdio.h>
extern int CellSurvey;
static BOOL Omit(const char *producer) {
    return CellSurvey && getenv("CELL_OMIT") && strstr(getenv("CELL_OMIT"),producer);
}
static void Stage(const char *tag,NSInteger key,id<MTLDevice> device) {
    if(!CellSurvey)return;
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)!=KERN_SUCCESS)abort();
    malloc_statistics_t stats={0};
    malloc_zone_statistics(NULL,&stats);
    printf("CELL %s %ld %llu %lld %zu %lu %llu %llu\n",tag,(long)key,
        (unsigned long long)vm.phys_footprint,(long long)vm.ledger_phys_footprint_peak,stats.size_in_use,
        (unsigned long)device.currentAllocatedSize,(unsigned long long)vm.internal,(unsigned long long)vm.reusable);
    if(getenv("CELL_HEAP") && (!strcmp(tag,"start") || !strcmp(tag,"end"))) {
        printf("HEAP %s\n",tag);fflush(stdout);if(getchar()==EOF)abort();
    }
}

'''+s[a:]
def one(a,b):
    global s
    assert s.count(a)==1,(a,s.count(a))
    s=s.replace(a,b)
one('    // Preserve the original ordered','    Stage("start",-1,_meshDevice);\n    // Preserve the original ordered')
one('    for (NSNumber *key in _streetJobs.allKeys) {','    Stage("end",-1,_meshDevice);\n    for (NSNumber *key in _streetJobs.allKeys) {')
one('    if (_skipHouses) return;', '    if (_skipHouses || Omit("houses")) return;')
one('    if (_skipRoads && (detail || _skipGround)) return;', '    if (Omit("halo") || (_skipRoads && (detail || _skipGround))) return;')
one('    if (_skipRoads && (detail || _skipGround)) return nil;', '    if (Omit(detail ? "detail":"base"))return detail ? nil : SCNNode.node;\n    if (_skipRoads && (detail || _skipGround)) return nil;')
one('        if ((tree && _skipTrees) || (!tree && _skipProps)) continue;', '        if (tree ? (_skipTrees || Omit("trees")) : (_skipProps || Omit("props"))) continue;')
one('    [cell install:LCBuildingGenerate(plans,cell.levels,damage,_garages) palette:_buildingPalette];','''    Stage("plans",key.integerValue,_meshDevice);
    LCBuildingOutput *geometry=LCBuildingGenerate(plans,cell.levels,damage,_garages);
    Stage("generate",key.integerValue,_meshDevice);
    [cell install:geometry palette:_buildingPalette];
    Stage("materials",key.integerValue,_meshDevice);''')
one('            SCNNode *terrain = _loaded[box];','            Stage("open",key,_meshDevice);\n            SCNNode *terrain = _loaded[box];')
for needle,tag in [('                    if (terrain) MeshPoolStaticIndices(@[terrain],_meshDevice);','base'),('                    [self industrialLandmarks:key parent:terrain];','landmarks'),('                node.name = @"CityMap:fixtures";','fixtures'),('                _close[box] = node;','attach')]:
    one(needle,needle+'\n                Stage("'+tag+'",key,_meshDevice);')
one('                    [self fixtures:key parent:node];','                    Stage("detail",key,_meshDevice);\n                    [self fixtures:key parent:node];')
one('                    [self loadHousing:box parent:terrain eye:eye];','                    [self loadHousing:box parent:terrain eye:eye];\n                    Stage("housing",key,_meshDevice);')
one('        }\n    }\n    Stage("end"', '        }\n        Stage("drain",cells[i].key,_meshDevice);\n    }\n    Stage("end"')
src.write_text(s)
