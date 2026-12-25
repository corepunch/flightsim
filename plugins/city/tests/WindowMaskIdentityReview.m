#import "Review.h"

// QA witness only: make one native readback for each real authored property.
// The shipping cache neither hashes nor reads back textures or GPU content.
static NSData *ReadMask(id<MTLCommandQueue> q,id<MTLTexture> tex,id<MTLBuffer> staging) {
    ReviewRequire(tex.device==q.device && tex.pixelFormat==MTLPixelFormatRGBA8Unorm && tex.width==128 && tex.height==128 &&
          tex.textureType==MTLTextureType2D && tex.mipmapLevelCount==1,@"lossless data texture contract changed");
    id<MTLCommandBuffer> cb=q.commandBuffer;id<MTLBlitCommandEncoder> blit=cb.blitCommandEncoder;
    [blit copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(128,128,1)
                toBuffer:staging destinationOffset:0 destinationBytesPerRow:512 destinationBytesPerImage:65536];
    [blit endEncoding];[cb commit];[cb waitUntilCompleted];
    ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription?:@"readback failed");
    return [NSData dataWithBytes:staging.contents length:65536];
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
    LCCityMap *city=(id)ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]).city;
    NSArray *mats=ReviewPalette(city);NSMutableDictionary *byPixel=NSMutableDictionary.new;
    NSHashTable *textures=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];NSUInteger total=0;
    NSArray *fits=LCFittedFacades(),*bays=LCArchitectureCatalog()[@"bays"];
    for(NSUInteger i=0;i<fits.count;i++)@autoreleasepool{CheckOne(mats[LCMeshFittedFacadeStart+i],nil,fits[i],byPixel,textures,q,buf,interned,&total);}
    for(NSUInteger i=0;i<bays.count;i++)@autoreleasepool{
        LCPhotoRecord *record=[[LCPhotoRecord alloc] initWithEntry:bays[i] directory:LCBuildingTextureDirectory().path];
        CheckOne(mats[LCMeshBayStart()+i],record,nil,byPixel,textures,q,buf,interned,&total);
    }
    for(LCPhotoSource *source in LCPhotoElevationCatalog())@autoreleasepool{CheckOne(mats[source.slot],source.record,nil,byPixel,textures,q,buf,interned,&total);}
    NSUInteger bytes=0;for(id<MTLTexture> t in textures)bytes+=t.allocatedSize;
    ReviewRequire(total>=60 && byPixel.count<total,@"stock photos no longer exercise aliases");
    ReviewRequire(textures.count==(interned?byPixel.count:total),@"unexpected texture ownership count");
    printf("MASKS properties=%lu uniquePixelImages=%lu nativeTextures=%lu uniqueAllocatedBytes=%lu allNativePixelBytesMatch=1\n",(unsigned long)total,(unsigned long)byPixel.count,(unsigned long)textures.count,(unsigned long)bytes);
    return 0;
}}
