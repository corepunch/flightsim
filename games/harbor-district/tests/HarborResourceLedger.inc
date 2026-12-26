// Public native QA instrumentation. Device factories return their original +1 resource
// unchanged. Weak identity keys never keep a texture/buffer/heap alive. No swizzle in app.
#import <objc/runtime.h>
#import <execinfo.h>
#import <dlfcn.h>

typedef struct {
    uintptr_t pc[12];
    BOOL seenOnFirstFrame;
} HCreateSite;

static NSMapTable<id<MTLBuffer>, NSMutableData *> *HObserved;

static void HTrack(id<MTLBuffer> buffer) {
    if (!buffer || buffer.length > 4096) return;
    @autoreleasepool {
        @synchronized (HObserved) {
            if ([HObserved objectForKey:buffer]) return;
            HCreateSite site={0};
            void *pcs[14];
            int length=backtrace(pcs,14);
            for (int i=2;i<length;i++) site.pc[i-2]=(uintptr_t)pcs[i];
            [HObserved setObject:[NSMutableData dataWithBytes:&site length:sizeof(site)] forKey:buffer];
        }
    }
}

#define HOOKRET __attribute__((ns_returns_retained))
typedef id (*HBufFn)(id,SEL,NSUInteger,MTLResourceOptions) HOOKRET;
typedef id (*HBytesFn)(id,SEL,const void*,NSUInteger,MTLResourceOptions) HOOKRET;
typedef id (*HNoCopyFn)(id,SEL,void*,NSUInteger,MTLResourceOptions,void(^)(void*,NSUInteger)) HOOKRET;
static HBufFn HOrigBuf;
static HBytesFn HOrigBytes;
static HNoCopyFn HOrigNoCopy;

static id HOOKRET HNewBuf(id o,SEL s,NSUInteger n,MTLResourceOptions p) {
    id r=HOrigBuf(o,s,n,p);HTrack(r);return r;
}
static id HOOKRET HNewBytes(id o,SEL s,const void *x,NSUInteger n,MTLResourceOptions p) {
    id r=HOrigBytes(o,s,x,n,p);HTrack(r);return r;
}
static id HOOKRET HNewNoCopy(id o,SEL s,void *x,NSUInteger n,MTLResourceOptions p,void(^release)(void*,NSUInteger)) {
    id r=HOrigNoCopy(o,s,x,n,p,release);HTrack(r);return r;
}
static IMP HHook(Class c,SEL s,IMP impl) {
    Method m=class_getInstanceMethod(c,s);
    HCheck(m);
    IMP original=method_getImplementation(m);
    class_replaceMethod(c,s,impl,method_getTypeEncoding(m));
    return original;
}
static void HStart(id<MTLDevice> d) {
    if (!getenv("HARBOR_METAL_WEAK_LEDGER")) return;
    HObserved=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality
                                    valueOptions:NSPointerFunctionsStrongMemory];
    Class c=object_getClass(d);
    HOrigBuf=(HBufFn)HHook(c,@selector(newBufferWithLength:options:),(IMP)HNewBuf);
    HOrigBytes=(HBytesFn)HHook(c,@selector(newBufferWithBytes:length:options:),(IMP)HNewBytes);
    HOrigNoCopy=(HNoCopyFn)HHook(c,@selector(newBufferWithBytesNoCopy:length:options:deallocator:),(IMP)HNewNoCopy);
    __weak id weak=nil;
    @autoreleasepool {
        id<MTLBuffer> b=[d newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        weak=b;
        HCheck(b && [HObserved objectForKey:b]);
    }
    HCheck(!weak);
}
static NSString *HFactoryClass(const HCreateSite *site,NSMutableDictionary *cache){
 NSData *key=[NSData dataWithBytes:site->pc length:sizeof(site->pc)];NSString *found=cache[key];if(found)return found;
 NSMutableArray *selected=[NSMutableArray new];
 for(int i=0;i<12&&site->pc[i];i++){
  Dl_info s={0};if(!dladdr((void*)site->pc[i],&s) || !s.dli_fname)continue;
  const char *path=s.dli_fname,*sym=s.dli_sname;
  if(strstr(path,"/Metal.framework")||strstr(path,"/MetalPerformanceShaders")||strstr(path,"/GPUParavirt")||strstr(path,"libobjc")||strstr(path,"dyld"))continue;
  NSString *module=[@(path) lastPathComponent];NSString *name=sym?@(sym):@"(unexported)";
  if([name containsString:@"HNew"]||[name containsString:@"HTrack"]||[name containsString:@"HStart"])continue;
  // Save project/framework symbols only (not app paths, addresses or asset data).
  if(![module isEqualToString:@"SceneKit"]&&![module isEqualToString:@"SpriteKit"]&&![module isEqualToString:@"review"]&&![module isEqualToString:@"CoreImage"]&&![module isEqualToString:@"QuartzCore"]&&![module isEqualToString:@"MetalKit"]&&![module isEqualToString:@"ModelIO"])continue;
  [selected addObject:[NSString stringWithFormat:@"%@:%@",module,name]];if(selected.count>=4)break;
 }
 NSString *result=selected.count?[selected componentsJoinedByString:@" | "]:@"unresolved-native-caller";cache[key]=result;return result;
}
static void HWriteLedger(NSString *path,NSDictionary *rows) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:rows options:NSJSONWritingSortedKeys error:NULL];
    HCheck([data writeToFile:path atomically:YES]);
}

