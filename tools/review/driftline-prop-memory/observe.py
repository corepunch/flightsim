from pathlib import Path
p=Path("games/driftline/tests/PropWitness.m")
s=p.read_text()
a="#import <Metal/Metal.h>"; b="static void FramePitch(";c="static void Frame(DWorld"
assert all(s.count(k)==1 for k in (a,b,c))
s=s.replace(a,a+"\n#import <mach/mach.h>\n#import <malloc/malloc.h>").replace(b,"static void FramePitchRun(")
s=s.replace(c,"static void FramePitch(DWorld *w,DRenderer *r,SCNScene *s,SCNNode *cam,simd_float3 target,float pitch,NSString *file) {\n    FramePitchRun(w,r,s,cam,target,pitch,file);\n    task_vm_info_data_t vm={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;\n    CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS);\n    malloc_statistics_t h={0};malloc_zone_statistics(NULL,&h);\n    id<MTLDevice> d=MTLCreateSystemDefaultDevice();CHECK(d);\n    simd_float3 xyz=w.player.position;\n    printf(\"PROP_MEMORY %s %s %.6f %.6f %.6f %zu %llu %zu %zu %zu %llu\\n\",file.UTF8String,w.interior.UTF8String,xyz.x,xyz.y,xyz.z,w.crew.count,\n      (unsigned long long)vm.phys_footprint,h.size_in_use,(size_t)h.blocks_in_use,h.size_allocated,(unsigned long long)d.currentAllocatedSize);\n    fflush(stdout);\n}\n"+"\n"+c)
p.write_text(s)
