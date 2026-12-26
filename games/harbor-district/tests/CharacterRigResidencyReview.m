#import "Checks.h"
#import <Metal/Metal.h>
#import <mach/mach.h>
#import <malloc/malloc.h>

static NSHashTable *Identities(void) {
    return [[NSHashTable alloc]initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
}

static void Sample(const char *stage,id<MTLDevice> device) {
    task_vm_info_data_t info={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)==KERN_SUCCESS);
    malloc_statistics_t stats={0};
    malloc_zone_statistics(NULL,&stats);
    printf("%s physical=%llu heapLive=%zu heapBlocks=%u device=%lu\n",
           stage,(unsigned long long)info.phys_footprint,stats.size_in_use,stats.blocks_in_use,
           (unsigned long)device.currentAllocatedSize);
}

static void Record(NSData *data,NSHashTable *unique,NSUInteger *references) {
    if (!data) return;
    [unique addObject:data];
    ++*references;
}

static NSUInteger Bytes(NSHashTable<NSData *> *data) {
    NSUInteger bytes=0;
    for (NSData *buffer in data) bytes+=buffer.length;
    return bytes;
}

// A distinct NSData wrapper can still expose all or part of another
// wrapper’s storage. Keep every wrapper live while measuring the union.
static NSUInteger ExposedBytes(NSHashTable<NSData *> *data) {
    NSArray<NSData *> *sorted=[data.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSData *a,NSData *b) {
        uintptr_t left=(uintptr_t)a.bytes,right=(uintptr_t)b.bytes;
        return left<right?NSOrderedAscending:left>right?NSOrderedDescending:NSOrderedSame;
    }];
    uintptr_t last=0;
    NSUInteger bytes=0;
    for (NSData *buffer in sorted) {
        if (!buffer.length) continue;
        uintptr_t start=(uintptr_t)buffer.bytes,end=start+buffer.length;
        HCheck(start && end>start);
        if (end<=last) continue;
        bytes+=end-MAX(start,last);
        last=end;
    }
    return bytes;
}

