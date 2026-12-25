#import "Review.h"

static void HarborRenderSignEvidence(SCNRenderer *r,id<MTLCommandQueue> q,id<MTLTexture> tex,NSString *path) {
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(.12,.15,.2,1);pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    for(int n=0;n<3;n++){id<MTLCommandBuffer> cb=q.commandBuffer;[r renderAtTime:0 viewport:CGRectMake(0,0,tex.width,tex.height) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,@"native draw");}
    if(!path)return;
    NSMutableData *px=[NSMutableData dataWithLength:tex.width*tex.height*4];
    [tex getBytes:px.mutableBytes bytesPerRow:tex.width*4 fromRegion:MTLRegionMake2D(0,0,tex.width,tex.height) mipmapLevel:0];
    ReviewRequire([px writeToFile:path atomically:YES],@"write frame");
}
int main(int argc,char **argv){@autoreleasepool{
    ReviewRequire(argc==4,@"map, output, cell size");
    NSURL *url=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSString *out=@(argv[2]);
    LCCityMap *city=(id)ReviewWorld(url).city;NSArray *palette=ReviewPalette(city);
    SCNMaterial *letters=palette[LCMeshLetters];
    ReviewRequire(letters.diffuse.mipFilter==SCNFilterModeLinear,@"sampler changed");
    CGImageRef ink=(__bridge CGImageRef)letters.diffuse.contents;
    size_t cell=atoi(argv[3]),w=CGImageGetWidth(ink),h=CGImageGetHeight(ink);
    ReviewRequire(w==16*cell&&h==7*cell,@"atlas dimensions");
    NSBitmapImageRep *src=[[NSBitmapImageRep alloc] initWithCGImage:ink];ReviewSavePNG(src,[NSURL fileURLWithPath:[out stringByAppendingPathComponent:@"atlas.png"]]);
    // Parking does not get a second atlas or UV override specific to the candidate.
    SCNMaterial *parking=LCParkingLetter(letters);SCNMatrix4 m=parking.diffuse.contentsTransform;
    ReviewRequire(parking.diffuse.contents==letters.diffuse.contents&&fabsf(m.m11-1.f/16)<.00001f&&fabsf(m.m22-1.f/7)<.00001f&&fabsf(m.m42-3.f/7)<.00001f,@"parking print does not share P cell");
    id<MTLDevice> dev=MTLCreateSystemDefaultDevice();ReviewRequire(dev!=nil,@"need native device");
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;cam.camera=SCNCamera.camera;cam.camera.fieldOfView=55;cam.camera.zNear=.02;cam.camera.zFar=100;[scene.rootNode addChildNode:cam];
    SCNNode *lamp=SCNNode.node;lamp.light=SCNLight.light;lamp.light.type=SCNLightTypeAmbient;lamp.light.intensity=900;[scene.rootNode addChildNode:lamp];
    SCNRenderer *r=[SCNRenderer rendererWithDevice:dev options:nil];r.scene=scene;r.pointOfView=cam;id<MTLCommandQueue> q=dev.newCommandQueue;
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:640 height:360 mipmapped:NO];d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;id<MTLTexture> target=[dev newTextureWithDescriptor:d];
    NSArray *rows=LCReadCityJSON(url,@"layout.json",NULL)[@"transportWayfinding"][@"boards"];
    NSMutableSet *done=[NSMutableSet new];
    for(NSDictionary *row in rows){@autoreleasepool{
        NSString *kind=row[@"kind"];if([done containsObject:kind])continue;
        LCWayfinding *board=[LCWayfinding read:row];ReviewRequire(board!=nil,@"production sign");
        LCMeshBatch *batch=LCMeshBatch.new;[board draw:batch];LCMesh *mesh=batch.mesh;
        NSMutableArray *without=[NSMutableArray new];NSUInteger pts=0;simd_float3 lo={INFINITY,INFINITY,INFINITY},hi=-lo;
        for(LCMeshGroup *g in mesh.groups){if(g.slot!=LCMeshLetters){[without addObject:g];continue;}
            const uint32_t *idx=g.indices.bytes;const float *v=mesh.vertices.bytes;
            for(NSUInteger i=0;i<g.indices.length/4;i++){const float *p=v+idx[i]*(LCMeshStride/sizeof(float));simd_float3 pos={p[0],p[1],p[2]};lo=simd_min(lo,pos);hi=simd_max(hi,pos);pts++;}
        }
        if(!pts)continue;
        [done addObject:kind];SCNNode *node=LCSceneMeshNode(mesh,palette);
        LCMesh *shell=[[LCMesh alloc] initWithVertices:mesh.vertices colors:mesh.colors groups:without];SCNNode *blank=LCSceneMeshNode(shell,palette);
        [scene.rootNode addChildNode:blank];[scene.rootNode addChildNode:node];
        simd_float3 aim=(lo+hi)*.5,travel={board.travel.x,0,board.travel.y};
        for(NSNumber *distance in @[@5,@12,@24]){
            float dist=distance.floatValue;simd_float3 eye=aim-travel*dist;eye.y=board.center.y+1.65f;
            cam.simdPosition=eye;[cam simdLookAt:aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
            for(int active=0;active<=1;active++){node.hidden=!active;blank.hidden=active;
                NSString *f=[NSString stringWithFormat:@"%@-%@-%@.rgba",kind,distance,active?@"ink":@"blank"];
                HarborRenderSignEvidence(r,q,target,[out stringByAppendingPathComponent:f]);
                if(done.count==1&&dist==5)printf("SIGN gpuBytes=%llu ink=%d\n",(unsigned long long)dev.currentAllocatedSize,active);
            }
        }
        printf("SIGN kind=%s glyphVertices=%lu record=%s\n",kind.UTF8String,(unsigned long)pts,row.description.UTF8String);
        [blank removeFromParentNode];[node removeFromParentNode];
    }}
    ReviewRequire(done.count>=3,@"too few distinct sign types using actual lettering");return 0;
}}
