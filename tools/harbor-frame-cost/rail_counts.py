from pathlib import Path
p=Path("plugins/city/render/RailSteelwork.m")
s=p.read_text()
if "@implementation LCRailAssembly" in s:
    s=s.replace("    NSMutableData *_runs;", "    NSMutableData *_runs;\n    NSUInteger _totalMembers;")
    s=s.replace("    scratch.length=0;", "    _totalMembers+=scratch.length/sizeof(RailMember);\n    scratch.length=0;")
    s=s.replace("    _sections=_groups.allValues;",r'''    _sections=_groups.allValues;
    if(_groups) {
        NSUInteger references=0;
        for(LCRailSection *section in _sections)references+=section->runs.count;
        printf("RAIL patterns=%lu members=%lu runs=%lu run_bytes=%lu run_refs=%lu sections=%lu covers=%lu\n",
               _patterns.count,_totalMembers,_runs.length/sizeof(RailRun),_runs.length,references,
               _sections.count,_builder.covers.length);
    }''')
else:
    s=s.replace("    _sections=groups.allValues;",r'''    _sections=groups.allValues;
    NSUInteger refs=0;
    for(LCRailSection *s in _sections)refs+=s->indices.length;
    printf("RAIL members=%lu member_stride=%lu member_bytes=%lu index_bytes=%lu sections=%lu covers=%lu\n",
           _members.length/sizeof(RailMember),sizeof(RailMember),_members.length,refs,_sections.count,_covers.length);''')
assert 'printf("RAIL' in s
s=s.replace("    _lastEye=eye;", "    CFAbsoluteTime entered=CFAbsoluteTimeGetCurrent();\n    _lastEye=eye;")
s=s.replace("    }\n    for(LCRailSection *section in _sections)section->members=nil;\n}", "    }\n    for(LCRailSection *section in _sections)section->members=nil;\n    if(pending.count)printf(\"RAIL mount_ms=%.3f\\n\",(CFAbsoluteTimeGetCurrent()-entered)*1000);\n}")
s=s.replace("        if(section->node)[root addChildNode:section->node];\n    }\n}","        if(section->node)[root addChildNode:section->node];\n    }\n    if(CFAbsoluteTimeGetCurrent()-entered>.001)printf(\"RAIL mount_ms=%.3f\\n\",(CFAbsoluteTimeGetCurrent()-entered)*1000);\n}")
p.write_text(s)

# Both builds have the same coverage texture. In the new build only,
# instrument the repeat trip in its own process. No scene queries or allocations.
meter=r'''
#import <mach/mach.h>
#include <stdlib.h>
#include <stdio.h>
static void CityPhase(const char *name) {
    if(!getenv("RAIL_REPEAT"))return;
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS)
        printf("RAIL step=%s now=%llu peak=%lld\n",name,(unsigned long long)vm.phys_footprint,
               (long long)vm.ledger_phys_footprint_peak);
}
'''
def trace(path,flag,points):
    file=Path(path)
    body=file.read_text()
    if flag not in body:return
    for needle,name in points:
        assert body.count(needle)==1,needle
        body=body.replace(needle,needle+'\n    CityPhase("'+name+'");')
    if 'retireOutside:' in body:
        target='    [_streetRequests removeAllObjects];'
        body=body.replace(target,r'''    if(getenv("RAIL_REPEAT")) {
        NSUInteger expected=0;
        for(NSUInteger i=0;i<count;++i) {
            StreamCell check=cells[i];
            if(!!_loaded[@(check.key)]!=!!(check.demand&LCStreamBase))abort();
            if(!!_close[@(check.key)]!=!!(check.demand&LCStreamDetail))abort();
            if(check.demand&LCStreamPrefetchBase) { expected++; if(!_streetJobs[@(2*check.key)])abort(); }
            if(check.demand&LCStreamPrefetchDetail) { expected++; if(!_streetJobs[@(2*check.key+1)])abort(); }
        }
        if(_loaded.count!=visible.count || _close.count!=detailed.count || _streetJobs.count!=expected)abort();
        printf("RAIL window=%lu detail=%lu jobs=%lu\n",_loaded.count,_close.count,expected);
    }
'''+target)
    file.write_text(meter+body)
trace('plugins/city/render/CityMapRenderer.m','retireOutside:',[
    ('_hasLastStreamForward=_directionalStream;', 'begin-window'),
    ('[self retireOutside:visible detailed:detailed usefulJobs:usefulJobs];\n    }','evicted'),
    ('    // Start speculative builds only after foreground builders released their\n    // scratch. The order and extent of the one-cell prefetch halo stay intact.', 'foreground'),
    ('    [_streetRequests removeAllObjects];','scheduled'),
    ('    if (!_emptyModels && !_skipHouses) [self updateHousing:eye];','housing')])
trace('games/harbor-district/cgame/HRenderer.m','updateActors:',[
    ('    @autoreleasepool { [self updateActors:world dt:dt eye:eye]; }','actors'),
    ('    [SCNTransaction commit];','published')])
