#import "../../sources/render/presentation/Presentation.h"
#import <Foundation/Foundation.h>
#import <time.h>

static void Require(bool truth, const char *reason) {
    if (!truth) { fprintf(stderr, "Presentation review: %s\n", reason); abort(); }
}
static bool SameMatrix(simd_float4x4 a, simd_float4x4 b) {
    return !memcmp(&a, &b, sizeof(a));
}
static double CPU(void) {
    struct timespec now; clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &now);
    return now.tv_sec + now.tv_nsec * 1e-9;
}

// Two native SceneKit mount families: the root pose used by the shared refresh
// backend and fixed/rest vs live suspension subtrees used by city vehicles.
// No renderer, GPU scene, game bundle, or private models are required.
@interface ReviewMount : NSObject {
@public
    RenderPoseStamp pose;
    RenderArticulationStamp articulation;
}
@property(nonatomic,strong) SCNNode *root;
@property(nonatomic,strong) NSArray<SCNNode *> *parts;
@end
@implementation ReviewMount
- (instancetype)init {
    if ((self = [super init])) {
        _root=[SCNNode node];
        NSMutableArray *parts=[NSMutableArray arrayWithCapacity:7];
        for (int i=0;i<7;++i) {
            SCNNode *part=[SCNNode node]; [_root addChildNode:part]; [parts addObject:part];
        }
        _parts=parts.copy;
    }
    return self;
}
@end

static NSArray<ReviewMount *> *Mounts(NSUInteger count, SCNNode *parent) {
    NSMutableArray *mounts=[NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i=0;i<count;++i) {
        ReviewMount *mount=[ReviewMount new]; [parent addChildNode:mount.root]; [mounts addObject:mount];
    }
    return mounts.copy;
}

static NSUInteger SubmitRoot(ReviewMount *m, NSUInteger i, NSUInteger frame, bool lean) {
    float moving = i%5==0 ? (float)frame/120.f : 0;
    simd_float3 origin={(float)(i%16)*3.1f+moving, (float)(i%3)*.125f, -(float)i*1.21f+moving*.3f};
    simd_quatf orientation=simd_quaternion((float)i*.29f+moving*.2f, simd_normalize((simd_float3){1,2,3}));
    // Change scale independently of the position and orientation; also
    // exercise exact signed zero and tiny movements, with no epsilon.
    float scale=1.f+(i%7)*.07f+(i%13==0&&frame>13?.25f:0);
    if (i==1 && frame==17) origin.x=nextafterf(origin.x,INFINITY);
    if (i==2 && frame==18) origin.y=-0.f;
    if (!lean) { m.root.simdPosition=origin; m.root.simdOrientation=orientation; m.root.simdScale=(simd_float3){scale,scale,scale}; return 3; }
    NSUInteger writes=RenderSubmitPosition(m.root,&m->pose,origin);
    writes+=RenderSubmitOrientation(m.root,&m->pose,orientation);
    writes+=RenderSubmitUniformScale(m.root,&m->pose,scale);
    return writes;
}

static NSUInteger SubmitArticulation(ReviewMount *m, NSUInteger i, NSUInteger frame, bool lean) {
    // All ordinary non-physics mounts stay in rest. Selected live mounts
    // enter/leave suspension, while periodic rest-contact changes force one
    // new submission even for stationary roots. This exercises the rule,
    // not a frozen-only microbench or changes to simulation/culling.
    bool driven=i%17==0 && frame%45<20;
    bool groundChanged=i%19==0 && frame%38==10;
    if (lean && groundChanged) RenderArticulationInvalidate(&m->articulation);
    if (lean && !RenderArticulationNeedsSubmission(&m->articulation,driven)) return 0;
    simd_float4x4 body=driven?simd_matrix4x4(simd_quaternion((float)frame*.008f,(simd_float3){0,0,1})):matrix_identity_float4x4;
    if (driven) body.columns[3].y=.02f*sinf(frame*.09f);
    m.parts[0].simdTransform=body;m.parts[1].simdTransform=body;m.parts[2].simdTransform=body;
    float travel=(i%19==0)?(float)((frame+28)/38)*.06f:0;
    for (int w=0;w<4;++w) {
        simd_float4x4 hub=driven?simd_matrix4x4(simd_quaternion((float)frame*.21f,(simd_float3){1,0,0})):matrix_identity_float4x4;
        hub.columns[3]=(simd_float4){w%2?.8f:-.8f,travel+(driven?.05f*sinf(frame*.3f+w):0),w/2?1.4f:-1.4f,1};
        m.parts[3+w].simdTransform=hub;
    }
    return 7;
}

static void Compare(ReviewMount *a, ReviewMount *b) {
    Require(SameMatrix(a.root.simdTransform,b.root.simdTransform),"local root transform changed");
    Require(SameMatrix(a.root.simdWorldTransform,b.root.simdWorldTransform),"world root transform changed");
    for (int p=0;p<7;++p) {
        Require(SameMatrix(a.parts[p].simdTransform,b.parts[p].simdTransform),"local child transform changed");
        Require(SameMatrix(a.parts[p].simdWorldTransform,b.parts[p].simdWorldTransform),"world child transform changed");
    }
}

