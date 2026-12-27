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

# Compare the two-channel upload against an otherwise identical ImageIO path.
presentation=Path('plugins/city/native/CityPresentation.m')
page=presentation.read_text()
if 'CompactLandCover(' in page:
    page=page.replace('    if(!image || !device || !LCCompactView(LCCityViewDistance()))return nil;', '''    if(getenv("COMPARE_IMAGE_ONLY"))return nil;
    if(!image || !device || !LCCompactView(LCCityViewDistance()))return nil;''')
    page=page.replace('        if(commands.status==MTLCommandBufferStatusCompleted)return texture;',r'''        if(commands.status==MTLCommandBufferStatusCompleted){
            printf("RAIL cover_rg width=%lu height=%lu mips=%lu bytes=%lu pixel_format=%lu\n",
                   (unsigned long)texture.width,(unsigned long)texture.height,(unsigned long)texture.mipmapLevelCount,
                   (unsigned long)texture.allocatedSize,(unsigned long)texture.pixelFormat);
            return texture;
        }''')
    presentation.write_text(page)
