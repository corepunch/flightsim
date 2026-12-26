#import "City.h"
#include <errno.h>
#include "../../../sources/shared/WordIndex.h"

typedef LCGroundCellFace GroundFace;
typedef struct { simd_float2 edge, inward; float half; } CurbRamp;
typedef LCRoadAxis RoadAxis;
typedef struct { simd_float2 left, along, inward; float width; int columns; } ArcadeShadow;

enum { SkyGrid = 101, SkyTolerance = 16, GroundBins = 20*20 }; // two steps in the five-bit bake
@interface LCGroundPatch : NSObject {
@public
    uint8_t sky[SkyGrid*SkyGrid], nonAffine[20*20];
    BOOL hasArcades;
    NSUInteger binOffsets[GroundBins+1];
    // Views into immutable, patch-owned buffers. Do not fetch Objective-C
    // properties and autorelease their values for every physics contact.
    const GroundFace *groundFaces;
    const uint32_t *binFaces;
@private
    NSData *_binData; // owns the storage referenced by binFaces
}
@property(nonatomic,strong,readonly) NSData *faces;
@property(nonatomic) NSData *axes, *stamps, *ramps;
@property(nonatomic) NSData *nonGround; // uint32_t indices of water/hidden survey-cut faces
@property(nonatomic) NSArray<LCRoadSign *> *signs;
@property(nonatomic) NSData *curbs;
@property(nonatomic) NSArray<NSData *> *shadows;
@property(nonatomic) simd_float2 origin;
- (void)installFaces:(NSData *)faces binData:(NSData *)binData;
@end
@implementation LCGroundPatch
- (void)installFaces:(NSData *)faces binData:(NSData *)binData {
    NSAssert(!_faces && !_binData,@"Ground geometry is frozen when installed");
    // Growable face builder capacity is useful during decode, not during
    // residency. Freeze the final bytes once; the bin buffer is already exact.
    _faces=[faces copy];_binData=binData;
    groundFaces=_faces.bytes;binFaces=_binData.bytes;
}
@end

@implementation LCTerrainPlan {
    NSData *_bytes, *_heights;
    NSArray<NSValue *> *_ranges;
    uint32_t _version;
    NSCache<NSNumber *, LCGroundPatch *> *_tiles;
    NSLock *_contactLock;
    NSMutableDictionary<NSNumber *, LCGroundPatch *> *_patches;
    NSMutableArray<NSNumber *> *_patchOrder;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _bytes = data;
    LCCityReader r = LCCityRead(data);
    _version = LCCityWord(&r);
    _low.x = (int32_t)LCCityWord(&r);
    _low.y = (int32_t)LCCityWord(&r);
    _high = -_low;
    NSInteger columns = (NSInteger)_high.x/50, rows = (NSInteger)_high.y/50;
    if (_version < 0x31505456 || _version > 0x34505456 || (_version&0x00ffffff) != 0x00505456 ||
        columns < 1 || columns > 100 || rows < 1 || rows > 100 ||
        _high.x != columns*50 || _high.y != rows*50) {
        LCCityCorrupt(error);
        return nil;
    }
    _grid = (LCSurveyGrid){.columns=columns,.rows=rows};
    NSUInteger size = LCCityWord(&r);
    NSUInteger count = columns*rows, end = r.offset+count*4+size;
    NSMutableArray *ranges = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; ++i) {
        NSUInteger length = LCCityWord(&r);
        if (!length || end > data.length || length > data.length-end) {
            LCCityCorrupt(error);
            return nil;
        }
        [ranges addObject:[NSValue valueWithRange:NSMakeRange(end,length)]];
        end += length;
    }
    if (r.failed || end != data.length) { LCCityCorrupt(error); return nil; }
    NSData *field = [data subdataWithRange:NSMakeRange(r.offset,size)];
    _heights = [field decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:error];
    if (!_heights) return nil;
    if (_heights.length != (columns*20+1)*(rows*20+1)*sizeof(int16_t)) {
        LCCityCorrupt(error);
        return nil;
    }
    _ranges = ranges;
    _tiles = [NSCache new];
    _tiles.countLimit = 64;
    _contactLock = [NSLock new];
    _patches = [NSMutableDictionary dictionary];
    _patchOrder = [NSMutableArray array];
    return self;
}
- (simd_int2)cell:(simd_float2)p {
    simd_float2 q = simd_clamp((p-_low)/100, (simd_float2){0}, (simd_float2){_grid.columns-1,_grid.rows-1});
    return (simd_int2){q.x,q.y};
}
- (float)relief:(simd_float2)p {
    simd_float2 q = simd_clamp((p-_low)/5, (simd_float2){0}, -_low*0.4f);
    int x = MIN(_grid.columns*20-1,(int)q.x), z = MIN(_grid.rows*20-1,(int)q.y);
    int stride = _grid.columns*20+1, i = z*stride+x;
    const int16_t *h = _heights.bytes;
    float u = q.x-x, v = q.y-z;
    float a = h[i]*(1-u)+h[i+1]*u, b = h[i+stride]*(1-u)+h[i+stride+1]*u;
    return (a*(1-v)+b*v)*0.01f;
}

- (simd_float2)heightBoundsAt:(simd_float2)p {
    // Terrain faces interpolate this cell's relief samples. Water and curb
    // rise are the other contributions to the bed used by signal placement.
    simd_int2 cell = [self cell:p];
    int stride = (int)_grid.columns*20+1;
    const int16_t *heights = (const int16_t *)_heights.bytes + 20*(cell.y*stride+cell.x);
    int16_t low = INT16_MAX, high = INT16_MIN;
    for (int z=0;z<=20;z++) {
        for (int x=0;x<=20;x++) {
            int16_t height = heights[z*stride+x];
            low = MIN(low,height);
            high = MAX(high,height);
        }
    }
    // Account for the triangle boundary tolerance in LCTriangleHeight.
    return (simd_float2){fminf(low*.01f,-.06f)-.03f, fmaxf(high*.01f+.13f,-.06f)+.03f};
}

