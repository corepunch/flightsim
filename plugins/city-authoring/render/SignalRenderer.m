#import "CityRender.h"
#import "../../city/src/City.h"
#import "../../buildings/scene-kit/LCScene.h"
#import "../../mesh/Mesh.h"

#ifdef LC_METAL_COOK
#import <objc/runtime.h>
static char SignalBankKey;
#endif

typedef struct { simd_float3 center,right,normal; NSUInteger first; } SignalFace;

static void SignalPlate(LCMeshBatch *batch,SignalFace face,NSInteger slot,const simd_float2 *points,int count,float depth) {
    simd_float4 color={1,1,1,1};
    if (face.first!=NSNotFound && slot!=41) {
        NSInteger offset=slot==LCMeshHand ? 0 : slot==LCMeshWalk ? 1 : slot-42;
        color.w=(float)(face.first+offset);
    }
    for (int i=2;i<count;++i) {
        const simd_float2 triangle[] = {points[0],points[i-1],points[i]};
        for (int j=0;j<3;++j) {
            simd_float2 q = triangle[j];
            simd_float3 p = face.center+face.right*q.x+face.normal*depth+(simd_float3){0,q.y,0};
            [batch vertex:p normal:face.normal uv:q color:color];
        }
        [batch triangle:slot];
    }
}

static void SignalRect(LCMeshBatch *batch,SignalFace face,NSInteger slot,float x,float y,float w,float h,float depth) {
    simd_float2 points[] = {{x-w/2,y-h/2},{x+w/2,y-h/2},{x+w/2,y+h/2},{x-w/2,y+h/2}};
    SignalPlate(batch,face,slot,points,4,depth);
}

static void SignalDisc(LCMeshBatch *batch,SignalFace face,NSInteger slot,float x,float y,float radius,float depth,int count) {
    simd_float2 points[12];
    for (int i=0;i<count;++i) {
        float t = (float)i*2*M_PI/count;
        points[i] = (simd_float2){x+radius*cosf(t),y+radius*sinf(t)};
    }
    SignalPlate(batch,face,slot,points,count,depth);
}

static void SignalBody(LCMeshBatch *batch,SignalFace face,float w,float d,float h) {
    SignalRect(batch,face,41,0,0,w,h,d+.001f);
    SignalFace back = {face.center,-face.right,-face.normal,NSNotFound};
    SignalRect(batch,back,41,0,0,w,h,d+.001f);
    simd_float2 corners[] = {{-w/2,d},{w/2,d},{w/2,-d},{-w/2,-d}};
    for (int i=0;i<4;++i) {
        simd_float2 a = corners[(i+3)%4], b = corners[i];
        simd_float3 n = simd_normalize(face.right*(a.y-b.y)+face.normal*(b.x-a.x));
        simd_float3 pa = face.center+face.right*a.x+face.normal*a.y, pb = face.center+face.right*b.x+face.normal*b.y;
        simd_float3 y = {0,h/2,0};
        [batch vertex:pa-y normal:n uv:(simd_float2){a.x,-h/2} light:1];
        [batch vertex:pb-y normal:n uv:(simd_float2){b.x,-h/2} light:1];
        [batch vertex:pb+y normal:n uv:(simd_float2){b.x,h/2} light:1];
        [batch vertex:pa+y normal:n uv:(simd_float2){a.x,h/2} light:1];
        [batch quad:41];
    }
}

static void SignalHead(LCMeshBatch *batch,LCCityMap *city,NSDictionary *head,NSInteger stage,NSUInteger first) {
    simd_float2 p = LCJSONRenderPoint(head[@"point"]), travel = LCJSONRenderPoint(head[@"travel"]);
    simd_float3 base = LCAtHeight(p,[city bed:p]), center = base+(simd_float3){0,stage<0 ? 2.15f : 3.25f,0};
    simd_float3 normal = LCAtHeight(-travel,0);
    SignalFace face = {center+normal*.25f,{-travel.y,0,travel.x},normal,first};
    LCRenderMember(batch,base-(simd_float3){0,.12f,0},center,.065f,11,NO);
    LCRenderMember(batch,center,center+normal*.18f,.055f,11,NO);
    if (stage<0) {
        SignalBody(batch,face,.66f,.125f,.54f);
        SignalRect(batch,face,LCMeshHand,-.13f,-.02f,.13f,.15f,.134f);
        for (int i=0;i<4;++i) SignalRect(batch,face,LCMeshHand,i*.034f-.18f,.11f,.023f,.12f,.134f);
        SignalDisc(batch,face,LCMeshWalk,.13f,.13f,.04f,.134f,8);
        SignalRect(batch,face,LCMeshWalk,.13f,.02f,.06f,.13f,.134f);
        for (int side=-1;side<=1;side+=2) {
            float x = .13f+.07f*side;
            const simd_float2 points[] = {{.11f,-.03f},{x-.02f,-.15f},{x+.02f,-.15f},{.15f,-.03f}};
            SignalPlate(batch,face,LCMeshWalk,points,4,.134f);
        }
    } else {
        SignalBody(batch,face,.46f,.13f,1.14f);
        for (int i=0;i<3;++i) {
            float y = .34f-i*.34f;
            SignalDisc(batch,face,42+i,0,y,.135f,.146f,12);
            const simd_float2 visor[] = {{-.15f,.14f},{-.15f,.32f},{.15f,.32f},{.15f,.14f}};
            for (int j=0;j<4;++j) {
                simd_float3 v = face.center+face.right*visor[j].x+face.normal*visor[j].y+(simd_float3){0,y+.15f,0};
                [batch vertex:v normal:(simd_float3){0,1,0} uv:visor[j] light:1];
            }
            [batch quad:41];
        }
    }
}

