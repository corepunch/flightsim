#import "CityMetal.h"
#import "../native/CityPresentation.h"
#import "CityMotion.h"

enum { PanSide=32, PanRowBytes=PanSide*sizeof(simd_float4) };
static const float PanCell=8,PanMargin=1.1f,PanClearance=1.3f;

NSData *LCBuildFloorPanGrid(NSData *poses) {
    NSMutableData *data=[NSMutableData dataWithLength:(PanSide*PanSide/4)*sizeof(simd_float4)];
    const LCShadePan *pan=poses.bytes;
    for (NSUInteger i=0;i<poses.length/sizeof(*pan);++i,++pan) {
        simd_float4x4 pose=pan->pose;
        simd_float4 center=simd_mul(pose,(simd_float4){pan->center.x,pan->center.y,pan->center.z,1});
        simd_float2 reach=pan->extent+PanMargin;
        simd_float4 radius=simd_abs(pose.columns[0])*reach.x+simd_abs(pose.columns[2])*reach.y+
                           simd_abs(pose.columns[1])*PanClearance;
        simd_float2 low=(center-radius).xz/PanCell,high=(center+radius).xz/PanCell;
        int firstX=(int)floorf(low.x),lastX=(int)floorf(high.x);
        int firstZ=(int)floorf(low.y),lastZ=(int)floorf(high.y);
        simd_float4x4 local=simd_inverse(pose);
        local.columns[3]-=(simd_float4){pan->center.x,pan->center.y,pan->center.z,0};
        local.columns[0].w=pan->extent.x;
        local.columns[2].w=pan->extent.y;
        for (int z=firstZ;z<=lastZ;++z) {
            for (int x=firstX;x<=lastX;++x) {
                unsigned bucket=(z&(PanSide-1))*PanSide+(x&(PanSide-1));
                float *heads=data.mutableBytes;
                local.columns[1].w=heads[bucket];
                heads[bucket]=data.length/sizeof(simd_float4);
                [data appendBytes:&local length:sizeof(local)];
            }
        }
    }
    data.length=(data.length+PanRowBytes-1)/PanRowBytes*PanRowBytes;
    return data;
}

id<MTLTexture> LCNewFloorPanTexture(id<MTLDevice> device,NSData *grid) {
    NSUInteger height=grid.length/PanRowBytes;
    MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float
                                                                                      width:PanSide height:height mipmapped:NO];
    descriptor.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[device newTextureWithDescriptor:descriptor];
    [texture replaceRegion:MTLRegionMake2D(0,0,PanSide,height) mipmapLevel:0 withBytes:grid.bytes bytesPerRow:PanRowBytes];
    return texture;
}

@implementation LCMetalFloorPans {
    id<MTLDevice> _device;
    id<MTLTexture> _texture;
    NSData *_poses,*_grid;
    BOOL _dirty;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device {
    if (!(self=[super init])) return nil;
    _device=device;
    return self;
}

- (void)update:(NSData *)poses {
    if ([_poses isEqualToData:poses]) return;
    _poses=[poses copy];
    NSData *grid=LCBuildFloorPanGrid(poses);
    if ([_grid isEqualToData:grid]) return;
    _grid=grid;
    _dirty=YES;
}

- (id<MTLTexture>)textureForCommandBuffer:(id<MTLCommandBuffer>)commands {
    if (!commands.retainedReferences)
        [NSException raise:@"CityFloorPans" format:@"Floor pans require retained Metal commands"];
    if (_dirty || !_texture) {
        if (!_grid) _grid=LCBuildFloorPanGrid(nil);
        _texture=LCNewFloorPanTexture(_device,_grid);
        if (!_texture) [NSException raise:@"CityFloorPans" format:@"Cannot allocate floor pan texture"];
        _texture.label=@"City vehicle floor pans";
        _dirty=NO;
    }
    // At most one immutable texture per drawable in flight. Successive
    // commands can share a texture until a changed grid is needed.
    return _texture;
}
@end
