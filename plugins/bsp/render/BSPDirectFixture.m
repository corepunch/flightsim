#import "BSPDirectFixture.h"
#import "BSPFormat.h"
#import <CommonCrypto/CommonDigest.h>
#import <math.h>

static BOOL Number(id value, double min, double max, double *out) {
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID()) return NO;
    double v=[value doubleValue];
    if (!isfinite(v) || v<min || v>max) return NO;
    *out=v;
    return YES;
}
static BOOL Integer(id value, NSUInteger maximum, NSUInteger *out) {
    double v;
    if (!Number(value,0,maximum,&v) || floor(v)!=v) return NO;
    *out=(NSUInteger)v;
    return YES;
}
static BOOL Vector(id value, simd_float3 *out) {
    if (![value isKindOfClass:NSArray.class] || [value count]!=3) return NO;
    double a[3];
    for (NSUInteger i=0;i<3;i++) if (!Number(value[i],-100000,100000,&a[i])) return NO;
    *out=(simd_float3){a[0],a[1],a[2]};
    return YES;
}
static NSString *Digest(NSData *file) {
    if (file.length>UINT32_MAX) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(file.bytes,(CC_LONG)file.length,hash);
    NSMutableString *s=[NSMutableString stringWithCapacity:2*sizeof hash];
    for (NSUInteger i=0;i<sizeof hash;i++) [s appendFormat:@"%02x",hash[i]];
    return s;
}

@implementation BSPDirectFixture {
    NSMapTable<SCNNode *,SCNMaterialProperty *> *_receivers;
}
- (instancetype)initWithBSP:(NSData *)file document:(NSData *)document {
    if (!(self=[super init])) return nil;
    if (!document.length || document.length>1024*1024 || file.length<8+17*sizeof(Lump)) return nil;
    const uint8_t *base=file.bytes;
    int32_t version; memcpy(&version,base+4,4);
    if (memcmp(base,"IBSP",4) || version!=46) return nil;
    const Lump *l=(const Lump *)(base+8);
    if (!BSPRange(l[14].offset,l[14].length,file.length) || l[14].length%(128*128*3) ||
        !BSPRange(l[13].offset,l[13].length,file.length) || l[13].length%104) return nil;
    id doc=[NSJSONSerialization JSONObjectWithData:document options:0 error:NULL];
    if (![doc isKindOfClass:NSDictionary.class] || ![doc[@"format"] isEqual:@"q3-baked-direct-v1"] ||
        ![doc[@"bspSHA256"] isEqual:Digest(file)]) return nil;
    NSDictionary *fixture=doc[@"fixture"];
    if (![fixture isKindOfClass:NSDictionary.class]) return nil;
    WorldDirectFixture source;
    double cone,range;
    if (!Vector(fixture[@"origin"],&source.origin) || !Vector(fixture[@"target"],&source.target) ||
        !Number(fixture[@"coneDegrees"],1,160,&cone) || !Number(fixture[@"rangeMetres"],.1,1000,&range) ||
        simd_distance(source.origin,source.target)<.01f ||
        simd_distance(source.origin,source.target)>range+.5) return nil;
    source.coneDegrees=cone;
    source.rangeMetres=range;
    _source=source;

    NSUInteger faceCount=l[13].length/104, tileCount=l[14].length/(128*128*3);
    NSArray *faces=doc[@"faces"],*tiles=doc[@"lightmaps"];
    if (![faces isKindOfClass:NSArray.class] || !faces.count || faces.count>faceCount ||
        ![tiles isKindOfClass:NSArray.class] || !tiles.count || tiles.count>tileCount) return nil;
    NSMutableSet *faceSet=[NSMutableSet set];
    for (id value in faces) {
        NSUInteger idn;
        if (!faceCount || !Integer(value,faceCount-1,&idn) || [faceSet containsObject:@(idn)]) return nil;
        [faceSet addObject:@(idn)];
    }
    NSMutableDictionary *texels=[NSMutableDictionary dictionary];
    const uint8_t *atlas=base+l[14].offset;
    for (id item in tiles) {
        if (![item isKindOfClass:NSDictionary.class]) return nil;
        NSUInteger page;
        NSArray *rows=item[@"texels"];
        if (!tileCount || !Integer(item[@"index"],tileCount-1,&page) || texels[@(page)] ||
            ![rows isKindOfClass:NSArray.class] || !rows.count || rows.count>128*128) return nil;
        NSMutableIndexSet *seen=[NSMutableIndexSet indexSet];
        NSMutableArray *validated=[NSMutableArray arrayWithCapacity:rows.count];
        for (id row in rows) {
            if (![row isKindOfClass:NSArray.class] || [row count]!=5) return nil;
            NSUInteger u,v,r,g,b;
            if (!Integer(row[0],127,&u) || !Integer(row[1],127,&v) || !Integer(row[2],255,&r) ||
                !Integer(row[3],255,&g) || !Integer(row[4],255,&b) || !(r||g||b)) return nil;
            NSUInteger uv=v*128+u, offset=(page*128*128+uv)*3;
            if ([seen containsIndex:uv] || r>atlas[offset] || g>atlas[offset+1] || b>atlas[offset+2]) return nil;
            [seen addIndex:uv];
            [validated addObject:@[@(u),@(v),@(r),@(g),@(b)]];
        }
        texels[@(page)]=validated.copy;
    }
    _faces=faceSet.copy;
    _texels=texels.copy;
    _receivers=[NSMapTable weakToStrongObjectsMapTable];
    return self;
}
- (void)registerReceiver:(SCNNode *)node irradiance:(SCNMaterialProperty *)irradiance {
    if (node && irradiance) [_receivers setObject:irradiance forKey:node];
}
- (NSArray<SCNNode *> *)receivers { return _receivers.keyEnumerator.allObjects; }
- (SCNMaterialProperty *)irradianceForReceiver:(SCNNode *)node { return [_receivers objectForKey:node]; }
@end