// A bank has independent timing but no independent paint. The native
// path indexes five immutable materials. The compiled path indexes rows
// within a page instead. Both consume the same simulation phase.
static const uint32_t SignalColors[]={0xff2519,0xff9010,0x00ff79,0x36ff92};
enum { SignalUnlit=4, SignalOffPaint=0x343a3f };
typedef struct {
    LCSignalCycle cycle;
    NSInteger stage;
    NSUInteger page,first;
    int shown;
    uint8_t group[3];
} SignalBank;

static simd_float4 LinearPaint(uint32_t rgb) {
    simd_float4 result={0,0,0,1};
    for (int i=0;i<3;i++) {
        float c=((rgb>>(16-8*i))&255)/255.f;
        result[i]=c<=.04045f ? c/12.92f : powf((c+.055f)/1.055f,2.4f);
    }
    return result;
}

@implementation LCSignalRenderer {
    NSMutableData *_banks;
    NSMutableArray<MeshSurfacePalette *> *_pages;
    NSMutableArray<SCNGeometry *> *_geometry;
    SCNMaterial *_paint[SignalUnlit+1];
}
- (instancetype)initWithCity:(LCCityMap *)city parent:(SCNNode *)parent street:(NSArray<SCNMaterial *> *)street device:(id<MTLDevice>)device {
    if (!(self=[super init])) return nil;
    _banks=[NSMutableData data];
#ifdef LC_METAL_COOK
    // Export solid lens materials through the same cooker as the other paints.
    id<MTLLibrary> library=nil;
#else
    id<MTLLibrary> library=city.signals.count ? MeshSurfaceLibrary(device) : nil;
#endif
    if (library) _pages=[NSMutableArray array];
    else if (city.signals.count) {
        _geometry=[NSMutableArray array];
        for (int i=0;i<=SignalUnlit;i++) {
            _paint[i]=LCCityMaterial(i==SignalUnlit ? SignalOffPaint : SignalColors[i],YES);
            _paint[i].emission.contents=LCCityPaint(i==SignalUnlit ? 0 : SignalColors[i],1);
        }
    }
    NSHashTable *indices=MeshCreateIndexPool16();
    [city.signals enumerateObjectsUsingBlock:^(NSDictionary *junction, NSUInteger index, BOOL *stop) {
        NSMutableDictionary<NSNumber *,NSMutableArray *> *headsByStage=[NSMutableDictionary dictionary];
        for (NSDictionary *head in junction[@"heads"]) {
            NSNumber *key=head[@"stage"];
            if (!headsByStage[key]) headsByStage[key]=[NSMutableArray array];
            [headsByStage[key] addObject:head];
        }
#ifdef LC_METAL_COOK
        NSArray *stages=[headsByStage.allKeys sortedArrayUsingSelector:@selector(compare:)];
#else
        id<NSFastEnumeration> stages=headsByStage;
#endif
        for (NSNumber *key in stages) {
            NSInteger stage=key.integerValue;
            NSUInteger count=stage<0 ? 2 : 3;
            MeshSurfacePalette *page=self->_pages.lastObject;
            NSUInteger first=page ? [page reserveRows:count] : NSNotFound;
            if (library && first==NSNotFound) {
                page=[[MeshSurfacePalette alloc] initWithLibrary:library];
                [self->_pages addObject:page];
                first=[page reserveRows:count];
            }
            LCMeshBatch *batch=[LCMeshBatch new];
            for (NSDictionary *head in headsByStage[key]) SignalHead(batch,city,head,stage,first);
            NSUInteger start=stage<0 ? LCMeshHand : 42;
            LCMaterialSlots *palette=[[LCMaterialSlots alloc] initWithCount:street.count resolve:^SCNMaterial *(NSArray *unused,NSUInteger i) {
                if (i<start || i>=start+count) return street[i];
                return page ? page.material : self->_paint[SignalUnlit];
            }];
            LCMesh *mesh=batch.mesh;
            if (!mesh) continue;
            SCNNode *node=LCSceneMeshNodeWithIndexPool(mesh,palette,indices);
#ifdef LC_METAL_COOK
            node.name=@"CityMap:signal";
            NSNumber *keyValue=@(((uint64_t)index<<8)|(uint8_t)(stage+1));
            objc_setAssociatedObject(node,&SignalBankKey,keyValue,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
#endif
            SignalBank bank={.cycle=[city signalCycle:index],.stage=stage,.shown=-1,
                             .page=page ? self->_pages.count-1 : NSNotFound,.first=first};
            if (!page) {
                // LCMeshBatch coalesces each material slot into one group.
                // Store its actual element ordinal, independent of slot order.
                for (NSUInteger j=0;j<mesh.groups.count;j++) {
                    NSUInteger slot=mesh.groups[j].slot;
                    if (slot>=start && slot<start+count) bank.group[slot-start]=(uint8_t)j;
                }
                [self->_geometry addObject:node.geometry];
            }
            [self->_banks appendBytes:&bank length:sizeof(bank)];
            [parent addChildNode:node];
        }
    }];
    [self update:0];
    return self;
}

- (void)setFogStart:(float)start end:(float)end exponent:(float)exponent {
    for (MeshSurfacePalette *page in _pages) [page setFogStart:start end:end exponent:exponent];
}

- (void)update:(float)time {
    SignalBank *banks=_banks.mutableBytes;
    for (NSUInteger i=0;i<_banks.length/sizeof(SignalBank);i++) {
        SignalBank *bank=&banks[i];
        LCSignalAspect aspect=LCSignalAspectAt(bank->cycle,bank->stage,time);
        if (bank->shown==aspect) continue;
        bank->shown=(int)aspect;
        NSUInteger count=bank->stage<0 ? 2 : 3;
        MeshSurfaceRecord rows[3];
        for (NSUInteger j=0;j<count;j++) {
            LCSignalAspect lens=bank->stage<0 && j==1 ? LCSignalWalk : (LCSignalAspect)j;
            BOOL on=aspect==lens;
            if (_pages) {
                uint32_t base=on ? SignalColors[lens] : SignalOffPaint;
                rows[j]=(MeshSurfaceRecord){LinearPaint(base),LinearPaint(on ? base : 0)};
            } else {
                SCNMaterial *material=_paint[on ? lens : SignalUnlit];
                [_geometry[i] replaceMaterialAtIndex:bank->group[j] withMaterial:material];
            }
        }
        if (_pages) [_pages[bank->page] setRows:rows range:NSMakeRange(bank->first,count)];
    }
}

#ifdef LC_METAL_COOK
- (NSArray<SCNMaterial *> *)prepareForMetalCook {
    const SignalBank *banks=_banks.bytes;
    for (NSUInteger i=0;i<_geometry.count;i++) {
        const SignalBank *bank=banks+i;
        NSUInteger count=bank->stage<0 ? 2 : 3;
        for (NSUInteger j=0;j<count;j++) {
            LCSignalAspect lens=bank->stage<0 && j==1 ? LCSignalWalk : (LCSignalAspect)j;
            [_geometry[i] replaceMaterialAtIndex:bank->group[j] withMaterial:_paint[lens]];
        }
    }
    _banks=nil;
    _geometry=nil;
    return _paint[SignalUnlit] ? @[_paint[0],_paint[1],_paint[2],_paint[3],_paint[SignalUnlit]] : @[];
}
#endif
@end

#ifdef LC_METAL_COOK
BOOL LCMetalCookSignalBank(SCNNode *node, uint32_t *junction, int8_t *stage) {
    if (!node) return NO;
    NSNumber *value=objc_getAssociatedObject(node,&SignalBankKey);
    if (!value) return NO;
    uint64_t bits=value.unsignedLongLongValue;
    if ((bits>>8)>UINT32_MAX)
        [NSException raise:@"CityPack" format:@"Signal junction index is oversized"];
    *junction=(uint32_t)(bits>>8);
    *stage=(int8_t)(bits&255)-1;
    return YES;
}
#endif
