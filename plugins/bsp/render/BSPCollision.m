#import "BSPCollision.h"
#import <math.h>
#import <stdlib.h>

// The disk records used by the collision reader, independent of the renderer.
typedef struct { int32_t offset,length; } CollisionLump;
typedef struct { char magic[4]; int32_t version; CollisionLump lumps[17]; } CollisionHeader;
typedef struct { char name[64]; int32_t flags,contents; } CollisionShader;
typedef struct { float normal[3],distance; } CollisionPlane;
typedef struct { float bounds[6]; int32_t firstFace,faceCount,firstBrush,brushCount; } CollisionModel;
typedef struct { int32_t plane,children[2],bounds[6]; } CollisionNode;
typedef struct { int32_t cluster,area,bounds[6],firstFace,faceCount,firstBrush,brushCount; } CollisionLeaf;
typedef struct { int32_t firstSide,sideCount,shader; } CollisionBrush;
typedef struct { int32_t plane,shader; } CollisionSide;
typedef struct { simd_float3 normal; float distance; } ClipPlane;
typedef struct { uint32_t first,count,contents; simd_float3 mins,maxs; } ClipBrush;
typedef struct { ClipPlane plane; int32_t children[2]; } ClipNode;
typedef struct { uint32_t first,count; } ClipLeaf;

static BOOL CollisionRange(int64_t start,int64_t count,int64_t limit) {
    return start>=0 && count>=0 && start<=limit && count<=limit-start;
}
static simd_float3 CollisionScene(simd_float3 p) { return simd_make_float3(p.x,p.z,-p.y); }

