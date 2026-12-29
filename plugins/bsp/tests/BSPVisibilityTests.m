#import "../render/BSPGeometry.h"
#import <assert.h>

@interface CountedNode : SCNNode
@property(nonatomic) NSUInteger hiddenWrites;
@end
@implementation CountedNode
- (void)setHidden:(BOOL)hidden { _hiddenWrites++; [super setHidden:hidden]; }
@end

// These are actual binary BSP PVS/leaf records, not another renderer. A
// ten-cluster world exercises both zero-run and literal-byte Quake II rows.
enum { Clusters=10, Leaves=11, RowBytes=2 };
typedef struct { char magic[4]; int32_t version; Lump lumps[17]; } Q3Header;
typedef struct { float normal[3],distance; } Q3Plane;
typedef struct { int32_t plane,children[2],bounds[6]; } Q3Node;
typedef struct { int32_t cluster,area,bounds[6],firstFace,faceCount,firstBrush,brushCount; } Q3Leaf;

static void LumpData(NSMutableData *file,Lump *lump,const void *bytes,NSUInteger size) {
    lump->offset=(int32_t)file.length; lump->length=(int32_t)size;
    [file appendBytes:bytes length:size];file.length=(file.length+3)&~(NSUInteger)3;
}
static void VisibleRow(int c,uint8_t row[RowBytes]) {
    row[0]=row[1]=0;row[c/8]=(uint8_t)(1u<<(c%8));
    if(c==1){row[0]|=1;row[1]|=2;} // also cluster 0 and 9
}

static NSData *Q2Fixture(BOOL badVis,BOOL noVis) {
    Header h={.magic={'I','B','S','P'},.version=38};
    NSMutableData *file=[NSMutableData dataWithLength:sizeof h];
    Plane planes[Clusters]={0};BSPNode nodes[Clusters]={0};BSPLeaf leaves[Leaves]={0};
    Face faces[Clusters]={0};uint16_t refs[Clusters]={0};
    for(int i=0;i<Clusters;i++){
        planes[i].n[0]=1;planes[i].distance=i*10;
        nodes[i].plane=i;nodes[i].children[0]=i+1<Clusters?i+1:~Clusters;nodes[i].children[1]=~i;
        leaves[i].cluster=i;leaves[i].first=i;leaves[i].count=1;refs[i]=i;
    }
    leaves[Clusters].cluster=-1;
    LumpData(file,&h.lumps[1],planes,sizeof planes);
    LumpData(file,&h.lumps[4],nodes,sizeof nodes);
    LumpData(file,&h.lumps[6],faces,sizeof faces);
    LumpData(file,&h.lumps[8],leaves,sizeof leaves);
    LumpData(file,&h.lumps[9],refs,sizeof refs);
    if(!noVis) {
        NSMutableData *vis=[NSMutableData dataWithLength:4+8*Clusters];
        ((int32_t *)vis.mutableBytes)[0]=Clusters;
        for(int i=0;i<Clusters;i++) {
            int32_t offset[2]={(int32_t)vis.length,(int32_t)vis.length};
            [vis replaceBytesInRange:NSMakeRange(4+8*i,8) withBytes:offset];
            uint8_t bytes[RowBytes];VisibleRow(i,bytes);
            for(unsigned j=0;j<RowBytes;j++) if(bytes[j]) [vis appendBytes:&bytes[j] length:1];
                else {uint8_t run[]={0,badVis&&i==0?3:1};[vis appendBytes:run length:2];}
        }
        LumpData(file,&h.lumps[3],vis.bytes,vis.length);
    }
    // Even absent optional lumps point to a legal aligned offset.
    for(int i=0;i<19;i++)if(!h.lumps[i].offset)h.lumps[i].offset=(int32_t)file.length;
    [file replaceBytesInRange:NSMakeRange(0,sizeof h) withBytes:&h];
    return file;
}
static NSData *Q3Fixture(BOOL badVis,BOOL noVis) {
    Q3Header h={.magic={'I','B','S','P'},.version=46};
    NSMutableData *file=[NSMutableData dataWithLength:sizeof h];
    Q3Plane planes[Clusters]={0};Q3Node nodes[Clusters]={0};Q3Leaf leaves[Leaves]={0};
    uint8_t faces[104*Clusters]={0};int32_t refs[Clusters]={0};
    for(int i=0;i<Clusters;i++){
        planes[i].normal[0]=1;planes[i].distance=i*10;
        nodes[i].plane=i;nodes[i].children[0]=i+1<Clusters?i+1:~Clusters;nodes[i].children[1]=~i;
        leaves[i].cluster=i;leaves[i].firstFace=i;leaves[i].faceCount=1;refs[i]=i;
    }
    leaves[Clusters].cluster=-1;
    LumpData(file,&h.lumps[2],planes,sizeof planes);
    LumpData(file,&h.lumps[3],nodes,sizeof nodes);
    LumpData(file,&h.lumps[4],leaves,sizeof leaves);
    LumpData(file,&h.lumps[5],refs,sizeof refs);
    LumpData(file,&h.lumps[13],faces,sizeof faces);
    if(!noVis) {
        uint8_t vis[8+Clusters*RowBytes]={0};
        int32_t header[2]={Clusters,badVis?1:RowBytes};memcpy(vis,header,8);
        for(int i=0;i<Clusters;i++)VisibleRow(i,vis+8+i*RowBytes);
        LumpData(file,&h.lumps[16],vis,sizeof vis);
    }
    for(int i=0;i<17;i++)if(!h.lumps[i].offset)h.lumps[i].offset=(int32_t)file.length;
    [file replaceBytesInRange:NSMakeRange(0,sizeof h) withBytes:&h];
    return file;
}
static BSPVisibility *Visibility(BOOL quake3,BOOL corrupt,BOOL absent) {
    return quake3?[[BSPQuake3Visibility alloc] initWithFile:Q3Fixture(corrupt,absent)]:
                  [[BSPVisibility alloc] initWithFile:Q2Fixture(corrupt,absent) head:0];
}
static NSArray<CountedNode *> *Register(BSPVisibility *vis) {
    NSMutableArray *nodes=[NSMutableArray array];
    for(int i=0;i<Clusters;i++) {
        NSIndexSet *clusters=[vis clustersForFace:i];
        assert(!clusters || ([clusters containsIndex:i]&&clusters.count==1));
        CountedNode *n=[CountedNode node];[nodes addObject:n];
        [vis registerNode:n clusters:clusters];
    }
    [vis finishRegistration];return nodes;
}
static NSUInteger Writes(NSArray<CountedNode *> *nodes){
    NSUInteger result=0;for(CountedNode*n in nodes)result+=n.hiddenWrites;return result;
}
static void CheckRow(NSArray<CountedNode *> *nodes,int cluster) {
    uint8_t row[RowBytes];if(cluster>=0)VisibleRow(cluster,row);
    for(int i=0;i<Clusters;i++)assert(nodes[i].hidden==(cluster>=0 && !(row[i/8]&(1u<<(i%8)))));
}
static simd_float3 Camera(int cluster){return (simd_float3){cluster*10.f-5,0,0};}

