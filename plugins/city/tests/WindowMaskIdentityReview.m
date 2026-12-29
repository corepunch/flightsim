#import "Review.h"

// QA witness only: make one native readback for each real authored property.
// The shipping cache neither hashes nor reads back textures or GPU content.
static NSData *ReadMask(id<MTLCommandQueue> q,id<MTLTexture> tex,id<MTLBuffer> staging) {
    BOOL compact=tex.pixelFormat==MTLPixelFormatRG8Unorm;
    ReviewRequire(tex.device==q.device && (compact || tex.pixelFormat==MTLPixelFormatRGBA8Unorm) &&
          tex.width==128 && tex.height==128 && tex.textureType==MTLTextureType2D &&
          tex.mipmapLevelCount==1,@"lossless data texture contract changed");
    NSUInteger rowBytes=compact?256:512,bytes=rowBytes*128;
    id<MTLCommandBuffer> cb=q.commandBuffer;id<MTLBlitCommandEncoder> blit=cb.blitCommandEncoder;
    [blit copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(128,128,1)
                toBuffer:staging destinationOffset:0 destinationBytesPerRow:rowBytes destinationBytesPerImage:bytes];
    [blit endEncoding];[cb commit];[cb waitUntilCompleted];
    ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription?:@"readback failed");
    if(!compact)return [NSData dataWithBytes:staging.contents length:bytes];
    NSMutableData *expanded=[NSMutableData dataWithLength:65536];
    const uint8_t *rg=staging.contents;
    uint8_t *rgba=expanded.mutableBytes;
    for(NSUInteger i=0;i<128*128;i++){
        uint8_t u=rg[2*i],v=rg[2*i+1];
        rgba[4*i]=u;rgba[4*i+1]=v;rgba[4*i+2]=rgba[4*i+3]=(u || v)?255:0;
    }
    return expanded;
}
static NSData *OriginalRaster(LCPhotoRecord *record,NSDictionary *fit){
    // Frozen independent legacy reference. Reconstruct physical bytes only in QA.
    NSMutableData *marks=[NSMutableData data];
    if(fit){int columns=[fit[@"columns"] intValue],rows=[fit[@"rows"] intValue];
        float left=[fit[@"left"] floatValue],head=[fit[@"head"] floatValue],sill=[fit[@"sill"] floatValue];
        for(int r=0;r<rows;r++)for(int c=0;c<columns;c++){
            LCFeatureMark m={.kind=LCFeatureWindow,.u0=(c+left)/columns,.u1=(c+1-left)/columns,.v0=1-(r+sill)/rows,.v1=1-(r+head)/rows};
            [marks appendBytes:&m length:sizeof(m)];
        }
    }else for(int i=0;i<record.featureCount;i++){LCFeatureMark m=[record featureAtIndex:i];if(m.kind==LCFeatureWindow)[marks appendBytes:&m length:sizeof(m)];}
    if(!marks.length)return nil;
    NSMutableData *dst=[NSMutableData dataWithLength:65536];uint8_t *px=dst.mutableBytes;
    for(NSUInteger i=0;i<marks.length/sizeof(LCFeatureMark);i++){
        LCFeatureMark m=((const LCFeatureMark *)marks.bytes)[i];
        float l=m.u0,r=m.u1,t=1-m.v1,b=1-m.v0,du=.065f*(r-l),dv=.065f*(b-t);
        uint8_t u=(uint8_t)roundf(simd_clamp((l+r)*.5f,0,1)*255),v=(uint8_t)roundf(simd_clamp((t+b)*.5f,0,1)*255);
        for(int y=MAX(0,(int)ceilf((t+dv)*128));y<MIN(128,(int)floorf((b-dv)*128));y++)
          for(int x=MAX(0,(int)ceilf((l+du)*128));x<MIN(128,(int)floorf((r-du)*128));x++){
             uint8_t *p=px+4*(y*128+x);p[0]=u;p[1]=v;p[2]=p[3]=255;
          }
    }return dst;
}
static void CheckEdgeCases(id<MTLCommandQueue> q,id<MTLBuffer> staging) {
    LCNightWindowMasks *masks=[[LCNightWindowMasks alloc] initWithDevice:q.device];
    NSDictionary *zero=@{@"u0":@(-.25),@"u1":@.25,@"v0":@.75,@"v1":@1.25,@"depth":@1};
    NSDictionary *one=@{@"u0":@(-.2421875),@"u1":@.25,@"v0":@.75,@"v1":@1.25,@"depth":@1};
    NSDictionary *empty=@{@"u0":@0,@"u1":@.001,@"v0":@.999,@"v1":@1,@"depth":@1};
    NSDictionary *overlap=@{@"u0":@.0625,@"u1":@.5,@"v0":@.5,@"v1":@.9375,@"depth":@1};
    __weak id retired;
    @autoreleasepool {
        SCNMaterialProperty *probe=[masks propertyForRecord:nil fittedGrid:@{@"columns":@2,@"rows":@1,@"left":@.1,@"head":@.2,@"sill":@.8}];
        retired=probe.contents;
        ReviewRequire(retired!=nil,@"missing sample mask");
    }
    [SCNTransaction flush];
    ReviewRequire(retired==nil,@"unused masks must not remain resident in the recipe index");
    for(NSArray *features in @[@[zero,overlap],@[one,overlap],@[empty],@[]]){
        LCPhotoRecord *record=[[LCPhotoRecord alloc] initWithEntry:@{@"file":@"test.jpg",@"features":features} directory:@"/"];
        id<MTLTexture> tex=[masks propertyForRecord:record fittedGrid:nil].contents;
        if(!features.count){
            ReviewRequire(tex==nil,@"unexpected mask with no window");
            continue;
        }
        MTLPixelFormat format=features.firstObject==zero?MTLPixelFormatRGBA8Unorm:MTLPixelFormatRG8Unorm;
        ReviewRequire(tex.pixelFormat==format,@"edge-case mask format changed");
        NSData *bytes=ReadMask(q,tex,staging);
        ReviewRequire([bytes isEqual:OriginalRaster(record,nil)],@"edge-case mask pixels changed");
        const uint8_t *first=bytes.bytes;
        uint8_t expectedU=features.firstObject==one?1:0;
        uint8_t expectedCoverage=features.firstObject==empty?0:255;
        ReviewRequire(first[0]==expectedU && first[1]==0 && first[2]==expectedCoverage,@"edge-case fixture did not exercise the sentinel");
        ReviewRequire([masks propertyForRecord:record fittedGrid:nil].contents==tex,@"edge-case texture was not reused");
    }
}
static void CheckUnlit(id<MTLDevice> device) {
    LCNightWindowMasks *masks=[[LCNightWindowMasks alloc] initWithDevice:device illuminated:NO];
    LCPhotoRecord *window=[[LCPhotoRecord alloc] initWithEntry:@{@"file":@"window.jpg",
        @"features":@[@{@"kind":@"window",@"depth":@1,@"u0":@.1,@"u1":@.3,@"v0":@.2,@"v1":@.8}]} directory:@"/"];
    LCPhotoRecord *balcony=[[LCPhotoRecord alloc] initWithEntry:@{@"file":@"balcony.jpg",
        @"features":@[@{@"kind":@"balcony",@"depth":@1,@"u0":@.1,@"u1":@.3,@"v0":@.2,@"v1":@.8}]} directory:@"/"];
    ReviewRequire(window.featureCount==1 && balcony.featureCount==1,@"invalid mask fixtures");
    id<MTLTexture> fromRecord=[masks propertyForRecord:window fittedGrid:nil].contents;
    id<MTLTexture> fromGrid=[masks propertyForRecord:nil fittedGrid:@{@"columns":@3,@"rows":@2}].contents;
    ReviewRequire(fromRecord && fromRecord==fromGrid, @"unlit window texture was not reused");
    ReviewRequire(fromRecord.width==1 && fromRecord.height==1 &&
                  fromRecord.pixelFormat==MTLPixelFormatRG8Unorm &&
                  fromRecord.storageMode==MTLStorageModeShared,
                  @"unlit window texture contract changed");
    uint8_t bytes[2]={255,255};
    [fromRecord getBytes:bytes bytesPerRow:2 fromRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0];
    ReviewRequire(bytes[0]==0 && bytes[1]==0, @"unlit window texture is not zero");
    ReviewRequire([masks propertyForRecord:balcony fittedGrid:nil]==nil &&
                  [masks propertyForRecord:nil fittedGrid:@{@"columns":@0,@"rows":@2}]==nil &&
                  [masks propertyForRecord:nil fittedGrid:nil]==nil,
                  @"unlit mask was applied without a window");
}
static void CheckOne(SCNMaterial *m,LCPhotoRecord *record,NSDictionary *fit,NSMutableDictionary *byPixel,
                     NSHashTable *textures,id<MTLCommandQueue> q,id<MTLBuffer> staging,BOOL interned,NSUInteger *total){
    NSData *expected=OriginalRaster(record,fit);if(!expected)return;
    SCNMaterialProperty *p=[m valueForKey:@"windowMask"];ReviewRequire(p!=nil,@"authored coverage missing");
    id<MTLTexture> t=p.contents;NSData *bytes=ReadMask(q,t,staging);
    ReviewRequire([bytes isEqual:expected],[NSString stringWithFormat:@"window mask byte mismatch: %@",m.name]);
    if(interned && byPixel[expected])ReviewRequire(byPixel[expected]==t,@"stock identical-byte masks not shared");
    byPixel[expected]=t;[textures addObject:t];++*total;
}
int main(int argc,char **argv){@autoreleasepool{
    ReviewRequire(argc==3,@"map, expected interned [0 or 1]");
    BOOL interned=atoi(argv[2])!=0;
    id<MTLDevice> d=MTLCreateSystemDefaultDevice();ReviewRequire(d!=nil,@"native device");id<MTLCommandQueue> q=d.newCommandQueue;
    id<MTLBuffer> buf=[d newBufferWithLength:65536 options:MTLResourceStorageModeShared];
    CheckEdgeCases(q,buf);
    CheckUnlit(d);
    LCCityMap *city=(id)ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]).city;
    NSArray *mats=ReviewPalette(city);NSMutableDictionary *byPixel=NSMutableDictionary.new;
    NSHashTable *textures=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];NSUInteger total=0;
    NSArray *fits=LCFittedFacades(),*bays=LCArchitectureCatalog()[@"bays"];
    for(NSUInteger i=0;i<fits.count;i++)@autoreleasepool{CheckOne(mats[LCMeshFittedFacadeStart+i],nil,fits[i],byPixel,textures,q,buf,interned,&total);}
    for(NSUInteger i=0;i<bays.count;i++)@autoreleasepool{
        LCPhotoRecord *record=[[LCPhotoRecord alloc] initWithEntry:bays[i] directory:LCBuildingTextureDirectory().path];
        CheckOne(mats[LCMeshBayStart()+i],record,nil,byPixel,textures,q,buf,interned,&total);
    }
    LCPhotoSource *sample=LCPhotoElevationCatalog().firstObject;
    __weak SCNMaterial *retired;
    @autoreleasepool {
        SCNMaterial *crop=sample.masonryMaterial;
        retired=crop;
        ReviewRequire(crop && crop==sample.masonryMaterial,@"a live crop must be shared");
    }
    [SCNTransaction flush];
    ReviewRequire(!retired && sample.masonryMaterial,@"an unused crop must retire and reload");
    for(LCPhotoSource *source in LCPhotoElevationCatalog())@autoreleasepool{CheckOne(mats[source.slot],source.record,nil,byPixel,textures,q,buf,interned,&total);}
    NSUInteger bytes=0,compact=0;
    for(id<MTLTexture> t in textures){
        bytes+=t.allocatedSize;
        compact+=t.pixelFormat==MTLPixelFormatRG8Unorm;
    }
    MTLTextureDescriptor *legacy=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:128 height:128 mipmapped:NO];
    legacy.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> legacyTexture=[d newTextureWithDescriptor:legacy];
    ReviewRequire(legacyTexture!=nil,@"baseline texture allocation failed");
    NSUInteger legacyBytes=legacyTexture.allocatedSize*textures.count;
    ReviewRequire(compact==textures.count && bytes<legacyBytes,@"stock masks did not use smaller native allocations");
    ReviewRequire(total>=60 && byPixel.count<total,@"stock photos no longer exercise aliases");
    ReviewRequire(textures.count==(interned?byPixel.count:total),@"unexpected texture ownership count");
    printf("MASKS properties=%lu uniquePixelImages=%lu nativeTextures=%lu compactTextures=%lu uniqueAllocatedBytes=%lu equivalentRGBA8AllocatedBytes=%lu allNativePixelBytesMatch=1\n",(unsigned long)total,(unsigned long)byPixel.count,(unsigned long)textures.count,(unsigned long)compact,(unsigned long)bytes,(unsigned long)legacyBytes);
    return 0;
}}