BOOL LCTerrainRaised(uint8_t slot) {
    return slot == 2 || slot == 55 || (slot >= 61 && slot <= 64) || slot == 66 || slot == 67 || slot == 69 || slot == 70;
}
enum { TerrainCut = 250 }; // Survey bed retained, hidden by a layered road.
static BOOL TerrainSlot(uint8_t slot) {
    if (slot==TerrainCut) return YES;
    switch (slot) {
        case 0: case 1: case 9: case 10: case 11: case 35: case 36: case 37:
        case 53: case 54: case 56: case 60: case 68: case LCMeshBikeLane: case LCMeshLawn:
        case LCMeshSand: case LCMeshWater: case LCMeshCourtTape: return YES;
        default: return LCTerrainRaised(slot);
    }
}
static float RampRise(CurbRamp ramp, simd_float2 point) {
    simd_float2 d = point-ramp.edge, side = {-ramp.inward.y,ramp.inward.x};
    float depth = simd_dot(d,ramp.inward), across = fabsf(simd_dot(d,side));
    if (depth < -0.6f || depth >= 1.56f || across >= ramp.half+0.75f) return 1;
    float t = simd_clamp(fmaxf(depth/1.56f,(across-ramp.half)/0.75f),0,1);
    return ramp.half <= 1 ? t : t*t*(3-2*t);
}
// The VTP source already stores the canonical X/Z integers. Retain them
// directly rather than expanding and re-encoding the same corners per face.
static LCGroundCellPoint TerrainPoint(LCTerrainPlan *plan, simd_float2 origin,uint16_t x,uint16_t z,uint8_t slot,const CurbRamp *ramps,NSUInteger count) {
    if(slot==LCMeshWater)return (LCGroundCellPoint){x,z,-.06f};
    simd_float2 p=origin+(simd_float2){x,z}*(1.f/256.f);
    float rise=LCTerrainRaised(slot)?1:0;
    for(NSUInteger i=0;rise>0 && i<count;++i)rise=fminf(rise,RampRise(ramps[i],p));
    return (LCGroundCellPoint){x,z,[plan relief:p]+.13f*rise};
}
static void AddFace(NSMutableData *faces,uint8_t slot,LCGroundCellPoint a,LCGroundCellPoint b,LCGroundCellPoint c) {
    GroundFace face={.p={a,b,c},.slot=slot};
    [faces appendBytes:&face length:sizeof(face)];
}
static BOOL AddContour(NSMutableData *faces,uint8_t slot,const LCGroundCellPoint *points,const simd_float2 *plane,int n) {
    NSData *triangles=LCContourTriangles(plane,n);
    if(!triangles)return NO;
    const uint16_t *indices=triangles.bytes;
    for(NSUInteger i=0;i+2<triangles.length/sizeof(*indices);i+=3)
        AddFace(faces,slot,points[indices[i]],points[indices[i+1]],points[indices[i+2]]);
    return YES;
}
static int GroundBin(float coordinate) { return MIN(19,MAX(0,(int)(coordinate/5))); }
typedef struct { int x0,z0,x1,z1; } LCGroundBins;
static LCGroundBins GroundBinsForFace(const GroundFace *f) {
    uint16_t lx=MIN(f->p[0].x,MIN(f->p[1].x,f->p[2].x)),hx=MAX(f->p[0].x,MAX(f->p[1].x,f->p[2].x));
    uint16_t lz=MIN(f->p[0].z,MIN(f->p[1].z,f->p[2].z)),hz=MAX(f->p[0].z,MAX(f->p[1].z,f->p[2].z));
    int x0=LCGroundCellLowerBin(lx),z0=LCGroundCellLowerBin(lz);
    return (LCGroundBins){x0,z0,MAX(x0,LCGroundCellUpperBin(hx)),MAX(z0,LCGroundCellUpperBin(hz))};
}
static int GroundBinForPoint(LCGroundPatch *tile,simd_float2 point) {
    simd_float2 offset=point-tile.origin;
    return GroundBin(offset.y)*20+GroundBin(offset.x);
}
- (LCGroundPatch *)tile:(NSInteger)key error:(NSError **)error {
    NSNumber *number = @(key);
    LCGroundPatch *tile = [_tiles objectForKey:number];
    if (tile) return tile;
    if (key < 0 || (NSUInteger)key >= _ranges.count) { LCCityCorrupt(error); return nil; }
    NSData *compressed = [_bytes subdataWithRange:_ranges[key].rangeValue];
    NSData *data = [compressed decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:error];
    if (!data) return nil;
    LCCityReader r = LCCityRead(data);
    int step = LCCityByte(&r), rings = LCCityShort(&r);
    int roads = LCCityShort(&r), marks = LCCityShort(&r), posts = LCCityShort(&r), arcades = LCCityShort(&r);
    if (step != 5 && step != 10) { LCCityCorrupt(error); return nil; }
    int rampCount = _version >= 0x32505456 ? LCCityShort(&r) : 0;
    if ((NSUInteger)rampCount > (r.length-r.offset)/20) { LCCityCorrupt(error); return nil; }
    NSMutableData *rampData = [NSMutableData dataWithLength:rampCount*sizeof(CurbRamp)];
    CurbRamp *ramps = rampData.mutableBytes;
    for (int i = 0; i < rampCount; ++i) {
        simd_float2 edge = LCCityPoint(&r), inward = LCCityPoint(&r);
        float half = LCCityFloat(&r);
        if (!(fabsf(simd_length(inward)-1)<0.01f && half>0 && half<=8 && fabsf(edge.x)<10000 && fabsf(edge.y)<10000)) {
            LCCityCorrupt(error);
            return nil;
        }
        ramps[i] = (CurbRamp){edge,inward,half};
    }
    simd_float2 origin = _low+(simd_float2){key%_grid.columns,key/_grid.columns}*100;
    NSMutableData *faces = [NSMutableData data];
    int n = 100/step;
    for (int i = 0; i < n*n; ++i) {
        uint8_t slot = LCCityByte(&r);
        if (slot == 255) continue;
        if (!TerrainSlot(slot)) { LCCityCorrupt(error); return nil; }
        uint16_t x=(uint16_t)(i%n*step*256),z=(uint16_t)(i/n*step*256),d=(uint16_t)(step*256);
        LCGroundCellPoint a=TerrainPoint(self,origin,x,z,slot,ramps,rampCount);
        LCGroundCellPoint b=TerrainPoint(self,origin,x,z+d,slot,ramps,rampCount);
        LCGroundCellPoint c=TerrainPoint(self,origin,x+d,z,slot,ramps,rampCount);
        LCGroundCellPoint e=TerrainPoint(self,origin,x+d,z+d,slot,ramps,rampCount);
        AddFace(faces,slot,a,b,c); AddFace(faces,slot,c,b,e);
    }
    for (int ring=0;ring<rings;++ring) {
        uint8_t slot=LCCityByte(&r); int count=LCCityShort(&r);
        if(!TerrainSlot(slot)||count<3||count>1024){LCCityCorrupt(error);return nil;}
        LCGroundCellPoint points[1024]; simd_float2 plane[1024];
        for(int i=0;i<count;++i) {
            uint16_t x=LCCityShort(&r),z=LCCityShort(&r);
            if(x>25600||z>25600){LCCityCorrupt(error);return nil;}
            points[i]=TerrainPoint(self,origin,x,z,slot,ramps,rampCount);
            plane[i]=origin+(simd_float2){x,z}*(1.f/256.f);
        }
        if(!AddContour(faces,slot,points,plane,count)){LCCityCorrupt(error);return nil;}
    }
    NSMutableData *axes = [NSMutableData data], *stamps = [NSMutableData data];
    NSMutableArray<LCRoadSign *> *signs = [NSMutableArray arrayWithCapacity:posts];
    NSMutableArray<NSData *> *shadows = [NSMutableArray arrayWithCapacity:arcades];
    for (int i = 0; i < roads; ++i) {
        RoadAxis axis;
        if (!LCRoadAxisRead(&r,_version>=0x34505456,&axis)) { LCCityCorrupt(error); return nil; }
        [axes appendBytes:&axis length:sizeof(axis)];
    }
    for (int i = 0; i < marks; ++i) {
        LCRoadStamp stamp;
        if (!LCRoadStampRead(&r,&stamp)) { LCCityCorrupt(error); return nil; }
        [stamps appendBytes:&stamp length:sizeof(stamp)];
    }
    for (int i = 0; i < posts; ++i) {
        LCRoadSign *sign = [LCRoadSign read:&r extended:_version>=0x32505456];
        if (!sign) { LCCityCorrupt(error); return nil; }
        [signs addObject:sign];
    }
    for (int i = 0; i < arcades; ++i) {
        ArcadeShadow shadow;
        shadow.left = LCCityPoint(&r);
        shadow.along = LCCityPoint(&r);
        shadow.inward = (simd_float2){-shadow.along.y,shadow.along.x};
        shadow.width = LCCityFloat(&r);
        shadow.columns = LCCityShort(&r);
        const void *values = LCCityTake(&r,shadow.columns*14);
        if (!values || !shadow.columns || !isfinite(shadow.width) || !isfinite(simd_length_squared(shadow.along)) ||
            !isfinite(simd_length_squared(shadow.left))) { LCCityCorrupt(error); return nil; }
        NSMutableData *data = [NSMutableData dataWithBytes:&shadow length:sizeof(shadow)];
        [data appendBytes:values length:shadow.columns*14];
        [shadows addObject:data];
    }
    const void *sky = LCCityTake(&r,101*101);
    if (!sky || r.offset!=r.length) { LCCityCorrupt(error); return nil; }

    if (r.failed) { LCCityCorrupt(error); return nil; }

    // Keep one canonical triangle in the face array. Each covered 5 m
    // bin stores its index, not another 48-byte copy of the triangle.
    // Two passes give a single compact immutable allocation and preserve
    // the original face iteration order, including overlapping/border hits.
    NSMutableData *nonGround=[NSMutableData data];
    NSUInteger counts[GroundBins]={0};
    const GroundFace *ground=faces.bytes;
    NSUInteger faceCount=faces.length/sizeof(*ground);
    if(faceCount>UINT32_MAX){LCCityCorrupt(error);return nil;}
    for(NSUInteger i=0;i<faceCount;++i){
        if(ground[i].slot==TerrainCut||ground[i].slot==LCMeshWater){
            uint32_t index=(uint32_t)i;[nonGround appendBytes:&index length:sizeof(index)];
        }
        LCGroundBins span=GroundBinsForFace(ground+i);
        for(int z=span.z0;z<=span.z1;++z) for(int x=span.x0;x<=span.x1;++x) ++counts[z*20+x];
    }
    tile=[LCGroundPatch new];
    for(int i=0;i<GroundBins;++i){
        tile->binOffsets[i+1]=tile->binOffsets[i]+counts[i];
        counts[i]=tile->binOffsets[i]; // next unused index in each bin
    }
    NSUInteger total=tile->binOffsets[GroundBins];
    if(total>SIZE_MAX/sizeof(uint32_t)){LCCityCorrupt(error);return nil;}
    NSUInteger indexBytes=total*sizeof(uint32_t);
    uint32_t *indices=indexBytes?malloc(indexBytes):NULL;
    if(indexBytes && !indices){
        if(error)*error=[NSError errorWithDomain:NSPOSIXErrorDomain code:ENOMEM userInfo:nil];
        return nil;
    }
    for(NSUInteger i=0;i<faceCount;++i){
        LCGroundBins span=GroundBinsForFace(ground+i);
        for(int z=span.z0;z<=span.z1;++z) for(int x=span.x0;x<=span.x1;++x) indices[counts[z*20+x]++]=(uint32_t)i;
    }
    for(int i=0;i<GroundBins;++i)NSAssert(counts[i]==tile->binOffsets[i+1],@"Incomplete bin");
    NSData *binData=indexBytes?[NSData dataWithBytesNoCopy:indices length:indexBytes freeWhenDone:YES]:[NSData data];
    [tile installFaces:faces binData:binData];
    tile.nonGround=nonGround;
    tile.origin = origin;
    tile.axes = axes;
    tile.stamps = stamps;
    tile.signs = signs;
    tile.shadows = shadows;
    memcpy(tile->sky,sky,sizeof(tile->sky));
    tile->hasArcades=shadows.count>0;
    for (int bz=0;bz<20;++bz) for (int bx=0;bx<20;++bx) {
        const uint8_t *corner = tile->sky+bz*5*SkyGrid+bx*5;
        int dx=corner[5]-corner[0], dz=corner[5*SkyGrid]-corner[0], lo=0, hi=0;
        for (int z=0;z<=5;++z) for (int x=0;x<=5;++x) {
            int residual=5*(corner[z*SkyGrid+x]-corner[0])-dx*x-dz*z;
            lo=MIN(lo,residual); hi=MAX(hi,residual);
        }
        // Within a 5 m grid square the fitted plane interpolates exactly.
        // If the residual range fits the tolerance, *any* enclosed triangle
        // does too: skip all per-face sampling, even on a steep linear ramp.
        tile->nonAffine[bz*20+bx] = step!=5 || hi-lo>5*SkyTolerance;
    }
    tile.ramps = rampData;
    [_tiles setObject:tile forKey:number];
    return tile;
}

