#pragma once
#import "BSPFormat.h"
#import "BSPWorld.h"

// A page owns chart placement and a one-luxel bilinear gutter. Coordinates stay
// in pixels until the last face is packed and the page's actual height is known.
@interface BSPLightmapPage : NSObject
@property(nonatomic,readonly) int height;
- (BOOL)placeRGB:(const uint8_t *)rgb width:(int)width height:(int)height origin:(simd_float2 *)origin;
- (CGImageRef)newImage CF_RETURNS_RETAINED;
- (CGImageRef)newImageWithColorSpace:(CGColorSpaceRef)space CF_RETURNS_RETAINED;
@end

typedef struct { simd_float3 position,normal; simd_float2 diffuse,light,detail; simd_float4 color; } BSPVertex;

// MARK: - Quake III quadratic patch span

// A patchDef2 grid stores overlapping 3x3 spans. BSP worlds and vertex-lit
// equipment share winding, subdivision, normal and texture interpolation.
enum {
    BSPQ3Steps=8,
    BSPQ3VertexCount=(BSPQ3Steps+1)*(BSPQ3Steps+1),
    BSPQ3IndexCount=BSPQ3Steps*BSPQ3Steps*6
};
static inline BSPVertex BSPQ3Blend(BSPVertex a,BSPVertex b,BSPVertex c,float t) {
    float x=(1-t)*(1-t),y=2*t*(1-t),z=t*t;
    return (BSPVertex){a.position*x+b.position*y+c.position*z,a.normal*x+b.normal*y+c.normal*z,
        a.diffuse*x+b.diffuse*y+c.diffuse*z,a.light*x+b.light*y+c.light*z,0,
        a.color*x+b.color*y+c.color*z};
}

static inline void BSPQ3Patch(const BSPVertex control[3][3], uint32_t first,
                              BSPVertex *grid, uint32_t *indices) {
    for (int v=0;v<=BSPQ3Steps;v++) for (int u=0;u<=BSPQ3Steps;u++) {
        BSPVertex rows[3];
        for (int j=0;j<3;j++)
            rows[j]=BSPQ3Blend(control[j][0],control[j][1],control[j][2],(float)u/BSPQ3Steps);
        BSPVertex out=BSPQ3Blend(rows[0],rows[1],rows[2],(float)v/BSPQ3Steps);
        if (simd_length_squared(out.normal)>0) out.normal=simd_normalize(out.normal);
        *grid++=out;
    }
    for (int v=0;v<BSPQ3Steps;v++) for (int u=0;u<BSPQ3Steps;u++) {
        uint32_t a=first+v*(BSPQ3Steps+1)+u,b=a+1,c=a+BSPQ3Steps+1,d=c+1;
        *indices++=a; *indices++=c; *indices++=b;
        *indices++=b; *indices++=c; *indices++=d;
    }
}

// MARK: - Surface batches

@interface BSPDrawBatch : NSObject
@property(nonatomic) SCNMaterial *material;
@property(nonatomic) NSString *name;
@property(nonatomic) NSMutableData *vertices,*indices;
@property(nonatomic) NSMutableIndexSet *clusters;
@property(nonatomic) BOOL alwaysVisible, vertexColors;
@property(nonatomic) NSUInteger page;
- (SCNNode *)nodeWithImage:(CGImageRef)image authoredUVs:(BOOL)authored;
@end

// BSPX MATERIALVERTS v1. The Quake II face still owns its lighting projection.
typedef struct { uint32_t first,count; } BSPDrawRange;
typedef struct { float xyz[3],diffuse[2],detail[2]; } BSPMaterialVertex;
@interface BSPMaterialCharts : NSObject
@property(nonatomic,readonly) const BSPDrawRange *ranges;
@property(nonatomic,readonly) const BSPMaterialVertex *vertices;
- (instancetype)initWithFile:(NSData *)file lump:(Lump)lump faces:(int)faces;
@end

// Restore Quake II's original RGB byte layout from the BSPX LIGHTJPEG pages.
NSData *BSPDecodeLightmapJPEG(NSData *file, Lump lump);

// Load the static world model in a Quake III IBSP v46 file.
SCNNode *BSPQuake3World(NSData *file, float scale, BSPTextureMaterial resolve, BSPVisibility **visibility);
@interface BSPQuake3Visibility : BSPVisibility
- (instancetype)initWithFile:(NSData *)file;
@end