@implementation BSPQuake3Collision {
    NSData *_planes, *_brushes, *_nodes, *_leaves, *_leafBrushes;
    NSIndexSet *_unlinked;
}
- (instancetype)initWithFile:(NSData *)file scale:(float)scale {
    if (!(self=[super init]) || !isfinite(scale) || scale<=0 || file.length<sizeof(CollisionHeader)) return nil;
    const uint8_t *base=file.bytes;
    const CollisionHeader *header=file.bytes;
    if (memcmp(header->magic,"IBSP",4) || header->version!=46) return nil;
    for (int i=0;i<17;i++) if (!CollisionRange(header->lumps[i].offset,header->lumps[i].length,file.length) || header->lumps[i].offset%4) return nil;
#define RECORDS(name,type,index) \
    if (header->lumps[index].length%sizeof(type)) return nil; \
    const type *name=(const type *)(base+header->lumps[index].offset); \
    int name##Count=header->lumps[index].length/sizeof(type)
    RECORDS(shaders,CollisionShader,1); RECORDS(planes,CollisionPlane,2);
    RECORDS(nodes,CollisionNode,3); RECORDS(leaves,CollisionLeaf,4); RECORDS(leafBrushes,int32_t,6);
    RECORDS(models,CollisionModel,7); RECORDS(brushes,CollisionBrush,8); RECORDS(sides,CollisionSide,9);
#undef RECORDS
    if (!modelsCount || !CollisionRange(models[0].firstBrush,models[0].brushCount,brushesCount)) return nil;
    if (!nodesCount || !leavesCount) return nil;
    NSMutableData *outPlanes=[NSMutableData data], *outBrushes=[NSMutableData data];
    NSMutableData *mapping=[NSMutableData dataWithLength:(NSUInteger)brushesCount*sizeof(int32_t)];
    int32_t *map=mapping.mutableBytes;
    for (int i=0;i<brushesCount;i++) map[i]=-1;
    for (int i=models[0].firstBrush;i<models[0].firstBrush+models[0].brushCount;i++) {
        CollisionBrush brush=brushes[i];
        if (!CollisionRange(brush.shader,1,shadersCount) || !CollisionRange(brush.firstSide,brush.sideCount,sidesCount) || brush.sideCount<4) return nil;
        uint32_t contents=(uint32_t)shaders[brush.shader].contents;
        if (!(contents & (BSPContentsSolid|BSPContentsPlayerClip))) continue;
        map[i]=(int32_t)(outBrushes.length/sizeof(ClipBrush));
        ClipBrush out={.first=(uint32_t)(outPlanes.length/sizeof(ClipPlane)),.count=(uint32_t)brush.sideCount,.contents=contents,
            .mins=simd_make_float3(-INFINITY,-INFINITY,-INFINITY),.maxs=simd_make_float3(INFINITY,INFINITY,INFINITY)};
        for (int j=0;j<brush.sideCount;j++) {
            CollisionSide side=sides[brush.firstSide+j];
            if (!CollisionRange(side.plane,1,planesCount)) return nil;
            CollisionPlane p=planes[side.plane];
            simd_float3 n=CollisionScene(simd_make_float3(p.normal[0],p.normal[1],p.normal[2]));
            float length=simd_length(n);
            if (!isfinite(length) || length<0.0001f || !isfinite(p.distance)) return nil;
            ClipPlane plane={n/length,p.distance/(scale*length)};
            [outPlanes appendBytes:&plane length:sizeof plane];
            for (int axis=0;axis<3;axis++) {
                // Only exact axial planes define a conservative brush bound.
                if (fabsf(plane.normal[axis])==1.f && plane.normal[(axis+1)%3]==0 && plane.normal[(axis+2)%3]==0) {
                    if (plane.normal[axis]>0) out.maxs[axis]=fminf(out.maxs[axis],plane.distance);
                    else out.mins[axis]=fmaxf(out.mins[axis],-plane.distance);
                }
            }
        }
        [outBrushes appendBytes:&out length:sizeof out];
    }
    NSMutableData *outNodes=[NSMutableData data], *outLeaves=[NSMutableData data], *outLeafBrushes=[NSMutableData data];
    for (int i=0;i<nodesCount;i++) {
        CollisionNode n=nodes[i];
        if (!CollisionRange(n.plane,1,planesCount)) return nil;
        CollisionPlane p=planes[n.plane];
        simd_float3 normal=CollisionScene(simd_make_float3(p.normal[0],p.normal[1],p.normal[2]));
        float length=simd_length(normal);
        if (!isfinite(length) || length<0.0001f || !isfinite(p.distance)) return nil;
        for (int c=0;c<2;c++) {
            int32_t child=n.children[c];
            if (child>=0 ? !CollisionRange(child,1,nodesCount) : !CollisionRange(~child,1,leavesCount)) return nil;
        }
        ClipNode node={.plane={normal/length,p.distance/(scale*length)},.children={n.children[0],n.children[1]}};
        [outNodes appendBytes:&node length:sizeof node];
    }
    // Reject cycles before traversing a potentially untrusted tree at query time.
    NSMutableData *states=[NSMutableData dataWithLength:nodesCount]; uint8_t *state=states.mutableBytes;
    NSMutableData *reachableLeaves=[NSMutableData dataWithLength:leavesCount]; uint8_t *reachable=reachableLeaves.mutableBytes;
    NSMutableArray<NSNumber *> *stack=[NSMutableArray arrayWithObject:@0];
    while (stack.count) {
        int i=stack.lastObject.intValue; [stack removeLastObject];
        if (i<0) { state[~i]=2; continue; }
        if (state[i]==2) continue;
        if (state[i]==1) return nil;
        state[i]=1; [stack addObject:@(~i)];
        for (int c=0;c<2;c++) {
            int child=nodes[i].children[c];
            if (child>=0) [stack addObject:@(child)]; else reachable[~child]=1;
        }
    }
    NSMutableIndexSet *unlinked=[NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0,outBrushes.length/sizeof(ClipBrush))];
    for (int i=0;i<leavesCount;i++) {
        CollisionLeaf leaf=leaves[i];
        if (!CollisionRange(leaf.firstBrush,leaf.brushCount,leafBrushesCount)) return nil;
        ClipLeaf out={.first=(uint32_t)(outLeafBrushes.length/sizeof(uint32_t))};
        for (int j=0;j<leaf.brushCount;j++) {
            int32_t index=leafBrushes[leaf.firstBrush+j];
            if (!CollisionRange(index,1,brushesCount)) return nil;
            if (map[index]<0) continue;
            uint32_t mapped=(uint32_t)map[index];
            [outLeafBrushes appendBytes:&mapped length:sizeof mapped]; out.count++;
            if (reachable[i]) [unlinked removeIndex:mapped];
        }
        [outLeaves appendBytes:&out length:sizeof out];
    }
    _planes=[outPlanes copy]; _brushes=[outBrushes copy]; _nodes=[outNodes copy];
    _leaves=[outLeaves copy]; _leafBrushes=[outLeafBrushes copy]; _unlinked=[unlinked copy];
    return self;
}
- (BSPCollisionTrace)traceFrom:(simd_float3)start to:(simd_float3)end
                         mins:(simd_float3)mins maxs:(simd_float3)maxs contents:(uint32_t)contents {
    BSPCollisionTrace result={.fraction=1};
    const ClipPlane *planes=_planes.bytes; const ClipBrush *brushes=_brushes.bytes;
    simd_float3 sweepMin=simd_min(start,end)+mins, sweepMax=simd_max(start,end)+maxs;
    const ClipNode *nodes=_nodes.bytes; const ClipLeaf *leaves=_leaves.bytes;
    const uint32_t *leafBrushes=_leafBrushes.bytes;
    // Most maps fit entirely on the stack; larger maps use bounded heap storage.
    NSUInteger brushCount=_brushes.length/sizeof(ClipBrush), nodeCount=_nodes.length/sizeof(ClipNode);
    NSUInteger wordCount=(brushCount+63)/64, stackCapacity=nodeCount+1;
    uint64_t localBits[32]={0}; int32_t localStack[1024];
    uint64_t *bits=wordCount<=32 ? localBits : calloc(wordCount,sizeof(uint64_t));
    int32_t *stack=stackCapacity<=1024 ? localStack : malloc(stackCapacity*sizeof(int32_t));
    BOOL scanAll=!bits || !stack;
    if (!scanAll) {
        for (NSUInteger i=_unlinked.firstIndex;i!=NSNotFound;i=[_unlinked indexGreaterThanIndex:i]) bits[i/64]|=UINT64_C(1)<<(i%64);
        NSUInteger depth=0; stack[depth++]=0;
        while (depth) {
            int32_t nodeIndex=stack[--depth];
            if (nodeIndex<0) {
                ClipLeaf leaf=leaves[~nodeIndex];
                for (uint32_t j=0;j<leaf.count;j++) {
                    uint32_t i=leafBrushes[leaf.first+j]; bits[i/64]|=UINT64_C(1)<<(i%64);
                }
                continue;
            }
            ClipNode node=nodes[nodeIndex]; simd_float3 n=node.plane.normal;
            simd_float3 low=simd_select(sweepMax,sweepMin,n>=0), high=simd_select(sweepMin,sweepMax,n>=0);
            if (simd_dot(n,high)>=node.plane.distance) stack[depth++]=node.children[0];
            if (simd_dot(n,low)<=node.plane.distance) stack[depth++]=node.children[1];
        }
    }
    for (NSUInteger i=0;i<brushCount;i++) {
        if (!scanAll && !(bits[i/64] & (UINT64_C(1)<<(i%64)))) continue;
        ClipBrush brush=brushes[i];
        if (!(brush.contents & contents) || simd_any(sweepMax<brush.mins) || simd_any(sweepMin>brush.maxs)) continue;
        float enter=0,leave=1; BOOL outside=NO,miss=NO; simd_float3 hitNormal=simd_make_float3(0,0,0);
        for (uint32_t j=0;j<brush.count;j++) {
            ClipPlane plane=planes[brush.first+j];
            simd_float3 corner=simd_select(maxs,mins,plane.normal>=0);
            float distance=plane.distance-simd_dot(plane.normal,corner);
            float a=simd_dot(plane.normal,start)-distance, b=simd_dot(plane.normal,end)-distance;
            if (a>0) outside=YES;
            if (a>0 && b>=a) { miss=YES; break; }
            if (a<=0 && b<=0) continue;
            float t=a/(a-b);
            if (a>b) { if (t>enter) { enter=t; hitNormal=plane.normal; } }
            else leave=fminf(leave,t);
            if (enter>leave) { miss=YES; break; }
        }
        if (miss) continue;
        if (!outside) { result.hit=YES; result.startSolid=YES; result.fraction=0; result.normal=simd_make_float3(0,0,0); }
        else if (!result.hit || enter<result.fraction) { result.hit=YES; result.fraction=enter; result.normal=hitNormal; }
    }
    if (bits!=localBits) free(bits);
    if (stack!=localStack) free(stack);
    return result;
}
@end