static void HSnapshot(NSString *out,NSString *stage,BOOL first) {
    @autoreleasepool {
        NSMutableDictionary *sites=[NSMutableDictionary new],*siteNames=[NSMutableDictionary new];
        @synchronized (HObserved) {
            for (id<MTLBuffer> buffer in HObserved.keyEnumerator.allObjects) {
                if (buffer.heap) continue;
                NSMutableData *stored=[HObserved objectForKey:buffer];
                HCreateSite *site=stored.mutableBytes;
                if (!site) continue;
                NSString *name=HFactoryClass(site,siteNames);
                NSMutableDictionary *row=sites[name];
                if (!row) {
                    row=[@{@"buffers":@0,@"payloadBytes":@0,@"allocatedBytes":@0,@"survivedFirstFrame":@0} mutableCopy];
                    sites[name]=row;
                }
                row[@"buffers"]=@([row[@"buffers"] unsignedLongLongValue]+1);
                row[@"payloadBytes"]=@([row[@"payloadBytes"] unsignedLongLongValue]+buffer.length);
                row[@"allocatedBytes"]=@([row[@"allocatedBytes"] unsignedLongLongValue]+buffer.allocatedSize);
                row[@"survivedFirstFrame"]=@([row[@"survivedFirstFrame"] unsignedLongLongValue]+site->seenOnFirstFrame);
                if (first) site->seenOnFirstFrame=YES;
            }
        }
        HWriteLedger([out stringByAppendingPathComponent:[stage stringByAppendingPathExtension:@"json"]],sites);
    }
}

static NSString *HGeometryOwner(SCNNode *node) {
    for (SCNNode *n=node;n;n=n.parentNode) {
        NSString *name=n.geometry.name ?: n.name;
        if ([name hasPrefix:@"Vehicle:"]) return @"Vehicle";
        if ([name hasPrefix:@"CityMap:"]) return name;
        if ([name isEqual:@"City"]) return @"City";
    }
    return @"Other";
}

static NSString *HCitySubtree(SCNNode *node) {
    // Restrict the witness to the generic City bucket, whose repeated
    // topologies made it the strongest lead in the earlier full-spawn run.
    if (![HGeometryOwner(node) isEqualToString:@"City"]) return nil;
    NSMutableArray *names=[NSMutableArray new];
    for (SCNNode *n=node;n && ![n.name isEqualToString:@"City"];n=n.parentNode) {
        if (n.name.length) [names insertObject:n.name atIndex:0];
    }
    return names.count ? [names componentsJoinedByString:@"/"] : @"(unnamed City subtree)";
}

static NSArray *HCompleteMeshKey(SCNGeometry *geometry) {
    if (geometry.levelsOfDetail.count || geometry.subdivisionLevel || geometry.shaderModifiers.count) return nil;
    NSMutableArray *sources=[NSMutableArray new],*elements=[NSMutableArray new],*materials=[NSMutableArray new];
    for (SCNGeometrySource *source in geometry.geometrySources) {
        NSData *bytes=source.data;
        if (!bytes) return nil;
        [sources addObject:@[source.semantic,@(source.vectorCount),@(source.floatComponents),
            @(source.componentsPerVector),@(source.bytesPerComponent),@(source.dataOffset),@(source.dataStride),bytes]];
    }
    for (SCNGeometryElement *element in geometry.geometryElements) {
        NSData *bytes=element.data;
        if (!bytes || element.primitiveType!=SCNGeometryPrimitiveTypeTriangles) return nil;
        NSRange range=element.primitiveRange;
        [elements addObject:@[@(element.primitiveCount),@(element.bytesPerIndex),
                              @(range.location),@(range.length),bytes]];
    }
    if (!sources.count || !elements.count) return nil;
    for (SCNMaterial *material in geometry.materials) {
        [materials addObject:[NSValue valueWithNonretainedObject:material]];
    }
    SCNVector3 low,high;
    if (![geometry getBoundingBoxMin:&low max:&high]) return nil;
    return @[geometry.name ?: @"",sources,elements,materials,
             @[@(low.x),@(low.y),@(low.z),@(high.x),@(high.y),@(high.z)]];
}

