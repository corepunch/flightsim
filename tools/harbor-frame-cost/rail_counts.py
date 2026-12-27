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

# Count completed instance work, not mere shader availability.
inst=Path('plugins/city/render/RailInstances.m')
if inst.exists():
    s=inst.read_text()
    s=s.replace('    for(NSUInteger first=0;first<n;) {','    NSUInteger draws=0;\n    for(NSUInteger first=0;first<n;) {')
    s=s.replace('        first=next;', '        ++draws; first=next;')
    s=s.replace('    return surface;',r'''    NSUInteger curved=0;
    for(NSUInteger i=0;i<n;++i)curved+=members[i].mitred;
    printf("INST draws=%lu instances=%lu curved=%lu vertices=%lu\n",draws,n,curved,total);
    return surface;''')
    s=s.replace('    [commands waitUntilCompleted];',r'''    [commands waitUntilCompleted];
    printf("INST complete=%d sections=%lu error=%s\n",commands.status==MTLCommandBufferStatusCompleted,sections.count,commands.error?commands.error.localizedDescription.UTF8String:"none");fflush(stdout);''')
    inst.write_text(s)
    s=inst.read_text()
    s=s.replace('    return command.status==MTLCommandBufferStatusCompleted;',r'''    if(command.status==MTLCommandBufferStatusCompleted)printf("INST cover=%lu\n",count);
    return command.status==MTLCommandBufferStatusCompleted;''')
    inst.write_text(s)

city=Path("plugins/city/render/CityMapRenderer.m")
s=city.read_text()
if 'malloc_zone_pressure_relief' in s:
    city.write_text(s.replace('if(hadTerrain && !_loaded.count)malloc_zone_pressure_relief(NULL,16u*1024*1024);',r'''if(hadTerrain && !_loaded.count) {
        CFAbsoluteTime before=CFAbsoluteTimeGetCurrent();
        size_t relieved=malloc_zone_pressure_relief(NULL,16u*1024*1024);
        printf("RAIL relief=%zu ms=%.3f\n",relieved,(CFAbsoluteTimeGetCurrent()-before)*1000);
    }'''))
s=city.read_text()
start=s.index('        CFAbsoluteTime before=CFAbsoluteTimeGetCurrent();',s.index('if(hadTerrain && !_loaded.count)'))
end=s.index('    }',start)
city.write_text('#import <mach/mach.h>\n'+s[:start]+r'''        BOOL skip=getenv("QA_KEEP_PAGES")!=NULL;
        task_vm_info_data_t a={0}, b={0};
        mach_msg_type_number_t na=TASK_VM_INFO_COUNT,nb=TASK_VM_INFO_COUNT;
        if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&a,&na)!=KERN_SUCCESS)abort();
        CFAbsoluteTime before=CFAbsoluteTimeGetCurrent();
        size_t relieved=skip ? 0 : malloc_zone_pressure_relief(NULL,16u*1024*1024);
        double ms=1000*(CFAbsoluteTimeGetCurrent()-before);
        if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&b,&nb)!=KERN_SUCCESS)abort();
        printf("RAIL relief=%zu ms=%.3f skip=%d before=%llu after=%llu reusableBefore=%llu reusableAfter=%llu internalBefore=%llu internalAfter=%llu\n",
            relieved,ms,skip,(unsigned long long)a.phys_footprint,(unsigned long long)b.phys_footprint,
            (unsigned long long)a.reusable,(unsigned long long)b.reusable,
            (unsigned long long)a.internal,(unsigned long long)b.internal);
''' + s[end:])
s=p.read_text()
assert '_instances=device ?' in s
p.write_text(s.replace('_instances=device ?', '_instances=device && !getenv("QA_CPU_RAIL") ?'))
cover=Path('plugins/city/render/VehicleOcclusion.m')
s=cover.read_text()
assert '&& LCRailDrawCovers(' in s
cover.write_text(s.replace('&& LCRailDrawCovers(', '&& !getenv("QA_CPU_RAIL") && LCRailDrawCovers('))
