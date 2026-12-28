#import <Cocoa/Cocoa.h>
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#import "plugins/mesh/MeshPickableAttributes.h"

// Probe the authored walkway modifier with the same float vs packed input.
// Use a high-contrast transfer around one half ULP, away from mesh seams.
static SCNGeometry *Surface(id<MTLDevice> device, float value, BOOL packed) {
    const float v[][8] = {
        {-1,-1,0, 0,0,1, 0,0}, {1,-1,0, 0,0,1, 1,0},
        {1,1,0, 0,0,1, 1,1}, {-1,1,0, 0,0,1, 0,1}
    };
    float light[4][4];
    for (int i=0;i<4;i++) {
        light[i][0]=1;light[i][1]=.5f;light[i][2]=.75f;light[i][3]=value;
    }
    const uint16_t ids[]={0,1,2,0,2,3};
    NSData *vertices=[NSData dataWithBytes:v length:sizeof(v)], *colors=[NSData dataWithBytes:light length:sizeof(light)];
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:ids length:sizeof(ids)]
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2 bytesPerIndex:2];
    if (packed) return MeshTerrainGeometry(vertices,colors,@[e],device);
    NSArray *keys=@[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,
                    SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor];
    NSMutableArray *sources=[NSMutableArray array];
    for(int i=0;i<4;i++) {
        SCNGeometrySource *s=[SCNGeometrySource geometrySourceWithData:i==3 ? colors : vertices semantic:keys[i]
            vectorCount:4 floatComponents:YES componentsPerVector:i==3 ? 4 : i==2 ? 2 : 3
            bytesPerComponent:4 dataOffset:i==3 ? 0 : 12*i dataStride:i==3 ? 16 : 32];
        [sources addObject:s];
    }
    return [SCNGeometry geometryWithSources:sources elements:@[e]];
}
static int Read(SCNRenderer *r,SCNNode *n,SCNMaterial *m,float coordinate,BOOL packed) {
    SCNGeometry *g=Surface(r.device,coordinate,packed);
    if (!g) return -1;
    g.materials=@[m];n.geometry=g;
    if (![r prepareObject:r.scene shouldAbortBlock:nil]) return -2;
    NSImage *im=[r snapshotAtTime:0 withSize:NSMakeSize(64,64) antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];
    NSColor *c=[[bmp colorAtX:bmp.pixelsWide/2 y:bmp.pixelsHigh/2] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    printf("PROBE %d %.10g %.10g %d %d %d\n",packed,coordinate,(float)(__fp16)coordinate,(int)lrint(255*c.redComponent),
           (int)lrint(255*c.greenComponent),(int)lrint(255*c.blueComponent));
    if(!c||c.greenComponent<.2||c.blueComponent<.6)return -3;
    return (int)lrint(255*c.redComponent);
}
int main(void) { @autoreleasepool {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) return 1;
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    r.scene=[SCNScene scene];
    r.scene.background.contents=NSColor.blackColor;
    SCNNode *cam=SCNNode.node;
    cam.camera=SCNCamera.camera;
    cam.camera.usesOrthographicProjection=YES;cam.camera.orthographicScale=1.5;
    cam.position=SCNVector3Make(0,0,5);
    [r.scene.rootNode addChildNode:cam];r.pointOfView=cam;
    SCNNode *panel=SCNNode.node;[r.scene.rootNode addChildNode:panel];
    SCNMaterial *m=SCNMaterial.material;
    m.lightingModelName=SCNLightingModelLambert;
    m.diffuse.contents=NSColor.whiteColor;m.doubleSided=YES;
    m.shaderModifiers=@{
        SCNShaderModifierEntryPointGeometry:
            @"#pragma varyings\nfloat lawnDepth;\nfloat vergeDepth;\nfloat course;\n#pragma body\n"
             "out.lawnDepth = _geometry.color.g;\nout.vergeDepth = _geometry.color.b;\n"
             "out.course = _geometry.color.a;\n_geometry.color = float4(_geometry.color.rrr,1.0);\n",
        SCNShaderModifierEntryPointFragment:
            @"#pragma body\n_output.color = float4(clamp(abs(in.course)-1024.0,0.0,1.0),in.lawnDepth,in.vergeDepth,1.0);\n"
    };
    const float values[]={1024,1024.125f,1024.25f,1024.499511719f,1024.5f,1024.75f,1024.875f,1025,-1024.25f,-1024.75f};
    int changed=0,lo=255,hi=0;
    for(int i=0;i<sizeof(values)/sizeof(*values);i++)@autoreleasepool{
        int a=Read(r,panel,m,values[i],NO);
        int b=Read(r,panel,m,values[i],YES);
        if(a<0||b<0) return 2;
        lo=MIN(lo,b);hi=MAX(hi,b);
        if(abs(a-b)>1)changed++;
    }
    printf("RESULT different=%d spread=%d\n",changed,hi-lo);
    return hi-lo<200 || changed ? 3 : 0;
} }
