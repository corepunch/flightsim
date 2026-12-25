#import "BSPGeometry.h"

typedef struct { float normal[3],distance; } Q3VisPlane;
typedef struct { int32_t plane,children[2],bounds[6]; } Q3VisNode;
typedef struct { int32_t cluster,area,bounds[6],firstFace,faceCount,firstBrush,brushCount; } Q3VisLeaf;
typedef struct { char magic[4]; int32_t version; Lump lumps[17]; } Q3VisHeader;

@implementation BSPQuake3Visibility {
    NSData *_file;
    const Q3VisPlane *_planes;
    const Q3VisNode *_nodes;
    const Q3VisLeaf *_leaves;
    const uint8_t *_bits;
    int _clusters,_rowBytes,_lastCluster;
    NSMutableArray<NSMutableIndexSet *> *_faceClusters;
    NSMutableDictionary<NSIndexSet *,NSMutableArray<SCNNode *> *> *_groups;
}
- (instancetype)initWithFile:(NSData *)file {
    if (!(self=[super init])) return nil;
    _file=file; _lastCluster=INT_MIN;
    const uint8_t *base=file.bytes;
    const Lump *l=((const Q3VisHeader *)base)->lumps;
    if (l[2].length%sizeof(Q3VisPlane) || l[3].length%sizeof(Q3VisNode) ||
        l[4].length%sizeof(Q3VisLeaf) || l[5].length%4 || l[13].length%104) return nil;
    int planes=l[2].length/sizeof(Q3VisPlane),nodes=l[3].length/sizeof(Q3VisNode);
    int leaves=l[4].length/sizeof(Q3VisLeaf),faces=l[13].length/104;
    _planes=(const void *)(base+l[2].offset); _nodes=(const void *)(base+l[3].offset);
    _leaves=(const void *)(base+l[4].offset);
    const int32_t *leafFaces=(const void *)(base+l[5].offset);
    _faceClusters=[NSMutableArray arrayWithCapacity:faces];
    for (int i=0;i<faces;i++) [_faceClusters addObject:[NSMutableIndexSet indexSet]];
    _groups=[NSMutableDictionary dictionary];
    if (!l[16].length) return self;
    if (l[16].length<8 || !nodes) return nil;
    const int32_t *vis=(const void *)(base+l[16].offset);
    _clusters=vis[0]; _rowBytes=vis[1];
    if (_clusters<1 || _rowBytes<((int64_t)_clusters+7)/8 ||
        !BSPRange(8,(int64_t)_clusters*_rowBytes,l[16].length)) return nil;
    _bits=(const uint8_t *)(vis+2);
    for (int i=0;i<leaves;i++) {
        Q3VisLeaf leaf=_leaves[i];
        if (leaf.cluster < -1 || leaf.cluster>=_clusters || !BSPRange(leaf.firstFace,leaf.faceCount,l[5].length/4)) return nil;
        for (int j=0;j<leaf.faceCount;j++) {
            int face=leafFaces[leaf.firstFace+j];
            if (!BSPRange(face,1,faces)) return nil;
            if (leaf.cluster>=0) [_faceClusters[face] addIndex:leaf.cluster];
        }
    }
    NSMutableData *marks=[NSMutableData dataWithLength:nodes]; uint8_t *state=marks.mutableBytes;
    NSMutableArray<NSNumber *> *stack=[NSMutableArray arrayWithObject:@0];
    while (stack.count) {
        int i=stack.lastObject.intValue; [stack removeLastObject];
        if (i<0) { state[~i]=2; continue; }
        if (state[i]==2) continue;
        if (state[i]==1) return nil;
        state[i]=1; [stack addObject:@(~i)];
        Q3VisNode n=_nodes[i];
        if (!BSPRange(n.plane,1,planes)) return nil;
        for (int c=0;c<2;c++) {
            int k=n.children[c];
            if (k<0) { if (!BSPRange(~k,1,leaves)) return nil; }
            else { if (!BSPRange(k,1,nodes)) return nil; [stack addObject:@(k)]; }
        }
    }
    return self;
}
- (NSIndexSet *)clustersForFace:(NSUInteger)face { return _faceClusters[face]; }
- (void)registerNode:(SCNNode *)node clusters:(NSIndexSet *)clusters {
    if (!clusters.count) return;
    if (!_groups[clusters]) _groups[clusters]=[NSMutableArray array];
    [_groups[clusters] addObject:node];
}
- (void)finishRegistration { _faceClusters=nil; }
- (void)updateAtMapPoint:(simd_float3)p {
    if (!_bits) return;
    int i=0;
    while (i>=0) {
        Q3VisNode n=_nodes[i]; Q3VisPlane plane=_planes[n.plane];
        simd_float3 normal={plane.normal[0],plane.normal[1],plane.normal[2]};
        i=n.children[simd_dot(p,normal)<plane.distance];
    }
    int cluster=_leaves[~i].cluster;
    if (cluster==_lastCluster) return;
    _lastCluster=cluster;
    const uint8_t *row=cluster<0 ? NULL : _bits+(NSUInteger)cluster*_rowBytes;
    for (NSIndexSet *membership in _groups) {
        BOOL show=!row;
        for (NSUInteger c=membership.firstIndex;!show && c!=NSNotFound;c=[membership indexGreaterThanIndex:c])
            show=(row[c/8] & (1<<(c%8)))!=0;
        for (SCNNode *node in _groups[membership]) node.hidden=!show;
    }
}
@end
