#import "BSPFormat.h"

typedef struct { NSUInteger first, count; } BSPMembership;

typedef struct { uint32_t first,last; } BSPClusterSpan;

// Membership sets often contain runs of adjacent clusters. Keep them packed
// as inclusive spans rather than expanding thousands of adjacent leaf IDs.
static BOOL BSPSpanVisible(const uint8_t *bits,NSUInteger bytes,BSPClusterSpan span) {
    NSUInteger first=span.first/8,last=span.last/8;
    if(first>=bytes)return NO;
    uint8_t left=(uint8_t)(0xffu<<(span.first%8));
    uint8_t right=last<bytes?(uint8_t)(0xffu>>(7-span.last%8)):0xff;
    last=MIN(last,bytes-1);
    if(first==last)return (bits[first]&left&right)!=0;
    if((bits[first]&left)||(bits[last]&right))return YES;
    for(NSUInteger k=first+1;k<last;k++)if(bits[k])return YES;
    return NO;
}

// The loader's dictionary groups spatial batches with the same leaf
// membership. Freeze its groups into contiguous cluster addresses once;
// camera updates need neither dictionary enumeration nor NSIndexSet queries.
@implementation BSPVisibilityBatches {
    NSMutableDictionary<NSIndexSet *,NSMutableArray<SCNNode *> *> *_registration;
    NSMutableDictionary<NSIndexSet *,NSNumber *> *_groupIDs;
    NSMutableData *_hidden;
    NSArray<NSArray<SCNNode *> *> *_nodes;
    NSData *_rows, *_members;
}
- (instancetype)init {
    if ((self=[super init])) _registration=[NSMutableDictionary dictionary];
    return self;
}
- (void)registerNode:(SCNNode *)node clusters:(NSIndexSet *)clusters {
    if (!clusters.count) return; // uncovered faces are always visible
    NSParameterAssert(_registration && !_groupIDs && node);
    NSMutableArray *nodes=_registration[clusters];
    if (!nodes) _registration[clusters]=nodes=[NSMutableArray array];
    [nodes addObject:node];
}
// Group zero always draws. Every equal cluster set shares one visibility byte.
- (uint32_t)registerClusters:(NSIndexSet *)clusters {
    if (!clusters.count) return 0;
    NSParameterAssert(_registration && !_registration.count);
    if (!_groupIDs) _groupIDs=[NSMutableDictionary dictionary];
    NSNumber *group=_groupIDs[clusters];
    if (!group) _groupIDs[clusters]=group=@(_groupIDs.count+1);
    return group.unsignedIntValue;
}
- (const uint8_t *)hiddenGroups { return _hidden.bytes; }
- (void)finishRegistration {
    if (!_registration) return;
    NSMutableArray *nodes=_groupIDs?nil:[NSMutableArray arrayWithCapacity:_registration.count];
    if (_groupIDs) _hidden=[NSMutableData dataWithLength:_groupIDs.count+1];
    NSMutableData *rows=[NSMutableData dataWithLength:(_groupIDs.count+_registration.count)*sizeof(BSPMembership)];
    NSMutableData *members=[[NSMutableData alloc] init];
    for (NSIndexSet *membership in (_groupIDs ?: (NSDictionary *)_registration)) {
        BSPMembership row={.first=members.length/sizeof(BSPClusterSpan)};
        [membership enumerateRangesUsingBlock:^(NSRange range,BOOL *stop){
            (void)stop;
            // Source cluster IDs are validated against the signed 32-bit
            // file header before registration; the inclusive end is exact.
            NSCAssert(NSMaxRange(range)-1<=UINT32_MAX,@"BSP cluster index out of range");
            BSPClusterSpan span={(uint32_t)range.location,(uint32_t)(NSMaxRange(range)-1)};
            [members appendBytes:&span length:sizeof(span)];
        }];
        row.count=members.length/sizeof(BSPClusterSpan)-row.first;
        NSUInteger slot=_groupIDs ? _groupIDs[membership].unsignedIntegerValue-1 : nodes.count;
        ((BSPMembership *)rows.mutableBytes)[slot]=row;
        [nodes addObject:_registration[membership]];
    }
    _nodes=nodes; _rows=rows; _members=members;
    _registration=nil; _groupIDs=nil;
}
- (void)applyVisibleBits:(const uint8_t *)bits byteCount:(NSUInteger)bytes {
    const BSPMembership *rows=_rows.bytes;
    const BSPClusterSpan *members=_members.bytes;
    uint8_t *hiddenGroups=_hidden.mutableBytes;
    for(NSUInteger i=0;i<_rows.length/sizeof(*rows);i++) {
        BSPMembership row=rows[i];
        BOOL show=!bits;
        for(NSUInteger j=row.first;!show && j<row.first+row.count;j++)
            show=BSPSpanVisible(bits,bytes,members[j]);
        BOOL hidden=!show;
        if (hiddenGroups) { hiddenGroups[i+1]=hidden; continue; }
        // The SceneKit node remains the source of truth for its model
        // visibility. Even if a caller changed a node since the last camera
        // cluster, restore the intended PVS state on this transition.
        // Unchanged nodes never receive a redundant SceneKit mutation.
        for(SCNNode *node in _nodes[i]) if(node.hidden!=hidden) node.hidden=hidden;
    }
}
@end
