#import <CommonCrypto/CommonDigest.h>
// Fingerprint the actual skinned player's bone/model matrices and camera for
// each submitted frame; no removing the actor or replacing the renderer.
static void HashNode(CC_SHA256_CTX *c,SCNNode*n,BOOL presentation){
    SCNNode*obs=presentation?n.presentationNode:n;
    simd_float4x4 t=obs.simdWorldTransform;CC_SHA256_Update(c,&t,sizeof(t));
    for(SCNNode*k in n.childNodes)HashNode(c,k,presentation);
}
static NSString*PoseMark(HSession*session,SCNRenderer*r,BOOL displayed){
    CC_SHA256_CTX c;CC_SHA256_Init(&c);HInterior*inside=[session valueForKey:@"interior"];SCNNode*root=inside.actors;
    if(root)HashNode(&c,root,displayed);SCNNode*cam=displayed?r.pointOfView.presentationNode:r.pointOfView;
    simd_float4x4 q=cam.simdWorldTransform;CC_SHA256_Update(&c,&q,sizeof(q));unsigned char b[32];CC_SHA256_Final(b,&c);
    NSMutableString*s=[NSMutableString new];for(int i=0;i<32;++i)[s appendFormat:@"%02x",b[i]];return s;
}
static void ExactPixels(HSession*session,SCNRenderer*r,NSURL*out,NSString*name){
    // Compare submitted sources, plus original fresh snapshot and settled same-time snapshots.
    NSString*model=PoseMark(session,r,NO);NSMutableArray*presented=[NSMutableArray new];
    NSTimeInterval time=session.world.elapsed;[r setSceneTime:time];
    for(int i=0;i<5;i++)@autoreleasepool {
        [SCNTransaction flush];[presented addObject:PoseMark(session,r,YES)];
        NSImage*img=[r snapshotAtTime:time withSize:ReviewSize antialiasingMode:SCNAntialiasingModeMultisampling2X];
        if(i==0||i>=3) {
            NSBitmapImageRep*bitmap=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];HCheck(bitmap);
            NSData*png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];HCheck(png);
            NSString*file=[NSString stringWithFormat:@"%@-%d.png",name,i];HCheck([png writeToURL:[out URLByAppendingPathComponent:file] atomically:YES]);
        }
    }
    HCheck([model isEqual:PoseMark(session,r,NO)]);
    NSDictionary *receipt=@{@"model":model,@"presented":presented,@"time":@(time)};
    NSData*j=[NSJSONSerialization dataWithJSONObject:receipt options:NSJSONWritingSortedKeys error:NULL];HCheck([j writeToURL:[out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"pose.json"]] atomically:YES]);
}