// Ground eligibility uses the *actual* selected triangle. Its barycentric
// coverage tolerance allows a sub-texel near-edge sample; the resulting
// height must nevertheless lie in the convex range of its actual vertex
// elevations. For an otherwise finite hit with numerical extrapolation,
// renormalize only the admitted barycentric weights to nonnegative values.
// This neither creates a ground face nor lifts actual negative terrain.
static float PlayableContactHeight(LCCityTriangle face,simd_float2 p) {
    float h=LCTriangleHeight(face,p);
    if(!isfinite(h))return h;
    float lo=fminf(face.a.y,fminf(face.b.y,face.c.y));
    float hi=fmaxf(face.a.y,fmaxf(face.b.y,face.c.y));
    if(h>=lo&&h<=hi)return h;
    simd_float2 u=LCXZ(face.b)-LCXZ(face.a),v=LCXZ(face.c)-LCXZ(face.a),d=p-LCXZ(face.a);
    float det=LCCross2(u,v),b=LCCross2(d,v)/det,c=LCCross2(u,d)/det;
    float a=fmaxf(0,1-b-c);b=fmaxf(0,b);c=fmaxf(0,c);
    return (a*face.a.y+b*face.b.y+c*face.c.y)/(a+b+c);
}

// Authored spatial objectives need a real ground face, not the retained
// survey bed within an open cut or beneath the sea. Keep the existing hot
// physics bed query and its triangle bins unchanged; water/cut indices are
// consulted only for this explicit layer query.
- (NSNumber *)playableGroundAt:(simd_float2)p {
    if(simd_any(p<_low)||simd_any(p>_high))return nil;
    simd_int2 cell=[self cell:p];NSNumber *key=@(cell.y*_grid.columns+cell.x);
    [_contactLock lock];
    // Hold the patch until the last use of its interior buffers even when
    // other threads evict both caches after the lock is released.
    __attribute__((objc_precise_lifetime)) LCGroundPatch *tile=_patches[key]?:[self tile:key.integerValue error:NULL];
    [_contactLock unlock];
    if(!tile)return nil;
    int bin=GroundBinForPoint(tile,p);
    const uint32_t *indices=tile->binFaces;
    const GroundFace *ground=tile->groundFaces;simd_float2 origin=tile.origin;
    float height=NAN;
    for(NSUInteger i=tile->binOffsets[bin];i<tile->binOffsets[bin+1];++i){
        height=PlayableContactHeight(LCGroundCellTriangle(ground+indices[i],origin),p);if(isfinite(height))break;
    }
    if(!(height>=0))return nil;
    const uint32_t *excluded=tile.nonGround.bytes;
    for(NSUInteger i=0;i<tile.nonGround.length/sizeof(*excluded);i++)
        if(isfinite(LCTriangleHeight(LCGroundCellTriangle(ground+excluded[i],origin),p)))return nil;
    return @(height);
}

