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
    s=p.read_text()
    a='        if(node)return node;'
    assert s.count(a)==1
    s=s.replace(a,r'''        if(node && !getenv("INSTANCE_PARITY"))return node;''')
    a='    NSUInteger count=mesh.vertices.length/LCMeshStride;\n    id<MTLBuffer> shading=[device newBufferWithLength:count*sizeof(MeshShadingVertex)'
    assert s.count(a)==1
    s=s.replace(a,r'''    if(surface && getenv("INSTANCE_PARITY")) {
        NSUInteger pos=0,uv=0;
        float dp=0,du=0;
        const MeshPickableVertex *out=surface.bytes;
        for(NSUInteger n=0;n<surface.length/sizeof(*out);++n) {
            const float *v=(const float *)((const uint8_t *)mesh.vertices.bytes+LCMeshStride*n);
            for(int j=0;j<3;j++){float e=fabsf(v[j]-out[n].xyz[j]);dp=fmaxf(dp,e);pos+=e!=0;}
            for(int j=0;j<2;j++){float e=fabsf(v[6+j]-out[n].uv[j]);du=fmaxf(du,e);uv+=e!=0;}
        }
        printf("INST parity vertices=%lu pos=%lu max=%g uv=%lu maxuv=%g\n",surface.length/sizeof(*out),pos,dp,uv,du);fflush(stdout);
    }
'''+a)
    p.write_text(s)
    occlusion=Path('plugins/city/render/VehicleOcclusion.m')
    text=occlusion.read_text()
    text=text.replace('    } else for (NSUInteger i=0;i<count;++i) {', '''    }
    NSMutableData *reference=nil;
    if(getenv("INSTANCE_PARITY")) {
        reference=[NSMutableData dataWithLength:width*height];
        pixels=reference.mutableBytes;
    }
    if(reference || !((const uint8_t *)footprint.bytes)[0]) for (NSUInteger i=0;i<count;++i) {''')
    text=text.replace('    if (device.hasUnifiedMemory && LCRailDrawCovers(texture,covers,*origin)) {', '''    BOOL rendered=device.hasUnifiedMemory && LCRailDrawCovers(texture,covers,*origin);
    if(rendered) {''').replace('if(reference || !((const uint8_t *)footprint.bytes)[0])','if(reference || !rendered)')
    text=text.replace('    vImage_Buffer source = {pixels,height,width,width};', r'''    if(reference) {
        const uint8_t *actual=footprint.bytes;
        NSUInteger diff=0;
        for(NSUInteger i=0;i<width*height;++i)diff+=actual[i]!=pixels[i];
        printf("INST shade pixels=%lu changed=%lu rendered=%d\n",width*height,diff,rendered);
    }
    vImage_Buffer source = {pixels,height,width,width};''')
    occlusion.write_text(text)