static void Check(void) {
    SCNNode *parentA=[SCNNode node],*parentB=[SCNNode node];
    NSMutableArray<ReviewMount *> *baseline=[Mounts(40,parentA) mutableCopy],*lean=[Mounts(40,parentB) mutableCopy];
    SCNNode *otherA=[SCNNode node],*otherB=[SCNNode node];
    otherA.simdPosition=otherB.simdPosition=(simd_float3){-6,9,12};
    otherA.simdOrientation=otherB.simdOrientation=simd_quaternion(.67f,(simd_float3){0,1,0});
    NSUInteger before=0,after=0;
    for (NSUInteger frame=0;frame<100;++frame) @autoreleasepool {
        // Local roots can be reparented and still inherit the real parent
        // motion; replacing the owned mount or an outside local edit must
        // reset the corresponding stamp.
        simd_float3 p={(float)frame*.1f, 4.f, -2.f};
        parentA.simdPosition=p;parentB.simdPosition=p;
        if (frame==35) {
            [baseline[0].root removeFromParentNode];[lean[0].root removeFromParentNode];
            [otherA addChildNode:baseline[0].root];[otherB addChildNode:lean[0].root];
        }
        if(frame==42){
            baseline[1].root.simdPosition=(simd_float3){9,8,7};lean[1].root.simdPosition=(simd_float3){9,8,7};
            RenderPoseInvalidate(&lean[1]->pose);
            baseline[1].parts[0].simdTransform=matrix_identity_float4x4;
            lean[1].parts[0].simdTransform=matrix_identity_float4x4;
            RenderArticulationInvalidate(&lean[1]->articulation);
        }
        if(frame==67){
            // A real replacement mount gets new state even though the next
            // authoritative pose is identical to the discarded one.
            [baseline[3].root removeFromParentNode];[lean[3].root removeFromParentNode];
            baseline[3]=[ReviewMount new];lean[3]=[ReviewMount new];
            [parentA addChildNode:baseline[3].root];[parentB addChildNode:lean[3].root];
        }
        for (NSUInteger i=0;i<baseline.count;++i) {
            before+=SubmitRoot(baseline[i],i,frame,false);after+=SubmitRoot(lean[i],i,frame,true);
            before+=SubmitArticulation(baseline[i],i,frame,false);after+=SubmitArticulation(lean[i],i,frame,true);
            Compare(baseline[i],lean[i]);
        }
    }
    Require(after<before,"stamp failed to avoid repeated submissions");
    printf("Exact local/world root and child matrices verified on 100 frames x 40 native mounts; writes %lu -> %lu\n",(unsigned long)before,(unsigned long)after);
}

static double Measure(bool lean, NSUInteger count, NSUInteger frames, NSUInteger *writes) {
    @autoreleasepool {
        SCNNode *parent=[SCNNode node];
        NSArray<ReviewMount *> *mounts=Mounts(count,parent);
        // Initial mount submission is part of both timings; SceneKit actions
        // are disabled equally and the real setters are used on both paths.
        *writes=0;
        double start=CPU();
        for (NSUInteger frame=0;frame<frames;++frame) @autoreleasepool {
            for(NSUInteger i=0;i<count;++i) {
                *writes+=SubmitRoot(mounts[i],i,frame,lean);
                *writes+=SubmitArticulation(mounts[i],i,frame,lean);
            }
        }
        double elapsed=CPU()-start;
        Require(mounts.lastObject.root.childNodes.count==7,"missing child after benchmark");
        return elapsed*1000./frames;
    }
}


// Exercise a real SCNMaterial shader-argument submission, independent of any
// game-specific lighting policy. The three vector uniforms plus one scalar
// have the exact same input shape as Driftline's transformed probe result.
@interface ReviewUniformMount : NSObject {
@public
    float previous[10];
    bool submitted;
}
@property(nonatomic,strong) NSArray<SCNMaterial *> *materials;
@end
@implementation ReviewUniformMount
- (instancetype)init {
    if((self=[super init])){
        NSMutableArray *materials=[NSMutableArray arrayWithCapacity:4];
        for(int i=0;i<4;i++){
            SCNMaterial *m=[SCNMaterial material];
            m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:
                @"#pragma arguments\n"
                 "float3 probeAmbient;\n"
                 "float3 probeDirected;\n"
                 "float3 probeDirection;\n"
                 "float probeWrap;\n"
                 "#pragma body\n"
                 "_surface.diffuse.rgb *= probeAmbient + probeDirected * max(probeDirection.y,probeWrap);\n"};
            [materials addObject:m];
        }
        _materials=materials.copy;
    }
    return self;
}
@end

static NSArray<ReviewUniformMount *> *UniformMounts(NSUInteger count){
    NSMutableArray *mounts=[NSMutableArray arrayWithCapacity:count];
    for(NSUInteger i=0;i<count;++i)[mounts addObject:[ReviewUniformMount new]];
    return mounts.copy;
}