- (float)bed:(simd_float2)point {
    simd_float2 p = simd_clamp(point,_low,_high);
    simd_int2 cell = [self cell:p];
    NSNumber *key = @(cell.y*_grid.columns+cell.x);
    [_contactLock lock];
    __attribute__((objc_precise_lifetime)) LCGroundPatch *tile = _patches[key];
    if (!tile) {
        tile = [self tile:key.integerValue error:NULL];
        if (tile) {
            if (_patchOrder.count == 64) {
                [_patches removeObjectForKey:_patchOrder.firstObject];
                [_patchOrder removeObjectAtIndex:0];
            }
            [_patchOrder addObject:key];
            _patches[key] = tile;
        }
    }
    [_contactLock unlock];
    if (!tile) return [self relief:p];

    int bin=GroundBinForPoint(tile,p);
    const uint32_t *indices=tile->binFaces;
    const GroundFace *faces=tile->groundFaces;simd_float2 origin=tile.origin;
    NSUInteger begin=tile->binOffsets[bin],end=tile->binOffsets[bin+1];
    for(NSUInteger i=begin;i<end;++i){
        float height=LCTriangleHeight(LCGroundCellTriangle(faces+indices[i],origin),p);
        if(isfinite(height))return height;
    }
    float best = INFINITY, height = [self relief:p];
    for(NSUInteger i=begin;i<end;++i){
        LCCityTriangle face=LCGroundCellTriangle(faces+indices[i],origin);
        simd_float3 corners[]={face.a,face.b,face.c};
        for (int edge = 0; edge < 3; ++edge) {
            simd_float3 a = corners[edge], d = corners[(edge+1)%3]-a;
            simd_float2 v = LCXZ(d);
            float length = simd_length_squared(v);
            if (length <= 0) continue;
            simd_float3 q = a+d*simd_clamp(simd_dot(p-LCXZ(a),v)/length,0,1);
            float distance = simd_distance_squared(p,LCXZ(q));
            if (distance < best) { best = distance; height = q.y; }
        }
    }
    return height;
}

- (NSArray<LCRoadSign *> *)signsForKey:(NSInteger)key { return [self tile:key error:NULL].signs ?: @[]; }

// Node grids have shared border nodes; interpolate before packing into vertex red.
static float SampleVisibility(const uint8_t *grid, int width, int height, simd_float2 p) {
    simd_float2 q = simd_clamp(p,(simd_float2){0},(simd_float2){width-1,height-1});
    int x = (int)q.x, z = (int)q.y, x1 = MIN(x+1,width-1), z1 = MIN(z+1,height-1);
    float u = q.x-x, v = q.y-z;
    float a = grid[z*width+x]*(1-u)+grid[z*width+x1]*u;
    float b = grid[z1*width+x]*(1-u)+grid[z1*width+x1]*u;
    return (a*(1-v)+b*v)/255.0f;
}
static float TileLight(LCGroundPatch *tile, simd_float2 p) {
    float value = SampleVisibility(tile->sky,SkyGrid,SkyGrid,p-tile.origin);
    if (!tile->hasArcades) return value;
    for (NSData *data in tile.shadows) {
        const ArcadeShadow *shadow = data.bytes;
        simd_float2 d = p-shadow->left;
        float x = simd_dot(d,shadow->along), z = simd_dot(d,shadow->inward);
        if (x<0.39f || x>shadow->width-0.39f || z < -0.66f || z>2.61f) continue;
        value *= SampleVisibility((const uint8_t *)(shadow+1),shadow->columns,14,(simd_float2){x,z+.65f}*4);
    }
    return value;
}
BOOL LCRoadAxisRead(LCCityReader *r, BOOL hasSidewalks, LCRoadAxis *axis) {
    *axis = (LCRoadAxis){0};
    axis->start = LCCityPoint(r);
    simd_float2 end = LCCityPoint(r);
    axis->delta = end-axis->start;
    axis->across = LCCityPoint(r);
    uint8_t code = LCCityByte(r);
    axis->aisle = (code&128)!=0;
    axis->lanes = code&127;
    if (hasSidewalks) axis->sidewalks = LCCityPoint(r);
    float squared = simd_length_squared(axis->delta);
    if (r->failed || !isfinite(squared) || squared<=0 ||
        !LCInside(axis->start,(simd_float2){-9999,-9999},(simd_float2){9999,9999}) ||
        !LCInside(end,(simd_float2){-9999,-9999},(simd_float2){9999,9999}) ||
        !LCInside(axis->across,(simd_float2){-9999,-9999},(simd_float2){9999,9999}) ||
        axis->lanes < 1 || axis->lanes > 6 || !LCInside(axis->sidewalks,(simd_float2){0},(simd_float2){15,15})) return NO;
    axis->scale = 1/squared;
    return YES;
}
BOOL LCRoadAxisDecode(NSData *data, BOOL hasSidewalks, LCRoadAxis *axis) {
    LCCityReader reader = LCCityRead(data);
    return LCRoadAxisRead(&reader,hasSidewalks,axis) && reader.offset==reader.length;
}
float LCRoadAxisStation(LCRoadAxis axis, simd_float2 p) {
    simd_float2 foot = axis.start+axis.delta*(simd_dot(p-axis.start,axis.delta)*axis.scale);
    return fabsf(axis.delta.x)>=fabsf(axis.delta.y) ? foot.x : foot.y;
}
void LCTerrainWalkVertex(LCMeshBatch *batch, simd_float3 p, simd_float3 normal, simd_float2 uv,
                         float light, float lawn, float verge, float width) {
    [batch vertex:p normal:normal uv:(simd_float2){uv.y/width,uv.y} color:(simd_float4){light,lawn,verge,uv.x}];
}
static float AxisDistance(RoadAxis axis, simd_float2 p) {
    simd_float2 d = p-axis.start;
    return simd_length_squared(d-axis.delta*simd_clamp(simd_dot(d,axis.delta)*axis.scale,0,1));
}
static float AxisWidth(RoadAxis axis) { return 0.5f*axis.lanes/fmaxf(0.001f,simd_length(axis.across)); }
float LCRoadAxisLateral(RoadAxis axis, simd_float2 p) {
    float component = fabsf(axis.across.x)>=fabsf(axis.across.y) ? axis.across.x : axis.across.y;
    return simd_dot(p-axis.start,axis.across)*(component<0 ? -1 : 1);
}
simd_float2 LCRoadStripHeading(simd_float2 delta) {
    const float diagonal = 0.41421356237f;
    if (fabsf(delta.y)<=fabsf(delta.x)*diagonal) return (simd_float2){1,0};
    if (fabsf(delta.x)<=fabsf(delta.y)*diagonal) return (simd_float2){0,1};
    return simd_normalize((simd_float2){1,delta.x*delta.y>0 ? 1 : -1});
}
float LCRoadAxisWalkWidth(LCRoadAxis axis, simd_float2 point) {
    return simd_dot(point-axis.start,axis.across)<0 ? axis.sidewalks.x : axis.sidewalks.y;
}
simd_float2 LCRoadAxisWalk(LCRoadAxis axis, simd_float2 p) {
    simd_float2 normal = axis.across/fmaxf(0.001f,simd_length(axis.across));
    float offset = simd_dot(p-axis.start,normal);
    float inset = fabsf(offset)-AxisWidth(axis);
    simd_float2 curb = p-normal*(offset<0 ? -inset : inset);
    return (simd_float2){simd_dot(curb,LCRoadStripHeading(axis.delta)),inset};
}
static NSInteger NearestAxis(const RoadAxis *axes, NSUInteger count, simd_float2 p, BOOL parking) {
    float best = parking ? 25 : 256, coverage = INFINITY;
    NSInteger road = parking ? -3 : -2, covering = -1;
    for (NSUInteger i = 0; i < count; ++i) {
        RoadAxis axis = axes[i];
        if (axis.aisle!=parking) continue;
        float d = AxisDistance(axis,p), half = AxisWidth(axis);
        if (d<best) { best = d; road = i; }
        if (!parking && d<(half+0.75f)*(half+0.75f)) {
            float score = d/fmaxf(1,half*half)-0.4f*(axis.lanes-1);
            if (score<coverage) { coverage = score; covering = i; }
        }
    }
    return covering>=0 ? covering : road;
}
static NSInteger WalkAxis(const RoadAxis *axes, NSUInteger count, simd_float2 p, simd_float2 *heading) {
    float best = INFINITY;
    NSInteger selected = -1;
    for (NSUInteger i = 0; i < count; ++i) {
        RoadAxis axis = axes[i];
        if (axis.aisle || (heading && !simd_equal(LCRoadStripHeading(axis.delta),*heading))) continue;
        float half = AxisWidth(axis), d = AxisDistance(axis,p);
        float reach = fmaxf(16,half+fmaxf(axis.sidewalks.x,axis.sidewalks.y));
        if (d>reach*reach) continue;
        float score = fabsf(sqrtf(d)-half)-fminf(2,axis.lanes-1);
        if (score<best) { best = score; selected = i; }
    }
    return selected;
}
static simd_float3 TerrainNormal(LCTerrainPlan *plan, simd_float2 p) {
    float x = [plan relief:p-(simd_float2){5,0}]-[plan relief:p+(simd_float2){5,0}];
    float z = [plan relief:p-(simd_float2){0,5}]-[plan relief:p+(simd_float2){0,5}];
    return simd_normalize((simd_float3){x,10,z});
}
static BOOL AxisContinues(RoadAxis a, RoadAxis b, simd_float2 p) {
    return a.lanes==b.lanes && fabsf(simd_dot(a.delta,b.delta))*sqrtf(a.scale*b.scale)>0.9f &&
        fabsf(LCRoadAxisLateral(a,p)-LCRoadAxisLateral(b,p))<0.32f;
}