static void Census(const char *stage,NSArray<HSkinnedPerson *> *actors) {
    @autoreleasepool {
        NSHashTable *nodes=Identities(),*bones=Identities(),*skins=Identities(),*geometry=Identities();
        NSHashTable *materials=Identities(),*diffuse=Identities(),*masks=Identities();
        NSHashTable *vertices=Identities(),*indices=Identities(),*influences=Identities(),*buffers=Identities();
        NSHashTable *players=Identities(),*animations=Identities();
        __block NSUInteger vertexRefs=0,indexRefs=0,influenceRefs=0,boneRefs=0,bindMatrices=0;
        for (HSkinnedPerson *actor in actors) {
            for (NSString *key in actor.skeleton.animationKeys) {
                SCNAnimationPlayer *player=[actor.skeleton animationPlayerForKey:key];
                [players addObject:player];
                [animations addObject:player.animation];
            }
            [actor.node enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop) {
                [nodes addObject:node];
                SCNSkinner *skin=node.skinner;
                if (!skin) return;
                [skins addObject:skin];
                boneRefs+=skin.bones.count;
                bindMatrices+=skin.boneInverseBindTransforms.count;
                for (SCNNode *bone in skin.bones) [bones addObject:bone];
                Record(skin.boneWeights.data,influences,&influenceRefs);
                Record(skin.boneIndices.data,influences,&influenceRefs);
                SCNGeometry *mesh=skin.baseGeometry?:node.geometry;
                HCheck(mesh);
                [geometry addObject:mesh];
                for (NSString *semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,
                                              SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticTangent,
                                              SCNGeometrySourceSemanticColor]) {
                    for (SCNGeometrySource *source in [mesh geometrySourcesForSemantic:semantic])
                        Record(source.data,vertices,&vertexRefs);
                }
                for (SCNGeometryElement *element in mesh.geometryElements) Record(element.data,indices,&indexRefs);
                for (SCNMaterial *material in mesh.materials) {
                    [materials addObject:material];
                    if (material.diffuse.contents) [diffuse addObject:material.diffuse.contents];
                    if (material.shaderModifiers.count) {
                        SCNMaterialProperty *mask=[material valueForKey:@"dyeMask"];
                        if (mask.contents) [masks addObject:mask.contents];
                    }
                }
            }];
        }
        for (NSHashTable *group in @[vertices,indices,influences])
            for (NSData *buffer in group) [buffers addObject:buffer];
        printf("%s inventory actors=%lu nodes=%lu bones=%lu boneRefs=%lu bindMatrixRefs=%lu skins=%lu "
               "geometry=%lu materials=%lu diffuseContents=%lu maskContents=%lu "
               "vertexBuffers=%lu/%lu/%lu indexBuffers=%lu/%lu/%lu influenceBuffers=%lu/%lu/%lu "
               "influenceExposedBytes=%lu uniquePublicBufferBytes=%lu activePlayers=%lu activeAnimations=%lu\n",stage,
               (unsigned long)actors.count,(unsigned long)nodes.count,(unsigned long)bones.count,
               (unsigned long)boneRefs,(unsigned long)bindMatrices,(unsigned long)skins.count,
               (unsigned long)geometry.count,(unsigned long)materials.count,(unsigned long)diffuse.count,
               (unsigned long)masks.count,(unsigned long)vertices.count,(unsigned long)vertexRefs,(unsigned long)Bytes(vertices),
               (unsigned long)indices.count,(unsigned long)indexRefs,(unsigned long)Bytes(indices),
               (unsigned long)influences.count,(unsigned long)influenceRefs,(unsigned long)Bytes(influences),
               (unsigned long)ExposedBytes(influences),(unsigned long)Bytes(buffers),(unsigned long)players.count,(unsigned long)animations.count);
    }
}

static void Add(NSMutableArray<HSkinnedPerson *> *actors,NSString *look,NSUInteger variant) {
    @autoreleasepool {
        HSkinnedPerson *actor=[HSkinnedPerson make:look clothVariant:variant];
        HCheck(actor.node && actor.clothVariant==variant);
        [actors addObject:actor];
    }
}

static void Drain(void) {
    @autoreleasepool {
        [SCNTransaction flush];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
    }
}

static SCNNode *Body(SCNNode *root) {
    return [root childNodeWithName:@"Body" recursively:YES];
}

static void CloneEvidence(NSString *look, const char *path, SCNNode *original, SCNNode *clone) {
    SCNSkinner *source=Body(original).skinner;
    SCNSkinner *skin=Body(clone).skinner;
    HCheck(source && skin);
    NSUInteger inside=0,originalBones=0;
    for (NSUInteger i=0;i<skin.bones.count;++i) {
        SCNNode *bone=skin.bones[i];
        if (i<source.bones.count && bone==source.bones[i]) ++originalBones;
        for (SCNNode *n=bone;n;n=n.parentNode) {
            if (n==clone) { ++inside; break; }
        }
    }
    printf("clone %s %s bones=%lu original=%lu inside=%lu skinShared=%d skeletonShared=%d "
           "skeletonInClone=%d geometryShared=%d canSetBaseGeometry=%d\n",
           look.UTF8String,path,(unsigned long)skin.bones.count,(unsigned long)originalBones,
           (unsigned long)inside,skin==source,skin.skeleton==source.skeleton,
           skin.skeleton==[clone childNodeWithName:@"Armature" recursively:YES],
           skin.baseGeometry==source.baseGeometry,[skin respondsToSelector:@selector(setBaseGeometry:)]);
    NSArray *sources=@[source.boneWeights,source.boneIndices],*copies=@[skin.boneWeights,skin.boneIndices];
    for (NSUInteger i=0;i<copies.count;++i) {
        SCNGeometrySource *a=sources[i],*b=copies[i];
        NSData *ad=a.data,*bd=b.data;
        printf("source %s %s %s count=%ld components=%ld bytes=%ld float=%d stride=%ld offset=%ld length=%lu "
               "sourceShared=%d dataShared=%d bytesShared=%d contentsEqual=%d\n",
               look.UTF8String,path,b.semantic.UTF8String,(long)b.vectorCount,
               (long)b.componentsPerVector,(long)b.bytesPerComponent,b.floatComponents,
               (long)b.dataStride,(long)b.dataOffset,(unsigned long)bd.length,a==b,ad==bd,
               ad.bytes==bd.bytes,[ad isEqual:bd]);
    }
}

