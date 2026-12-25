"""Inject identical read-only, end-of-view counters into the two real review binaries."""
import sys
from pathlib import Path
src=Path(sys.argv[1])
s=src.read_text()
def replace(a,b):
 global s
 assert s.count(a)==1,(a,s.count(a))
 s=s.replace(a,b)
replace('#import "Review.h"', '''#import "Review.h"
#import <mach/mach.h>
#import <malloc/malloc.h>
static id<MTLDevice> counterDevice;
static __weak HWorld *counterWorld;
static void Counter(const char *phase) {
    task_vm_info_data_t vm={0}; mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)!=KERN_SUCCESS) abort();
    malloc_statistics_t allocation={0}; malloc_zone_statistics(NULL,&allocation);
    HWorld *w=counterWorld;
    fprintf(stdout,"MEASURE %s %llu %zu %u %llu %lu %lu %.6f\\n",phase,
      (unsigned long long)counterDevice.currentAllocatedSize,allocation.size_in_use,allocation.blocks_in_use,
      (unsigned long long)vm.phys_footprint,(unsigned long)w.cars.count,(unsigned long)w.npcs.count,w.elapsed);
    fflush(stdout);
}''')
replace('HWorld *world = ReviewWorld(directory);','HWorld *world = ReviewWorld(directory); counterWorld=world;')
replace('id<MTLDevice> device = MTLCreateSystemDefaultDevice();','id<MTLDevice> device = MTLCreateSystemDefaultDevice(); counterDevice=device;')
replace('shot(name,eye,target,58);','shot(name,eye,target,58); Counter(name.UTF8String);')
replace('    return 0;\n}', '    Counter("closed"); return 0;\n}')
src.write_text(s)
