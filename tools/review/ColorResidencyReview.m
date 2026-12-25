#import "../../sources/render/ColorResidency.h"
#import <Metal/Metal.h>
static void need(BOOL v,NSString *m){if(!v)[NSException raise:NSInternalInconsistencyException format:@"%@",m];}
static SCNNode *face(SCNMaterial *m){SCNPlane *p=[SCNPlane planeWithWidth:1 height:1];p.materials=@[m];return [SCNNode nodeWithGeometry:p];}
int main(int argc,char **argv){@autoreleasepool{
    need(argc==3,@"source and cook roots");
    NSURL *art=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*cook=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    RenderCookedColorLibrary *lib=[[RenderCookedColorLibrary alloc]initWithDevice:device sourceRoot:art cookedRoot:cook];
    __block NSUInteger decodes=0;
    RenderColorResidency *r=[lib newResidencyWithIdleBudget:0 fallback:^id(NSURL *u){decodes++;return nil;}];
    SCNMaterial *a=SCNMaterial.material,*b=SCNMaterial.material,*c=SCNMaterial.material;
    need([r registerDiffuse:[art URLByAppendingPathComponent:@"market.jpg"] material:a],@"register first color");
    need([r registerDiffuse:[art URLByAppendingPathComponent:@"books.jpg"] material:b],@"register second color");
    [r copyBindingsFrom:a to:c];need(![r.statistics[@"uploads"] integerValue],@"mount uploaded texture");
    SCNNode *near=face(a),*far=face(b),*alias=face(c);
    near.geometry.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:far.geometry worldSpaceDistance:50]];
    [r prepareNode:near];[r prepareNode:alias];
    need([r allInputsReadyInNode:near] && [r.statistics[@"uploads"] integerValue]==2 && [r.statistics[@"active"] integerValue]==2 && a.diffuse.contents==c.diffuse.contents,@"LOD and shared owners");
    [r releaseOwner:near];[r trimIdle];
    need([r.statistics[@"live"] integerValue]==1 && [r.statistics[@"active"] integerValue]==1 && [r.statistics[@"idle"] integerValue]==0 && [r allInputsReadyInNode:alias],@"budget must never evict still-visible shared photo");
    [r prepareNode:near];[r trimIdle];need([r.statistics[@"live"] integerValue]==2 && [r.statistics[@"uploads"] integerValue]==3 && [r allInputsReadyInNode:near],@"readmit returning section before its first draw");
    [r releaseOwner:alias];[r releaseOwner:near];[r trimIdle];
    need([r.statistics[@"live"] integerValue]==0 && [r.statistics[@"bytes"] integerValue]==0 && [r.statistics[@"evictions"] integerValue]==3 && !decodes,@"release last owner and original-free native cook");
    printf("RESIDENCY_CHECK zero mount, two actual native colors, LOD prewarm, shared ownership, zero-byte budget, return and release: PASS\n");
    return 0;
}}