static NSUInteger SubmitUniforms(ReviewUniformMount *mount,NSUInteger i,NSUInteger frame,bool lean){
    float movement=i%4==0?(float)frame*.001f:0;
    float values[]={.28f+movement,.41f,.49f,.12f,.18f+movement,.16f,.2f,.77f,.1f+movement,.65f};
    if(i==1&&frame==17)values[0]=nextafterf(values[0],INFINITY);
    if(frame==38)mount->submitted=false; // newly loaded illumination, even if the sample agrees
    if(lean&&!RenderUniformBlockNeedsSubmission(mount->previous,&mount->submitted,values,sizeof(values)))return 0;
    NSValue *a=[NSValue valueWithSCNVector3:SCNVector3Make(values[0],values[1],values[2])];
    NSValue *d=[NSValue valueWithSCNVector3:SCNVector3Make(values[3],values[4],values[5])];
    NSValue *n=[NSValue valueWithSCNVector3:SCNVector3Make(values[6],values[7],values[8])];
    for(SCNMaterial *material in mount.materials){
        [material setValue:a forKey:@"probeAmbient"];[material setValue:d forKey:@"probeDirected"];
        [material setValue:n forKey:@"probeDirection"];[material setValue:@(values[9]) forKey:@"probeWrap"];
    }
    return mount.materials.count*4;
}

static void CompareUniforms(ReviewUniformMount*a,ReviewUniformMount*b){
    for(NSUInteger i=0;i<a.materials.count;++i){
        SCNMaterial *ma=a.materials[i],*mb=b.materials[i];
        for(NSString*key in @[@"probeAmbient",@"probeDirected",@"probeDirection"]){
            SCNVector3 va=[[ma valueForKey:key] SCNVector3Value],vb=[[mb valueForKey:key] SCNVector3Value];
            Require(va.x==vb.x&&va.y==vb.y&&va.z==vb.z,"a native material vector uniform changed");
        }
        Require([[ma valueForKey:@"probeWrap"] floatValue]==[[mb valueForKey:@"probeWrap"] floatValue],
                "a native material scalar uniform changed");
    }
}
static void CheckUniforms(void){
    NSMutableArray<ReviewUniformMount *> *a=[UniformMounts(27) mutableCopy],*b=[UniformMounts(27) mutableCopy];
    NSUInteger before=0,after=0;
    for(NSUInteger frame=0;frame<100;++frame)@autoreleasepool{
        if(frame==57){a[2]=[ReviewUniformMount new];b[2]=[ReviewUniformMount new];} // actual new material binding
        for(NSUInteger i=0;i<a.count;++i){
            before+=SubmitUniforms(a[i],i,frame,false);after+=SubmitUniforms(b[i],i,frame,true);
            CompareUniforms(a[i],b[i]);
        }
    }
    Require(after<before,"uniform stamp did not suppress identical writes");
    printf("Exact native shader bindings on 27 models x 4 materials x 100 frames; writes %lu -> %lu\n",(unsigned long)before,(unsigned long)after);
}
static double MeasureUniforms(bool lean,NSUInteger *writes){
    @autoreleasepool{
        NSArray<ReviewUniformMount *> *mounts=UniformMounts(27);
        *writes=0;double start=CPU();
        for(NSUInteger frame=0;frame<240;++frame)@autoreleasepool{
            for(NSUInteger i=0;i<mounts.count;++i)*writes+=SubmitUniforms(mounts[i],i,frame,lean);
        }
        return (CPU()-start)*1000./240.;
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [SCNTransaction begin]; [SCNTransaction setDisableActions:YES];
        Check();
        CheckUniforms();
        if (argc>1 && !strcmp(argv[1],"--benchmark")) {
            for (int pass=0;pass<5;++pass) {
                NSUInteger oldWrites,newWrites;double oldMs,newMs;
                if(pass%2){newMs=Measure(true,128,240,&newWrites);oldMs=Measure(false,128,240,&oldWrites);}
                else{oldMs=Measure(false,128,240,&oldWrites);newMs=Measure(true,128,240,&newWrites);}
                printf("128 mounts paired pass %d: CPU ms/frame %.5f -> %.5f; writes %lu -> %lu\n",pass+1,oldMs,newMs,(unsigned long)oldWrites,(unsigned long)newWrites);
            }
            printf("Stamp state bytes: root %lu, articulation %lu\n",(unsigned long)sizeof(RenderPoseStamp),(unsigned long)sizeof(RenderArticulationStamp));
            for(int pass=0;pass<5;++pass){
                NSUInteger oldWrites,newWrites;double oldMs,newMs;
                if(pass%2){newMs=MeasureUniforms(true,&newWrites);oldMs=MeasureUniforms(false,&oldWrites);}
                else{oldMs=MeasureUniforms(false,&oldWrites);newMs=MeasureUniforms(true,&newWrites);}
                printf("27-model uniform paired pass %d: CPU ms/frame %.5f -> %.5f; writes %lu -> %lu\n",pass+1,oldMs,newMs,(unsigned long)oldWrites,(unsigned long)newWrites);
            }
        }
        [SCNTransaction commit];
    }
    return 0;
}