static void CloneProbe(void) {
    NSArray *looks=[@[@"player"] arrayByAddingObjectsFromArray:HCivilianCast()];
    for (NSString *look in looks) @autoreleasepool {
        NSURL *model=nil;
        for (NSURL *root in HDataDirectories()) {
            NSURL *url=[root URLByAppendingPathComponent:[NSString stringWithFormat:@"people/%@.usdz",look]];
            if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) { model=url; break; }
        }
        HCheck(model);
        NSError *error=nil;
        SCNScene *scene=[SCNScene sceneWithURL:model options:nil error:&error];
        HCheck(scene && !error);
        SCNNode *root=scene.rootNode;
        CloneEvidence(look,"imported-clone",root,[root clone]);
        HSkinnedPerson *actor=[HSkinnedPerson make:look];
        HCheck(actor.node);
        CloneEvidence(look,"bound-live-clone",actor.node,[actor.node clone]);
        HSkinnedPerson *dyed=[HSkinnedPerson make:look clothVariant:1];
        HCheck(dyed.node);
        CloneEvidence(look,"separate-dyed-instance",actor.node,dyed.node);
        [actor.skeleton removeAllAnimations];
        CloneEvidence(look,"bound-quiet-clone",actor.node,[actor.node clone]);
    }
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc==2);
        if (!strcmp(argv[1],"clone")) { CloneProbe(); return 0; }
        HCheck(!strcmp(argv[1],"counters") || !strcmp(argv[1],"inventory"));
        // Sample a clean process in counters mode. The public SceneKit
        // accessors can materialize lazy wrappers when enumerating inventory.
        BOOL census=!strcmp(argv[1],"inventory");
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        NSMutableArray<HSkinnedPerson *> *actors=[NSMutableArray arrayWithCapacity:122];
        NSArray<NSString *> *cast=HCivilianCast();
        Drain();
        Sample("no-model",device);
        Add(actors,@"woman",0);
        __weak SCNNode *firstRoot=actors.firstObject.node;
        Drain();
        Sample("first-model",device);
        if (census) Census("first-model",actors);
        Add(actors,@"woman",0);
        Drain();
        Sample("second-same-model",device);
        if (census) Census("second-same-model",actors);
        Add(actors,@"woman",1);
        Drain();
        Sample("same-model-dye",device);
        if (census) Census("same-model-dye",actors);
        Add(actors,@"hoodie",0);
        Drain();
        Sample("distinct-model",device);
        if (census) Census("distinct-model",actors);
        Add(actors,@"player",0);
        // A 122-actor fixture covering every installed appearance and dye.
        // Real scheduled city population and Metal draws use first-frame-memory.
        for (NSUInteger i=0;actors.count<122;++i)
            Add(actors,cast[i%cast.count],(i/cast.count)%4);
        Drain();
        Sample("full-cast",device);
        if (census) Census("full-cast",actors);
        [actors removeAllObjects];
        Drain();
        Sample("teardown",device);
        printf("teardown firstActorRootAlive=%d\n",firstRoot!=nil);
        Add(actors,@"woman",0);
        Drain();
        Sample("return-first-model",device);
        if (census) Census("return-first-model",actors);
    }
    return 0;
}
