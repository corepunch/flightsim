"""Measure the single cold mount and run the paired arm with it bypassed."""
from pathlib import Path
p=Path('plugins/city/render/CityMapRenderer.m')
s=p.read_text()
old='''    if (!hadTerrain && _loaded.count && !_emptyModels)
        malloc_zone_pressure_relief(NULL,16u*1024*1024);'''
assert s.count(old)==1
p.write_text('#import <mach/mach.h>\n'+s.replace(old,'''    if (!hadTerrain && _loaded.count && !_emptyModels) {
        task_vm_info_data_t a={0},b={0};
        mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
        task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&a,&n);
        CFAbsoluteTime start=CFAbsoluteTimeGetCurrent();
        if (!getenv("QA_KEEP_PAGES")) malloc_zone_pressure_relief(NULL,16u*1024*1024);
        double ms=(CFAbsoluteTimeGetCurrent()-start)*1000;
        n=TASK_VM_INFO_COUNT;
        task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&b,&n);
        printf("COLD before=%llu after=%llu reusable_before=%llu reusable_after=%llu ms=%.4f\\n",
            (unsigned long long)a.phys_footprint,(unsigned long long)b.phys_footprint,
            (unsigned long long)a.reusable,(unsigned long long)b.reusable,ms);
    }'''))
