#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import "Skeletal.h"
#define CHECK(v) do {if(!(v)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#v);abort();}}while(0)
static SCNNode* light(NSString*t,CGFloat strength,simd_float3 pos){SCNNode*n=SCNNode.node;n.light=SCNLight.light;n.light.type=t;n.light.intensity=strength;n.simdPosition=pos;[n simdLookAt:(simd_float3){0,1,0}];return n;}
static void shot(SCNRenderer*r,NSString*dir,NSString*key,double time){NSImage*img=[r snapshotAtTime:time withSize:CGSizeMake(1240,570) antialiasingMode:SCNAntialiasingModeMultisampling2X];CHECK(img);NSData *jpg=[[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation] representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.88}];CHECK(jpg.length>15000&&[jpg writeToFile:[dir stringByAppendingPathComponent:[key stringByAppendingPathExtension:@"jpg"]]atomically:YES]);}
static void look(SCNNode *view,float back){simd_float3 eye={0,.98f,back},target={0,.95f,0};simd_float3 fw=simd_normalize(target-eye),right=simd_normalize(simd_cross(fw,(simd_float3){0,1,0})),up=simd_cross(right,fw);view.simdTransform=(simd_float4x4){.columns={{right.x,right.y,right.z,0},{up.x,up.y,up.z,0},{-fw.x,-fw.y,-fw.z,0},{eye.x,eye.y,eye.z,1}}};}
int main(int argc,char**argv){@autoreleasepool{
 CHECK(argc==4);NSURL*cast=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*motion=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];NSString*out=@(argv[3]);NSError*error=nil;
 CHECK([NSFileManager.defaultManager createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:&error]);
 SCNScene*s=SCNScene.scene;s.background.contents=[NSColor colorWithRed:.13 green:.17 blue:.20 alpha:1];
 [s.rootNode addChildNode:light(SCNLightTypeAmbient,660,(simd_float3){0,3,4})];[s.rootNode addChildNode:light(SCNLightTypeDirectional,790,(simd_float3){-2,5,4})];[s.rootNode addChildNode:light(SCNLightTypeDirectional,280,(simd_float3){2,3,-4})];
 id<MTLDevice>dev=MTLCreateSystemDefaultDevice();CHECK(dev);SCNRenderer*r=[SCNRenderer rendererWithDevice:dev options:nil];r.scene=s;r.playing=YES;
 SCNNode*camera=SCNNode.node;camera.camera=SCNCamera.camera;camera.camera.usesOrthographicProjection=YES;camera.camera.orthographicScale=1.09;look(camera,6);[s.rootNode addChildNode:camera];r.pointOfView=camera;
 NSArray*ids=@[@"player",@"street",@"woman",@"hoodie",@"local"];
 NSMutableArray<SCNNode*>*arms=[NSMutableArray array],*hands=[NSMutableArray array],*feet=[NSMutableArray array];NSMutableArray<SkeletalPlayer*>*players=[NSMutableArray array];NSMutableArray<NSDictionary*>*libraries=[NSMutableArray array];
 simd_quatf resting[5][4]; SCNNode* __strong probes[5][4];
 for(NSUInteger i=0;i<ids.count;i++){
  NSString*k=ids[i];NSURL*u=[[cast URLByAppendingPathComponent:k]URLByAppendingPathComponent:[k stringByAppendingPathExtension:@"usdz"]];
  SCNScene*act=[SCNScene sceneWithURL:u options:nil error:&error];CHECK(act);SCNNode*node=SkeletalCloneRig(act.rootNode);CHECK(node);
  SCNNode*arm=[node childNodeWithName:@"Armature" recursively:YES],*hand=[arm childNodeWithName:@"LeftHand" recursively:YES],*foot=[arm childNodeWithName:@"RightFoot" recursively:YES];CHECK(arm&&hand&&foot);
  NSArray *probeNames=@[@"LeftArm",@"RightForeArm",@"LeftLeg",@"RightUpLeg"];for(int j=0;j<4;j++){probes[i][j]=[arm childNodeWithName:probeNames[j] recursively:YES];CHECK(probes[i][j]);resting[i][j]=probes[i][j].simdOrientation;}
  __block BOOL bound=NO;[node enumerateChildNodesUsingBlock:^(SCNNode*part,BOOL*stop){if(part.skinner&&part.skinner.bones.count==22&&part.geometry.firstMaterial.diffuse.contents){bound=YES;for(SCNMaterial*mat in part.geometry.materials){mat.diffuse.mipFilter=SCNFilterModeLinear;mat.diffuse.minificationFilter=SCNFilterModeLinear;mat.diffuse.magnificationFilter=SCNFilterModeLinear;mat.diffuse.maxAnisotropy=4;}}}];CHECK(bound);
  node.simdPosition=(simd_float3){((float)i-2.f)*.86f,0,0};[s.rootNode addChildNode:node];
  NSMutableDictionary*clips=[NSMutableDictionary dictionary];for(NSString*g in @[@"idle",@"walk",@"run"]){NSString*m=[k isEqualToString:@"woman"]?[g stringByAppendingString:@"-female"]:g;
   NSURL*f=[motion URLByAppendingPathComponent:[m stringByAppendingPathExtension:@"usdz"]];
   SCNScene*mv=[SCNScene sceneWithURL:f options:@{SCNSceneSourceAnimationImportPolicyKey:SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase}error:&error];
   SCNNode*rig=[mv.rootNode childNodeWithName:@"Armature" recursively:YES];CHECK(rig);SkeletalClip*clip=[SkeletalClip clipFromNode:rig looping:YES blendDuration:.14];CHECK(clip&&clip.duration>.1);clips[@(clips.count)]=clip;}
  SkeletalPlayer*player=[[SkeletalPlayer alloc]initWithNode:arm clips:clips];CHECK(player);[arms addObject:arm];[hands addObject:hand];[feet addObject:foot];[players addObject:player];[libraries addObject:clips];
 }
 double now=0;NSUInteger checked=0;float maxJump=0;simd_float3 previous[5];float ranges[5][3]={0},minDrop=INFINITY;
 for(int gait=0;gait<3;gait++){
  simd_float3 firstW[5],firstF[5];for(int frame=0;frame<43;frame++)@autoreleasepool{
   for(int i=0;i<5;i++){SkeletalClip*c=libraries[i][@(gait)];[players[i]applyFrame:(SkeletalFrame){gait,(frame+.01)*c.duration/43.}deltaTime:1./30];}
   [r snapshotAtTime:(now+=1./30)withSize:CGSizeMake(48,24)antialiasingMode:SCNAntialiasingModeNone];
   for(int i=0;i<5;i++){SCNNode*shoulder=[arms[i]childNodeWithName:@"LeftArm"recursively:YES];simd_float3 h=hands[i].presentationNode.simdWorldPosition,f=feet[i].presentationNode.simdWorldPosition;
    float away=0;for(int j=0;j<4;j++){simd_quatf q=probes[i][j].presentationNode.simdOrientation;away=fmaxf(away,1-fabsf(simd_dot(q.vector,resting[i][j].vector)));}CHECK(away>.00025f);
    if(gait>0&&frame<7){float jump=simd_distance(previous[i],h);maxJump=fmaxf(jump,maxJump);CHECK(jump<.29f);}
    previous[i]=h;++checked;if(frame==8){firstW[i]=h;firstF[i]=f;}if(frame>8){float d=shoulder.presentationNode.simdWorldPosition.y-h.y;minDrop=fminf(minDrop,d);CHECK(isfinite(d)&&d>.035f);ranges[i][gait]=fmaxf(ranges[i][gait],fmaxf(simd_distance(firstW[i],h),simd_distance(firstF[i],f)));}}
   if(frame==18){look(camera,6);shot(r,out,(@[@"idle",@"walk",@"run"])[gait],now+.0003);if(gait==0){camera.camera.orthographicScale=3.0;shot(r,out,@"game-scale",now+.00045);camera.camera.orthographicScale=1.09;}
      if(gait==1){look(camera,-6);shot(r,out,@"back",now+.0005);look(camera,6);}}
  }
 }
 for(int i=0;i<5;i++){printf("%s flightdeck suit // idle %.4fm walk %.4fm run %.4fm\n",[ids[i]UTF8String],ranges[i][0],ranges[i][1],ranges[i][2]);CHECK(ranges[i][0]>.0001f&&ranges[i][1]>.10f&&ranges[i][2]>.14f);}
 printf("PASS five independently bound 22-joint suits and six original licensed motions on native SceneKit, %lu actual actor-ticks including each transition; maximum hand displacement across crossfades %.4fm; minimum observed shoulder/wrist drop %.4fm. No PR worktree, sound or BSP was staged.\n",(unsigned long)checked,maxJump,minDrop);
 return 0;
}}