static simd_float3 WalkNormal(LCTerrainPlan *plan, LCGroundPatch *tile, simd_float2 p) {
    simd_float3 normal = TerrainNormal(plan,p);
    float lowest = 1;
    simd_float2 gradient = {0};
    const CurbRamp *ramps = tile.ramps.bytes;
    for (NSUInteger i = 0; i < tile.ramps.length/sizeof(*ramps); ++i) {
        CurbRamp ramp = ramps[i];
        if (ramp.half<=1) continue;
        float rise = RampRise(ramp,p);
        if (rise>=lowest) continue;
        lowest = rise;
        simd_float2 d = p-ramp.edge, side = {-ramp.inward.y,ramp.inward.x};
        float depth = simd_dot(d,ramp.inward), across = simd_dot(d,side);
        float run = depth/1.56f, wing = (fabsf(across)-ramp.half)/0.75f;
        float t = simd_clamp(fmaxf(run,wing),0,1);
        simd_float2 direction = run>=wing ? ramp.inward/1.56f : side/(across<0 ? -0.75f : 0.75f);
        gradient = direction*(6*t*(1-t));
    }
    simd_float2 tilt = gradient*(0.13f*normal.y);
    return simd_normalize(normal-(simd_float3){tilt.x,0,tilt.y});
}
static BOOL ShadowContains(LCGroundPatch *tile, simd_float2 p, float margin) {
    for (NSData *data in tile.shadows) {
        const ArcadeShadow *shadow = data.bytes;
        simd_float2 d = p-shadow->left;
        float x = simd_dot(d,shadow->along), z = simd_dot(d,shadow->inward);
        if (x>=0.39f-margin && x<=shadow->width-0.39f+margin && z>=-0.66f-margin && z<=2.61f+margin) return YES;
    }
    return NO;
}
// A terrain tile uses 4-word keys for position/road identity and 7-word
// keys for walks/trails. Preserve the exact old byte equality (including the
// authored width), but never allocate an NSData or NSNumber to look up a key.
static uint32_t *TerrainSlotForKey(WordIndex *map,const void *key,bool *exists) {
    uint32_t *p=WordIndexSlot(map,key,exists);
    if(!p)[NSException raise:NSMallocException format:@"Cannot grow terrain vertex index"];
    return p;
}
static uint32_t *TerrainVertexSlot(WordIndex *map,simd_float3 p,int32_t axis,bool *exists) {
    struct {float x,y,z;int32_t axis;} k={p.x+0.f,p.y+0.f,p.z+0.f,axis};
    _Static_assert(sizeof(k)==16,"terrain key");return TerrainSlotForKey(map,&k,exists);
}
static uint32_t *WalkVertexSlot(WordIndex *map,simd_float3 p,simd_float2 uv,float width,BOOL onVerge,bool *exists) {
    const float k[]={p.x+0.f,p.y+0.f,p.z+0.f,uv.x+0.f,uv.y+0.f,width,onVerge?1.f:0.f};
    _Static_assert(sizeof(k)==28,"walk key");return TerrainSlotForKey(map,k,exists);
}
static uint32_t TerrainVertex(LCTerrainPlan *plan, LCGroundPatch *tile, LCMeshBatch *batch,
                              WordIndex *vertices, simd_float3 point, NSInteger axis) {
    bool existed;uint32_t *entry=TerrainVertexSlot(vertices,point,(int32_t)axis,&existed);
    if(existed)return *entry;
    simd_float2 p = LCXZ(point), uv = {0};
    simd_float3 normal = TerrainNormal(plan,p);
    float light = TileLight(tile,p), profile = 0;
    uint32_t index;
    if (axis == -1) index = [batch vertex:point normal:normal uv:p light:light];
    else {
        if (axis >= 0) {
            RoadAxis road = ((const RoadAxis *)tile.axes.bytes)[axis];
            uv = (simd_float2){LCRoadAxisStation(road,p),LCRoadAxisLateral(road,p)};
            profile = road.lanes;
        }
        index = [batch vertex:point normal:normal uv:uv color:(simd_float4){light,profile,light,1}];
    }
    *entry=index;
    return index;
}
static uint32_t TrailVertex(LCTerrainPlan *plan, LCGroundPatch *tile, LCMeshBatch *batch,
                            WordIndex *vertices, LCTrailVertex vertex, simd_float2 heading) {
    simd_float2 uv = LCTrailUV(vertex,heading);
    bool existed;uint32_t *entry=WalkVertexSlot(vertices,vertex.point,uv,0,NO,&existed);
    if(existed)return *entry;
    simd_float2 p = LCXZ(vertex.point);
    uint32_t index = [batch vertex:vertex.point normal:TerrainNormal(plan,p) uv:uv light:TileLight(tile,p)];
    *entry=index;
    return index;
}
// A boundary edge decides its own splits, independently of either adjacent
// triangle. Even on thin or coincident contours each recursion halves the edge.
typedef void (^GroundEmit)(LCCityTriangle);
static BOOL SplitSkyEdge(LCGroundPatch *tile, simd_float3 a, simd_float3 b, BOOL arcade) {
    float size=simd_distance_squared(a,b);
    if (size<=(arcade ? .25f : 1.f)) return NO;
    simd_float2 mid=LCXZ((a+b)*.5f);
    if (arcade && ShadowContains(tile,mid,sqrtf(size)*.5f)) return YES;
    return size>1.f && fabsf(TileLight(tile,mid)-(TileLight(tile,LCXZ(a))+TileLight(tile,LCXZ(b)))*.5f)>SkyTolerance/255.f;
}
static void GroundFanEdge(LCGroundPatch *tile, simd_float3 a, simd_float3 b, simd_float3 hub,
                          BOOL arcade, GroundEmit emit) {
    if (!SplitSkyEdge(tile,a,b,arcade)) { emit((LCCityTriangle){a,b,hub}); return; }
    simd_float3 m=(a+b)*.5f;
    GroundFanEdge(tile,a,m,hub,arcade,emit);
    GroundFanEdge(tile,m,b,hub,arcade,emit);
}
static void DrawVisibleFace(LCGroundPatch *tile, LCCityTriangle face, GroundEmit emit, BOOL arcade, int passes) {
    simd_float3 a=face.a, b=face.b, c=face.c, hub=(a+b+c)/3;
    simd_float2 bin=LCXZ(hub)-tile.origin;
    if (!arcade && !tile->nonAffine[GroundBin(bin.y)*20+GroundBin(bin.x)]) { emit(face); return; }
    BOOL ab=SplitSkyEdge(tile,a,b,arcade), bc=SplitSkyEdge(tile,b,c,arcade), ca=SplitSkyEdge(tile,c,a,arcade);
    BOOL curved=NO;
    if (ab+bc+ca<=1) {
        float size=fmaxf(simd_distance_squared(a,b),fmaxf(simd_distance_squared(b,c),simd_distance_squared(c,a)));
        if (size>1.f) {
            float linear=(TileLight(tile,LCXZ(a))+TileLight(tile,LCXZ(b))+TileLight(tile,LCXZ(c)))/3;
            curved=fabsf(TileLight(tile,LCXZ(hub))-linear)>SkyTolerance/255.f;
        }
        if (!curved) {
            if (ab) GroundFanEdge(tile,a,b,c,arcade,emit);
            else if (bc) GroundFanEdge(tile,b,c,a,arcade,emit);
            else if (ca) GroundFanEdge(tile,c,a,b,arcade,emit);
            else emit(face);
            return;
        }
    }
    // Fit interior curvature without adding boundary vertices chosen by the
    // other side's third vertex. Keep the 5 m source triangle's collision,
    // UV frame and plane; at most two additional interior passes are needed
    // for the existing quarter-metre arcade field.
    GroundEmit child=emit;
    if (passes) child=^(LCCityTriangle t){ DrawVisibleFace(tile,t,emit,arcade,passes-1); };
    GroundFanEdge(tile,a,b,hub,arcade,child);
    GroundFanEdge(tile,b,c,hub,arcade,child);
    GroundFanEdge(tile,c,a,hub,arcade,child);
}
static void DrawSurfaceFace(LCTerrainPlan *plan, LCGroundPatch *tile, LCFootwayEdges *walks,
                            LCMeshBatch *batch, WordIndex *vertices, WordIndex *walkVertices,
                            LCCityTriangle face, uint8_t slot) {
    simd_float2 center = LCXZ(face.a+face.b+face.c)/3;
    if (!(LCFootwaySlot(slot) || slot==LCMeshVerge)) {
        DrawVisibleFace(tile,face,^(LCCityTriangle child) {
            uint32_t a=TerrainVertex(plan,tile,batch,vertices,child.a,-1);
            uint32_t b=TerrainVertex(plan,tile,batch,vertices,child.b,-1);
            uint32_t c=TerrainVertex(plan,tile,batch,vertices,child.c,-1);
            [batch triangle:slot a:a b:b c:c];
        },NO,0);
        return;
    }
    const RoadAxis *axes = tile.axes.bytes;
    NSUInteger count = tile.axes.length/sizeof(*axes);
    simd_float2 origin, curb, direction = {1,0};
    BOOL hasCurb = [walks curbAt:center origin:&origin heading:&curb];
    if (hasCurb) direction = LCRoadStripHeading(curb);
    NSInteger i = WalkAxis(axes,count,center,hasCurb ? &direction : NULL);
    RoadAxis axis = i>=0 ? axes[i] : (RoadAxis){0};
    if (i>=0 && !hasCurb) direction = LCRoadStripHeading(axis.delta);
    BOOL deck = slot==LCMeshPavers && i>=0 && LCRoadAxisWalk(axis,center).y<0;
    float width = deck ? 2*AxisWidth(axis) : i>=0 ? LCRoadAxisWalkWidth(axis,center) : 0;
    if (width<=0) width = 8;
    simd_float2 curbNormal = hasCurb ? (simd_float2){-curb.y,curb.x} : (simd_float2){0};
    DrawVisibleFace(tile,face,^(LCCityTriangle child) {
        simd_float3 corners[] = {child.a,child.b,child.c};
        uint32_t indices[3];
        for (int j = 0; j < 3; ++j) {
            simd_float2 p = LCXZ(corners[j]), uv;
            simd_float2 depths = [walks depths:p onVerge:slot==LCMeshVerge];
            if (deck) uv = (simd_float2){simd_dot(p,direction),width*(0.5f+LCRoadAxisLateral(axis,p)/axis.lanes)};
            else if (hasCurb) {
                float offset = simd_dot(p-origin,curbNormal);
                uv = (simd_float2){simd_dot(p-curbNormal*offset,direction),fabsf(offset)};
            } else if (i>=0) uv = LCRoadAxisWalk(axis,p);
            else uv = (simd_float2){p.x,depths.x};
            bool existed;uint32_t *entry=WalkVertexSlot(walkVertices,corners[j],uv,width,slot==LCMeshVerge,&existed);
            if(existed)indices[j]=*entry;
            else {
                indices[j] = batch.vertexCount;
                LCTerrainWalkVertex(batch,corners[j],WalkNormal(plan,tile,p),uv,TileLight(tile,p),depths.x,depths.y,width);
                *entry=indices[j];
            }
        }
        [batch triangle:slot a:indices[0] b:indices[1] c:indices[2]];
    },tile.shadows.count>0,tile.shadows.count ? 2 : 0);
}
static LCGroundFaceView TileFaceView(LCGroundPatch *tile) {
    return (LCGroundFaceView){.packed=tile->groundFaces,.count=tile.faces.length/sizeof(GroundFace),.origin=tile.origin};
}
static void DrawTerrainCurbs(LCTerrainPlan *plan, LCGroundPatch *tile, LCFootwayEdges *walks,
                             LCFootwayEdges *banks, LCMeshBatch *batch) {
    // Tile decoding also serves height/collision queries. Boundary splitting
    // is visual work and unnecessary until a surface mesh actually needs it.
    NSData *curbs;
    @synchronized(tile) {
        if (!tile.curbs) tile.curbs = [LCCurbEdges boundaryFromRaisedView:TileFaceView(tile) origin:tile.origin];
        curbs = tile.curbs;
    }
    const LCCurbEdge *edges = curbs.bytes;
    const RoadAxis *axes = tile.axes.bytes;
    NSUInteger axesCount = tile.axes.length/sizeof(*axes);
    simd_float3 up = {0,1,0};
    for (NSUInteger i = 0; i < curbs.length/sizeof(*edges); ++i) {
        simd_float3 a = edges[i].start, b = edges[i].end;
        simd_float2 p = LCXZ(a), q = LCXZ(b);
        simd_float3 normal = simd_normalize(simd_cross(b-a,up));
        float width = simd_distance(a,b);
        float floorA = [plan relief:p], floorB = [plan relief:q];
        float riseA = fmaxf(0,a.y-floorA), riseB = fmaxf(0,b.y-floorB);
        if (fmaxf(riseA,riseB)<=0.002f) continue;
        float lightA = TileLight(tile,p), lightB = TileLight(tile,q);
        simd_float3 bottomA = {a.x,floorA,a.z}, bottomB = {b.x,floorB,b.z};
        if ([walks bordersGroundFrom:p to:q]) {
            [batch vertex:bottomA normal:normal uv:p light:lightA];
            [batch vertex:bottomB normal:normal uv:q light:lightB];
            [batch vertex:b normal:normal uv:q light:lightB];
            [batch vertex:a normal:normal uv:p light:lightA];
            [batch quad:0];
            continue;
        }
        NSInteger aAxis = WalkAxis(axes,axesCount,p,NULL), bAxis = WalkAxis(axes,axesCount,q,NULL);
        float u = aAxis>=0 ? LCRoadAxisWalk(axes[aAxis],p).x : a.x;
        float v = bAxis>=0 ? LCRoadAxisWalk(axes[bAxis],q).x : b.x;
        if (fabsf(v-u)<0.6f*width || fabsf(v-u)>1.4f*width) {
            u = simd_dot(p,simd_normalize(q-p));
            v = u+width;
        }
        [batch vertex:bottomA normal:normal uv:(simd_float2){u,0} light:lightA];
        [batch vertex:bottomB normal:normal uv:(simd_float2){v,0} light:lightB];
        if ([walks bordersPathFrom:p to:q] || [banks bordersPathFrom:p to:q]) {
            [batch vertex:b normal:normal uv:(simd_float2){v,riseB} light:lightB];
            [batch vertex:a normal:normal uv:(simd_float2){u,riseA} light:lightA];
            [batch quad:3];
            continue;
        }
        simd_float3 lip = up*(0.018f/0.13f);
        [batch vertex:b+lip*riseB normal:normal uv:(simd_float2){v,0.148f} light:lightB];
        [batch vertex:a+lip*riseA normal:normal uv:(simd_float2){u,0.148f} light:lightA];
        [batch quad:3];
        [batch vertex:a+lip*riseA normal:up uv:(simd_float2){u,0.148f} light:lightA];
        [batch vertex:b+lip*riseB normal:up uv:(simd_float2){v,0.148f} light:lightB];
        [batch vertex:b-normal*0.16f normal:up uv:(simd_float2){v,0.308f} light:lightB];
        [batch vertex:a-normal*0.16f normal:up uv:(simd_float2){u,0.308f} light:lightA];
        [batch quad:3];
    }
}
// Water planes are deliberately level. Their noded contour may meet a
// raised coastline; close that actual vertical interface with a quay wall.
static void DrawCoastEdges(LCTerrainPlan *plan,LCGroundPatch *tile,LCMeshBatch *batch) {
    simd_float2 origin=tile.origin;const GroundFace *faces=tile.faces.bytes;
    NSMutableDictionary<NSData *,NSData *> *edges=nil;
    for (NSUInteger i=0;i<tile.faces.length/sizeof(*faces);++i) {
        if (faces[i].slot!=LCMeshWater) continue;
        if (!edges) edges=[NSMutableDictionary dictionary];
        LCCityTriangle face=LCGroundCellTriangle(faces+i,origin);
        simd_float2 p[]={LCXZ(face.a),LCXZ(face.b),LCXZ(face.c)};
        for (int j=0;j<3;j++) {
            simd_float2 a=p[j],b=p[(j+1)%3];
            if (simd_distance_squared(a,b)<.000001f) continue;
            simd_float2 lo=a,hi=b;if (a.x>b.x || (a.x==b.x && a.y>b.y)) {lo=b;hi=a;}
            float line[]={lo.x,lo.y,hi.x,hi.y};NSData *key=[NSData dataWithBytes:line length:sizeof(line)];
            if (edges[key]) [edges removeObjectForKey:key];
            else {
                // Keep the triangle's own orientation for the outward side.
                simd_float2 info[]={a,b,p[(j+2)%3]};
                edges[key]=[NSData dataWithBytes:info length:sizeof(info)];
            }
        }
    }
    for (NSData *value in edges.allValues) {
        simd_float2 p[3];memcpy(p,value.bytes,sizeof(p));
        simd_float2 a=p[0],b=p[1],mid=(a+b)*.5f,side=simd_normalize((simd_float2){b.y-a.y,a.x-b.x});
        if (simd_dot(side,p[2]-mid)>0) side=-side;
        simd_float2 q=mid+side*.025f;
        if (!LCInside(q,plan.low,plan.high) || [plan bed:q]<.05f) continue;
        float ha=[plan relief:a],hb=[plan relief:b];
        if (fmaxf(ha,hb)<.32f) continue; // the shallow beach remains sand, not a retaining wall
        simd_float3 n={-side.x,0,-side.y};float w=simd_distance(a,b);
        simd_float3 A={a.x,-.06f,a.y},B={b.x,-.06f,b.y},C={b.x,hb,b.y},D={a.x,ha,a.y};
        if (simd_dot(simd_cross(B-A,C-A),n)<0) {simd_float3 t=A;A=B;B=t;t=C;C=D;D=t;}
        [batch vertex:A normal:n uv:(simd_float2){0,0} light:1];
        [batch vertex:B normal:n uv:(simd_float2){w,0} light:1];
        [batch vertex:C normal:n uv:(simd_float2){w,C.y+.06f} light:1];
        [batch vertex:D normal:n uv:(simd_float2){0,D.y+.06f} light:1];
        [batch quad:8];
    }
}
- (LCMesh *)mesh:(NSInteger)key detail:(BOOL)detail error:(NSError **)error {
    __attribute__((objc_precise_lifetime)) LCGroundPatch *tile = [self tile:key error:error];
    if (!tile) return nil;
    LCMeshBatch *batch = [LCMeshBatch new];
    simd_float2 origin=tile.origin;const GroundFace *faces = tile.faces.bytes;
    NSUInteger faceCount = tile.faces.length/sizeof(*faces);
    const RoadAxis *axes = tile.axes.bytes;
    NSUInteger axisCount = tile.axes.length/sizeof(*axes);
    if (detail) {
        for (LCRoadSign *sign in tile.signs) [sign draw:batch];
        const LCRoadStamp *stamps = tile.stamps.bytes;
        NSUInteger stampCount=tile.stamps.length/sizeof(*stamps);
        BOOL yardDetails=NO;
        for(NSUInteger j=0;j<stampCount;++j)if(LCRoadStampIsYard(stamps[j].slot)){yardDetails=YES;break;}
        for (NSUInteger i = 0; i < faceCount; ++i) {
            uint8_t surface=faces[i].slot;
            if (!LCRoadStampApplies(surface) && !(yardDetails&&
                (surface==LCMeshAsphaltLot || surface==LCMeshGroundConcrete))) continue;
            LCCityTriangle face = LCGroundCellTriangle(faces+i,origin);
            simd_float2 a = LCXZ(face.a), b = LCXZ(face.b), c = LCXZ(face.c);
            simd_float2 lo = simd_min(a,simd_min(b,c)), hi = simd_max(a,simd_max(b,c));
            for (NSUInteger j = 0; j < stampCount; ++j) {
                LCRoadStamp stamp = stamps[j];
                if (!LCRoadStampAppliesTo(stamp.slot,surface))continue;
                if (stamp.high.x<lo.x || stamp.high.y<lo.y || stamp.low.x>hi.x || stamp.low.y>hi.y) continue;
                LCRoadStampDraw(stamp,face,batch,^float(simd_float2 p) { return TileLight(tile,p); });
            }
        }
        return [batch mesh];
    }
    LCFootwayEdges *walks = [[LCFootwayEdges alloc] initWithFaceView:TileFaceView(tile) trails:nil useCurbs:YES];
    NSIndexSet *trails = [LCFootwayEdges trailsInFaceView:TileFaceView(tile) inRoad:^BOOL(simd_float2 p) {
        for (NSUInteger i = 0; i < axisCount; ++i) {
            RoadAxis axis = axes[i];
            float width = AxisWidth(axis);
            if (!axis.aisle && AxisDistance(axis,p)<=width*width) return YES;
        }
        return NO;
    }];
    LCFootwayEdges *banks = [[LCFootwayEdges alloc] initWithFaceView:TileFaceView(tile) trails:trails useCurbs:NO];
    LCTrailStrip *strip = [[LCTrailStrip alloc] initWithBanks:banks];
    __attribute__((cleanup(WordIndexRelease))) WordIndex terrainIndex={.keyWords=4},walkIndex={.keyWords=7},trailIndex={.keyWords=7},axisIndex={.keyWords=4};
    WordIndex *vertices=&terrainIndex,*walkVertices=&walkIndex,*trailVertices=&trailIndex;
    NSMutableIndexSet *junctions = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < faceCount; ++i) {
        LCCityTriangle face = LCGroundCellTriangle(faces+i,origin);
        uint8_t slot = faces[i].slot;
        if (slot==TerrainCut) continue;
        if ([trails containsIndex:i]) {
            [strip draw:face emit:^(LCTrailVertex a,LCTrailVertex b,LCTrailVertex c,simd_float2 heading,BOOL trail) {
                LCTrailVertex corners[] = {a,b,c};
                uint32_t indices[3];
                for (int j = 0; j < 3; ++j) {
                    LCTrailVertex v = corners[j];
                    indices[j] = trail ? TrailVertex(self,tile,batch,trailVertices,v,heading)
                                       : TerrainVertex(self,tile,batch,vertices,v.point,-1);
                }
                [batch triangle:trail ? slot : 0 a:indices[0] b:indices[1] c:indices[2]];
            }];
            continue;
        }
        if (slot==LCMeshCycleway) slot = 1;
        BOOL parking = slot==10 || slot==LCMeshAsphaltLot;
        if (slot==1 || slot==9 || slot==LCMeshYellowPaint || slot==LCMeshBikeLane || parking) {
            simd_float3 corners[] = {face.a,face.b,face.c};
            NSInteger axis[3];
            uint32_t indices[3];
            for (int j = 0; j < 3; ++j) {
                bool existed;uint32_t *entry=TerrainVertexSlot(&axisIndex,corners[j],parking,&existed);
                int32_t result;
                if(existed)memcpy(&result,entry,sizeof(result));
                else {result=(int32_t)NearestAxis(axes,axisCount,LCXZ(corners[j]),parking);memcpy(entry,&result,sizeof(result));}
                axis[j]=result;
                indices[j] = TerrainVertex(self,tile,batch,vertices,corners[j],axis[j]);
            }
            [batch triangle:slot a:indices[0] b:indices[1] c:indices[2]];
            if (!parking && (axis[0]!=axis[1] || axis[0]!=axis[2])) {
                simd_float2 center = LCXZ(face.a+face.b+face.c)/3;
                if (axis[0]<0 || axis[1]<0 || axis[2]<0 ||
                    !AxisContinues(axes[axis[0]],axes[axis[1]],center) ||
                    !AxisContinues(axes[axis[0]],axes[axis[2]],center)) {
                    for (int j = 0; j < 3; ++j) [junctions addIndex:indices[j]];
                }
            }
        } else if (LCFootwaySlot(slot) || slot==LCMeshVerge) {
            [walks draw:face emit:^(simd_float3 a,simd_float3 b,simd_float3 c) {
                DrawSurfaceFace(self,tile,walks,batch,vertices,walkVertices,(LCCityTriangle){a,b,c},slot);
            }];
        } else DrawSurfaceFace(self,tile,walks,batch,vertices,walkVertices,face,slot);
    }
    DrawTerrainCurbs(self,tile,walks,banks,batch);
    DrawCoastEdges(self,tile,batch);
    LCMesh *mesh = [batch mesh];
    if (!mesh || !junctions.count) return mesh;
    // The same index may belong to a continuous strip and the adjoining junction.
    NSMutableData *colors = [mesh.colors mutableCopy];
    simd_float4 *values = colors.mutableBytes;
    [junctions enumerateIndexesUsingBlock:^(NSUInteger index, __unused BOOL *stop) { values[index].w = 0; }];
    return [[LCMesh alloc] initWithVertices:mesh.vertices colors:colors groups:mesh.groups];
}
@end

