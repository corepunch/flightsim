from pathlib import Path
src=Path('games/harbor-district/tests/GrandMeridianReview.m')
s=src.read_text()
a='static void MoveTo(HSession *session,simd_float2 destination,BOOL indoor) {'
b=r'''
// Observe only ordinary player input and the camera the real session published.
// Shot does not advance game time, alter this pose, or inject a camera.
static void (^PortalStreetShot)(float remaining);
static void PortalCensus(NSURL *out,NSString *name,SCNScene *scene,SCNNode *cam,HWorld *w) {
    @autoreleasepool {
        __block NSUInteger meshNodes=0,allNodes=0,triangles=0,vertices=0;
        NSHashTable *geos=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        NSHashTable *materials=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            ++allNodes;
            SCNGeometry *g=n.geometry;if(!g)return;
            ++meshNodes;if([geos containsObject:g])return;
            [geos addObject:g];
            vertices += [g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount;
            for(SCNGeometryElement *e in g.geometryElements){
                if(e.primitiveType==SCNGeometryPrimitiveTypeTriangles || e.primitiveType==SCNGeometryPrimitiveTypeTriangleStrip)triangles+=e.primitiveCount;
            }
            for(SCNMaterial *m in g.materials) [materials addObject:m];
        }];
        simd_float4x4 M=cam.simdWorldTransform; NSMutableArray *camera=[NSMutableArray array];
        for(int i=0;i<4;i++)for(int j=0;j<4;j++)[camera addObject:@(M.columns[i][j])];
        NSDictionary *r=@{@"allNodes":@(allNodes),@"meshNodes":@(meshNodes),@"geometryIdentities":@(geos.count),
            @"materialIdentities":@(materials.count),@"mainLODVertices":@(vertices),@"mainLODTriangles":@(triangles),
            @"camera":camera,@"fieldOfView":@(cam.camera.fieldOfView),@"elapsed":@(w.elapsed),
            @"playerXZ":@[@(w.player.position.x),@(w.player.position.y)],@"yaw":@(w.player.yaw)};
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:r options:0 error:NULL];
        HCheck([bytes writeToURL:[out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"json"]] atomically:YES]);
    }
}
'''
assert s.count(a)==1;s=s.replace(a,b+a)
needle='        if(simd_length(delta)<.15f)break;'
assert s.count(needle)==1;s=s.replace(needle,'        if(!indoor&&PortalStreetShot)PortalStreetShot(simd_length(delta));\n'+needle)
needle='    MoveTo(session,portal.stance,NO);'
extra=r'''    __block NSUInteger captured=0;
    PortalStreetShot=^(float remaining){
        const float stops[2]={5.0f,2.4f};
        if(captured>=2||remaining>stops[captured])return;
        NSString *frame=captured==0?@"00a-street-approach":@"00b-street-approach";
        captured++;
        Shot(session,presentation,renderer,out,frame);
        PortalCensus(out,frame,scene,cam,w);
    };
'''
assert s.count(needle)==1;s=s.replace(needle,extra+needle+'\n    PortalStreetShot=nil;HCheck(captured==2);')
for n in ('01-actual-public-door','09-restored-street'):
    ln='    Shot(session,presentation,renderer,out,@"'+n+'");'
    assert s.count(ln)==1;s=s.replace(ln,ln+'\n    PortalCensus(out,@"'+n+'",scene,cam,w);')
src.write_text(s)
