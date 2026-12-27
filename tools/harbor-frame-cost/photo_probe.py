from pathlib import Path
src=Path('plugins/city/render/CityMaterials.m')
s=src.read_text()
a=s.index('static id ArchitectureImage')
s=s[:a]+r'''
#import <mach/mach.h>
extern int CellSurvey;
static long long Charged(void){
    if(!CellSurvey || !getenv("PHOTO_BUDGET"))return 0;
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)!=KERN_SUCCESS)abort();
    return vm.phys_footprint;
}
static const char *Group(NSInteger slot) {
    if(slot<LCMeshFittedFacadeStart)return "street";
    if(LCMeshIsFittedFacade(slot))return "fitted";
    if(LCMeshIsFittedWindow(slot))return "panes";
    if(LCMeshIsStorefront(slot))return "bays";
    if(slot<LCMeshWeatheredPlaster())return "panels";
    if(LCMeshIsElevation(slot))return "elevation";
    if(LCMeshIsPhotoPier(slot))return "piers";
    if(slot>=LCMeshPhotoPierStart() && slot<LCMeshLandmarkAshlar())return "masonry";
    return "misc";
}
''' +s[a:]
s=s.replace('        material.diffuse.contents = url;', '''        long long entered=Charged();
        if(getenv("DIRECT_URL"))material.diffuse.contents=CFBridgingRelease(LCCityImageAtURL(url,0));
        else material.diffuse.contents = url;
        if(entered)printf("PHOTO file %s %lld %s\\n",name.UTF8String,Charged()-entered,object_getClassName(material.diffuse.contents));''')
s=s.replace('    [_photos bind:material];','''    if(getenv("DIRECT_URL"))[_photos bind:material named:material.name.lastPathComponent];
    else [_photos bind:material];''')
s=s.replace('        NSInteger page=LCStreetArtPageForSlot(slot);\n        SCNMaterial *material;', '''        NSInteger page=LCStreetArtPageForSlot(slot);
        long long entered=Charged();
        if(CellSurvey && getenv("PHOTO_SKIP") && strstr(getenv("PHOTO_SKIP"),Group(slot)))return LCCityMaterial(0xffffff,NO);
        SCNMaterial *material;''')
s=s.replace('        LCUseVertexVisibility(material,NO);\n        return material;', '''        LCUseVertexVisibility(material,NO);
        if(entered)printf("PHOTO %s %ld %lld %s\\n",Group(slot),(long)slot,Charged()-entered,object_getClassName(material.diffuse.contents));
        return material;''')
src.write_text('#import <objc/runtime.h>\n'+s)
