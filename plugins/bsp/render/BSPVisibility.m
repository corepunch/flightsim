#import "BSPFormat.h"

@implementation BSPVisibility {
    NSData *_file;
    const BSPNode *_nodes;
    const BSPLeaf *_leaves;
    const Plane *_planes;
    int _head, _lastCluster, _clusterCount;
    NSMutableArray<NSMutableIndexSet *> *_faceClusters;
    NSArray<NSData *> *_rows;
    NSMutableDictionary<NSIndexSet *,NSMutableArray<SCNNode *> *> *_groups;
}

- (instancetype)initWithFile:(NSData *)file head:(int)head {
    if (!(self=[super init])) return nil;
    _file=file;
    _head=head;
    _lastCluster=INT_MIN;
    const uint8_t *base=file.bytes;
    const Lump *l=((const Header *)base)->lumps;
    if (!l[3].length) return self;
    if (l[3].length<4 || l[4].length%sizeof(BSPNode) || l[8].length%sizeof(BSPLeaf) || l[9].length%2) return nil;
    _nodes=(const void *)(base+l[4].offset);
    _leaves=(const void *)(base+l[8].offset);
    _planes=(const void *)(base+l[1].offset);
    const uint16_t *leafFaces=(const void *)(base+l[9].offset);
    int nodes=l[4].length/sizeof(BSPNode), leaves=l[8].length/sizeof(BSPLeaf), faces=l[6].length/sizeof(Face);
    if (!BSPRange(head,1,nodes)) return nil;
    // Mark reachable nodes in postorder to reject cycles before the camera walks the tree.
    NSMutableData *marks=[NSMutableData dataWithLength:nodes];
    uint8_t *state=marks.mutableBytes;
    NSMutableArray<NSNumber *> *stack=[NSMutableArray arrayWithObject:@(head)];
    while (stack.count) {
        int i=stack.lastObject.intValue;
        [stack removeLastObject];
        if (i<0) { state[~i]=2; continue; }
        if (state[i]==2) continue;
        if (state[i]==1) return nil;
        state[i]=1;
        [stack addObject:@(~i)];
        BSPNode n=_nodes[i];
        if (!BSPRange(n.plane,1,l[1].length/sizeof(Plane))) return nil;
        for (int c=0;c<2;c++) {
            int k=n.children[c];
            if (k<0) { if (!BSPRange(~k,1,leaves)) return nil; }
            else { if (!BSPRange(k,1,nodes)) return nil; [stack addObject:@(k)]; }
        }
    }
    const uint8_t *vis=base+l[3].offset;
    const int32_t *offsets=(const int32_t *)vis;
    _clusterCount=offsets[0];
    if (_clusterCount<1 || _clusterCount>leaves || !BSPRange(4,8LL*_clusterCount,l[3].length)) return nil;
    _faceClusters=[NSMutableArray arrayWithCapacity:faces];
    for (int i=0;i<faces;i++) [_faceClusters addObject:[NSMutableIndexSet indexSet]];
    for (int i=0;i<leaves;i++) {
        BSPLeaf leaf=_leaves[i];
        if (leaf.cluster < -1 || leaf.cluster>=_clusterCount || !BSPRange(leaf.first,leaf.count,l[9].length/2)) return nil;
        for (int j=0;j<leaf.count;j++) {
            unsigned f=leafFaces[leaf.first+j];
            if (f>=faces) return nil;
            if (leaf.cluster>=0) [_faceClusters[f] addIndex:leaf.cluster];
        }
    }
    // Keep compressed rows in the mapped file. Only the current camera cluster is expanded.
    NSUInteger bytes=(_clusterCount+7)/8;
    NSMutableArray *rows=[NSMutableArray arrayWithCapacity:_clusterCount];
    for (int c=0;c<_clusterCount;c++) {
        int start=offsets[1+c*2], k=start;
        if (start<4+8*_clusterCount || start>=l[3].length) return nil;
        for (NSUInteger j=0;j<bytes;) {
            if (k>=l[3].length) return nil;
            if (vis[k++]) { j++; continue; }
            if (k>=l[3].length || !vis[k] || vis[k]>bytes-j) return nil;
            j+=vis[k++];
        }
        [rows addObject:[NSData dataWithBytesNoCopy:(void *)(vis+start) length:k-start freeWhenDone:NO]];
    }
    _rows=rows;
    _groups=[NSMutableDictionary dictionary];
    return self;
}
- (NSIndexSet *)clustersForFace:(NSUInteger)face { return _faceClusters[face]; }
- (void)registerNode:(SCNNode *)node clusters:(NSIndexSet *)clusters {
    if (!clusters.count || !_groups) return;
    if (!_groups[clusters]) _groups[clusters]=[NSMutableArray array];
    [_groups[clusters] addObject:node];
}
- (void)finishRegistration { _faceClusters=nil; }
- (void)updateAtMapPoint:(simd_float3)p {
    if (!_rows) return;
    int i=_head;
    while (i>=0) {
        BSPNode n=_nodes[i];
        Plane plane=_planes[n.plane];
        simd_float3 normal={plane.n[0],plane.n[1],plane.n[2]};
        i=n.children[simd_dot(p,normal)<=plane.distance];
    }
    int cluster=_leaves[~i].cluster;
    if (cluster==_lastCluster) return;
    _lastCluster=cluster;
    NSMutableIndexSet *visible=[NSMutableIndexSet indexSet];
    if (cluster>=0) {
        NSData *row=_rows[cluster];
        const uint8_t *bits=row.bytes;
        for (NSUInteger k=0,first=0;k<row.length;) {
            unsigned byte=bits[k++];
            if (!byte) { first+=8*bits[k++]; continue; }
            for (int b=0;b<8;b++) if (byte&(1<<b)) [visible addIndex:first+b];
            first+=8;
        }
    }
    for (NSIndexSet *membership in _groups) {
        BOOL show=cluster<0;
        for (NSUInteger c=membership.firstIndex;!show && c!=NSNotFound;c=[membership indexGreaterThanIndex:c])
            show=[visible containsIndex:c];
        for (SCNNode *node in _groups[membership]) node.hidden=!show;
    }
}
@end