static void CheckDialect(BOOL quake3) {
    @autoreleasepool {
        assert(!Visibility(quake3,YES,NO));
        BSPVisibility *vis=Visibility(quake3,NO,NO),*independent=Visibility(quake3,NO,NO);
        assert(vis&&independent);
        NSArray *nodes=Register(vis),*other=Register(independent);
        [vis updateAtMapPoint:Camera(0)];CheckRow(nodes,0);CheckRow(other,-1);
        assert(Writes(nodes)==9);
        [vis updateAtMapPoint:Camera(0)+(simd_float3){1,0,0}]; assert(Writes(nodes)==9);
        // An external visibility mutation in the same camera cluster is
        // untouched until the next cluster transition, exactly as before.
        CountedNode *external=nodes[2];external.hidden=NO;
        [vis updateAtMapPoint:Camera(0)];assert(!external.hidden);
        [vis updateAtMapPoint:Camera(1)];CheckRow(nodes,1);CheckRow(other,-1);
        assert(Writes(nodes)==13); // 9 + external write + 3 actual corrections
        [vis updateAtMapPoint:Camera(9)];CheckRow(nodes,9);
        [vis updateAtMapPoint:Camera(Clusters)];CheckRow(nodes,-1);
        [vis updateAtMapPoint:Camera(0)];CheckRow(nodes,0);
        [independent updateAtMapPoint:Camera(9)];CheckRow(other,9);CheckRow(nodes,0);
        BSPVisibility *absent=Visibility(quake3,NO,YES);assert(absent);
        NSArray *without=Register(absent);[absent updateAtMapPoint:Camera(0)];CheckRow(without,-1);
        assert(Writes(without)==0);
    }
}
static void CheckBatchUnion(void) {
    BSPVisibilityBatches *batches=[BSPVisibilityBatches new];
    CountedNode *a=[CountedNode node],*b=[CountedNode node],*unclustered=[CountedNode node];
    NSMutableIndexSet *clusters=[NSMutableIndexSet indexSetWithIndex:1];[clusters addIndex:9];
    [batches registerNode:a clusters:clusters];[batches registerNode:b clusters:clusters];
    [batches registerNode:unclustered clusters:[NSIndexSet indexSet]];
    [batches finishRegistration];
    uint8_t row[]={0,2};[batches applyVisibleBits:row byteCount:2];assert(!a.hidden&&!b.hidden);
    row[1]=0;[batches applyVisibleBits:row byteCount:2];assert(a.hidden&&b.hidden&&!unclustered.hidden);
    [batches applyVisibleBits:row byteCount:2];assert(a.hiddenWrites==1&&b.hiddenWrites==1);
    row[0]=2;[batches applyVisibleBits:row byteCount:2];assert(!a.hidden&&!b.hidden);
    // Outside all clusters preserves the original all-visible rule.
    [batches applyVisibleBits:NULL byteCount:0];assert(a.hiddenWrites==2&&b.hiddenWrites==2&&!unclustered.hiddenWrites);
}
static void CheckPVSGroups(void) {
    BSPVisibilityBatches *batches=[BSPVisibilityBatches new];
    NSMutableIndexSet *first=[NSMutableIndexSet indexSetWithIndex:1];[first addIndex:9];
    NSMutableIndexSet *same=[NSMutableIndexSet indexSetWithIndex:1];[same addIndex:9];
    NSIndexSet *other=[NSIndexSet indexSetWithIndex:2];
    uint32_t a=[batches registerClusters:first],b=[batches registerClusters:same],c=[batches registerClusters:other];
    assert(a==1 && b==a && c==2 && [batches registerClusters:[NSIndexSet indexSet]]==0);
    [batches finishRegistration];
    const uint8_t *hidden=[batches hiddenGroups];assert(hidden && hidden[0]==0);
    uint8_t row[]={0,2}; // shared group is visible through cluster 9; group 2 is not
    [batches applyVisibleBits:row byteCount:sizeof row];assert(hidden[a]==0 && hidden[c]==1);
    row[1]=0;row[0]=4; // only the second group is now visible
    [batches applyVisibleBits:row byteCount:sizeof row];assert(hidden[a]==1 && hidden[c]==0);
    [batches applyVisibleBits:NULL byteCount:0];assert(hidden[a]==0 && hidden[c]==0);
}
// A contiguous inclusive span crossing bytes must neither admit a bit
// just outside its first/last mask, nor read past a truncated row. An
// independent same-byte span exercises the combined endpoint mask.
static void CheckSpanEndpoints(void) {
    BSPVisibilityBatches *batches=[BSPVisibilityBatches new];
    CountedNode *wide=[CountedNode node],*narrow=[CountedNode node];
    [batches registerNode:wide clusters:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(3,25)]];
    [batches registerNode:narrow clusters:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(9,3)]];
    [batches finishRegistration];
    uint8_t row[4]={4,1,0,16}; // clusters 2,8,28 all outside narrow; cluster 8 is in wide
    [batches applyVisibleBits:row byteCount:4];assert(!wide.hidden&&narrow.hidden);
    row[1]=0;[batches applyVisibleBits:row byteCount:4];assert(wide.hidden&&narrow.hidden);
    row[0]=8;[batches applyVisibleBits:row byteCount:1];assert(!wide.hidden&&narrow.hidden);
    row[0]=0;row[3]=8;[batches applyVisibleBits:row byteCount:3];assert(wide.hidden&&narrow.hidden);
    [batches applyVisibleBits:row byteCount:4];assert(!wide.hidden&&narrow.hidden);
    row[3]=0;row[1]=2;[batches applyVisibleBits:row byteCount:2];assert(!wide.hidden&&!narrow.hidden);
    row[1]=16;[batches applyVisibleBits:row byteCount:2];assert(!wide.hidden&&narrow.hidden);
    [batches applyVisibleBits:row byteCount:0];assert(wide.hidden&&narrow.hidden);
    [batches applyVisibleBits:NULL byteCount:0];assert(!wide.hidden&&!narrow.hidden);
}
int main(void){
    @autoreleasepool { CheckDialect(NO);CheckDialect(YES);CheckBatchUnion();CheckPVSGroups();CheckSpanEndpoints(); }
    puts("PASS Q2/Q3 PVS literal/RLE/invalid/outside rows, independent worlds, external overrides, exact delta writes, group IDs, unclustered batches and inclusive span endpoints.");
    return 0;
}