static void HCityCompleteAliases(NSString *out,SCNScene *scene) {
    @autoreleasepool {
        NSMutableDictionary *subtrees=[NSMutableDictionary new],*rows=[NSMutableDictionary new];
        [scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop) {
            SCNGeometry *geometry=node.geometry;
            if (!geometry || node.skinner || node.morpher) return;
            NSString *subtree=HCitySubtree(node);
            if (!subtree) return;
            NSHashTable *seen=subtrees[subtree];
            if (!seen) {
                seen=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
                subtrees[subtree]=seen;
            }
            [seen addObject:geometry];
        }];
        for (NSString *name in subtrees) {
            NSHashTable *seen=subtrees[name];
            NSMutableSet *keys=[NSMutableSet new];
            NSUInteger eligible=0, duplicateGroups=0;
            for (SCNGeometry *geometry in seen) {
                NSArray *key=HCompleteMeshKey(geometry);
                if (!key) continue;
                eligible++;
                if ([keys containsObject:key]) {
                    for (SCNGeometryElement *element in geometry.geometryElements) {
                        if (element.data.length<=4096) duplicateGroups++;
                    }
                }
                [keys addObject:key];
            }
            rows[name]=@{@"geometryIdentities":@(seen.count),@"comparableGeometries":@(eligible),
                         @"completeKeys":@(keys.count),@"duplicateSmallGroupReferences":@(duplicateGroups)};
        }
        HWriteLedger([out stringByAppendingPathComponent:@"city-complete-aliases.json"],rows);
    }
}

static void HGeometryAliases(NSString *out,SCNScene *scene) {
    // Mounted geometry only. Exact bytes, index width and draw range are
    // separate from GPU residency. A match does not prove a shared upload.
    @autoreleasepool {
        NSMutableDictionary *ownerRows=[NSMutableDictionary new];
        NSMutableDictionary *identities=[NSMutableDictionary new],*elements=[NSMutableDictionary new];
        NSMutableDictionary *groups=[NSMutableDictionary new];
        [scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop) {
            SCNGeometry *g=node.geometry;
            if (!g) return;
            NSString *owner=HGeometryOwner(node);
            NSMutableDictionary *row=ownerRows[owner];
            if (!row) {
                row=[@{@"nodeGroupReferences":@0,@"groupPayloadBytes":@0} mutableCopy];
                ownerRows[owner]=row;
                identities[owner]=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
                elements[owner]=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
                groups[owner]=[NSMutableSet new];
            }
            NSHashTable *geometries=identities[owner],*distinctElements=elements[owner];
            NSMutableSet *distinctGroups=groups[owner];
            BOOL newGeometry=![geometries containsObject:g];
            [geometries addObject:g];
            for (SCNGeometryElement *e in g.geometryElements) {
                if (e.primitiveType!=SCNGeometryPrimitiveTypeTriangles) continue;
                NSData *data=e.data;
                if (!data.length || data.length>4096) continue;
                row[@"nodeGroupReferences"]=@([row[@"nodeGroupReferences"] unsignedLongLongValue]+1);
                if (!newGeometry) continue;
                row[@"groupPayloadBytes"]=@([row[@"groupPayloadBytes"] unsignedLongLongValue]+data.length);
                [distinctElements addObject:e];
                NSRange range=e.primitiveRange;
                [distinctGroups addObject:@[@(e.bytesPerIndex),@(e.primitiveCount),@(range.location),@(range.length),data]];
            }
        }];
        for (NSString *owner in ownerRows) {
            ownerRows[owner][@"uniqueGeometries"]=@([identities[owner] count]);
            ownerRows[owner][@"uniqueElements"]=@([elements[owner] count]);
            ownerRows[owner][@"exactGroupKeys"]=@([groups[owner] count]);
        }
        HWriteLedger([out stringByAppendingPathComponent:@"geometry-aliases.json"],ownerRows);
    }
}