// A survey ends at a finite rectangle; the sea should meet the skyline, not
// stop in mid-water 50 metres from a beach. Continue only genuine wet spans
// beyond the survey. A corner projects diagonally to seal adjoining sides.
static simd_float3 Offshore(simd_float3 p,simd_float2 low,simd_float2 high) {
    return p+(simd_float3){(p.x==high.x)-(p.x==low.x),0,(p.z==high.y)-(p.z==low.y)}*1200.f;
}
LCMesh *LCCoastHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high) {
    LCMeshBatch *horizon=nil;
    const float *v=terrain.vertices.bytes;
    for (LCMeshGroup *g in terrain.groups) {
        if (g.slot!=LCMeshWater) continue;
        const uint32_t *indices=g.indices.bytes;
        for (NSUInteger i=0;i<g.indices.length/sizeof(*indices);i+=3) {
            for (int j=0;j<3;++j) {
                const float *a=v+8*indices[i+j], *b=v+8*indices[i+(j+1)%3];
                if (!((a[0]==b[0] && (a[0]==low.x || a[0]==high.x)) ||
                      (a[2]==b[2] && (a[2]==low.y || a[2]==high.y)))) continue;
                if (!horizon) horizon=[LCMeshBatch new];
                simd_float3 start={a[0],a[1],a[2]},end={b[0],b[1],b[2]};
                simd_float3 corners[]={end,start,Offshore(start,low,high),Offshore(end,low,high)};
                for (int k=0;k<4;++k)
                    [horizon vertex:corners[k] normal:(simd_float3){0,1,0} uv:corners[k].xz light:1];
                [horizon quad:LCMeshWater];
            }
        }
    }
    return horizon.mesh;
}
