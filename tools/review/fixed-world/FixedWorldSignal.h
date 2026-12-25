static int SignalReview(NSString *out,NSString *shader) {@autoreleasepool {
    [NSApplication sharedApplication];FSSetGame(@"SignalBreach");EngineRegisterPackages(EngineRegistry.shared);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);id<MTLCommandQueue> queue=[device newCommandQueue];CHECK(queue);
    NSError *error=nil;id<MTLLibrary> library=[device newLibraryWithURL:[NSURL fileURLWithPath:shader] error:&error];if(!library)NSLog(@"%@",error);CHECK(library&&library.functionNames.count==2);
    WorldFixedPass *pass=[[WorldFixedPass alloc] initWithDevice:device library:library colorFormat:MTLPixelFormatRGBA16Float depthFormat:MTLPixelFormatDepth32Float blending:NO error:&error];CHECK(pass&&pass.pipelineCount==1);
    Scalar(device,queue,pass);
    for(NSString *level in @[@"cold-return",@"perihelion-relay"])@autoreleasepool {
        BreachTacticsMap map={0};BreachBoardStorage storage={0};
        BreachDepot *depot=[[BreachDepot alloc]initWithLevelIdentifier:level map:&map storage:&storage];CHECK(depot&&depot.collision);
        NSString *directory=[@"environment/" stringByAppendingString:level];SignalPlan=FSJSON(FSURL(directory,@"battlefield",@"json"));CHECK(SignalPlan&&map.unitCount>0);
        SCNScene *scene=[SCNScene scene];scene.background.contents=NSColor.blackColor;
        SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.wantsHDR=NO;
        BreachTacticsCell cell=map.starts[map.corporal].cell;
        simd_float3 focus={map.originX+1.5f*cell.x,.8f,map.originZ+1.5f*cell.z};
        camera.simdPosition=focus+(simd_float3){9,12,10};[camera simdLookAt:focus];
        simd_float4x4 projection=Perspective(58.f*M_PI/180,Width/(float)Height,.06,110);camera.camera.projectionTransform=SCNMatrix4FromMat4(projection);
        [scene.rootNode addChildNode:camera];[depot updateForCamera:camera viewport:CGSizeMake(Width,Height) time:1];
        NSMutableArray *rows=[NSMutableArray array];NSMutableDictionary *textures=[NSMutableDictionary dictionary],*samplers=[NSMutableDictionary dictionary];
        MTKTextureLoader *loader=[[MTKTextureLoader alloc]initWithDevice:device];
        NSMutableSet *materials=[NSMutableSet set],*strings=[NSMutableSet set],*omitted=[NSMutableSet set];
        __block NSUInteger encountered=0,all=0,tris=0,neutral=0,lit=0,emitted=0,cutout=0;
        // BreachDepot mounts the provider's actual model-zero renderer as
        // its first child, then builds doors/movers, signs, beacons and lights
        // outside that subtree. Some ordinary SceneKit runtime materials
        // expose a nonnil default multiply color. That is not UV1 irradiance.
        // Verify the exact static batch owner and report the other native
        // passes separately rather than weakening the all-BSP coverage gate.
        SCNNode *world=depot.node.childNodes.firstObject;
        CHECK(world&&!world.geometry&&world.childNodes.count>10);
        __block NSUInteger fullWorldTri=0,runtimeBatches=0,runtimeTriangles=0;
        for(SCNNode *sibling in depot.node.childNodes)if(sibling!=world) {
            [sibling enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
                if(!n.geometry)return;
                runtimeBatches++;
                for(SCNGeometryElement *e in n.geometry.geometryElements)runtimeTriangles+=e.primitiveCount;
            }];
        }
        [world enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
            if(!n.geometry)return;
            CHECK([n.name hasPrefix:@"textures/"]&&n.geometry.firstMaterial.multiply.mappingChannel==1&&n.geometry.firstMaterial.multiply.contents);
            for(SCNGeometryElement *e in n.geometry.geometryElements)fullWorldTri+=e.primitiveCount;
            if(!Visible(n))return;
            encountered++;
            for(SCNGeometryElement *e in n.geometry.geometryElements)all+=e.primitiveCount;
            [materials addObject:n.geometry.firstMaterial];for(NSString *s in n.geometry.firstMaterial.shaderModifiers.allValues)[strings addObject:s];
            FixedMesh *mesh=Mount(n,device,loader,textures,samplers);
            if(!mesh){[omitted addObject:n.geometry.firstMaterial.name?:n.name?:@"unnamed"];return;}
            [rows addObject:mesh];tris+=mesh.count/3;neutral+=mesh.neutralVertices;lit+=mesh.litVertices;
            emitted+=mesh.emission!=nil || simd_length(mesh.draw.emissionAdd.xyz)>1e-5;cutout+=mesh.draw.values.x>=0;
            SCNNode *copy=[SCNNode nodeWithGeometry:n.geometry];copy.simdTransform=n.simdWorldTransform;[scene.rootNode addChildNode:copy];
        }];
        printf("ACTUAL Signal Breach %s visible BSP batches=%lu supported=%lu triangles=%lu/%lu materials=%lu original source strings=%lu textures=%lu samplers=%lu lightmapped-v=%lu vertex-lit-neutral-v=%lu emissive=%lu cutout=%lu omitted: %s\n",level.UTF8String,(unsigned long)encountered,(unsigned long)rows.count,(unsigned long)tris,(unsigned long)all,(unsigned long)materials.count,(unsigned long)strings.count,(unsigned long)textures.count,(unsigned long)samplers.count,(unsigned long)lit,(unsigned long)neutral,(unsigned long)emitted,(unsigned long)cutout,[[omitted allObjects] componentsJoinedByString:@", "].UTF8String);
        printf("actual complete model-zero triangles=%lu; separate native runtime batches=%lu triangles=%lu\n",(unsigned long)fullWorldTri,(unsigned long)runtimeBatches,(unsigned long)runtimeTriangles);
        CHECK(rows.count==encountered && tris==all && rows.count>10&&lit>0&&emitted>0&&fullWorldTri>=all&&runtimeBatches>0);
        // The real Cold Return cook is all lightmapped; the newer Perihelion
        // has explicit vertex-lit misc_model surfaces. Require both across
        // actual maps, not an invented neutral surface on an older map.
        CHECK([level isEqual:@"cold-return"]?neutral==0:neutral>0);
        SCNRenderer *native=[SCNRenderer rendererWithDevice:device options:nil];native.scene=scene;native.pointOfView=camera;native.autoenablesDefaultLighting=NO;
        simd_float4x4 view=simd_inverse(camera.simdWorldTransform);WorldFixedFrame frame={.viewProjection=simd_mul(projection,view),.view=view};
        NSData *priorNative=nil,*priorFixed=nil;
        for(int mode=0;mode<2;mode++) {
            BreachEffectLight effect={.position=focus+(simd_float3){-1,.8f,-.5f},.color={1,.55,.25},.radius=8,.energy=mode?1.15f:0};
            [depot updateEffectLight:effect camera:camera.simdWorldPosition orientation:camera.simdOrientation];
            simd_float3 eye=simd_act(simd_inverse(camera.simdOrientation),effect.position-camera.simdWorldPosition);
            frame.effectPosition=mode?(simd_float4){eye.x,eye.y,eye.z,effect.radius}:(simd_float4){0};
            frame.effectColor=(simd_float4){effect.color.x*effect.energy,effect.color.y*effect.energy,effect.color.z*effect.energy,0};
            NSData *a=NativeFrame(device,queue,native),*b=FixedFrame(device,queue,pass,frame,rows);
            NSString *site=[NSString stringWithFormat:@"%@-%s",level,mode?"effect":"baked"];
            Save(a,[out stringByAppendingPathComponent:[site stringByAppendingString:@"-native.png"]]);
            Save(b,[out stringByAppendingPathComponent:[site stringByAppendingString:@"-fixed.png"]]);
            Compare(a,b);
            if(mode==0){priorNative=a;priorFixed=b;}else{
                NSUInteger nativeChanged=0,fixedChanged=0;const __fp16 *ap=a.bytes,*bp=b.bytes,*an=priorNative.bytes,*bn=priorFixed.bytes;
                for(int pixel=0;pixel<Width*Height;pixel++)for(int channel=0;channel<3;channel++){
                    NSUInteger k=4*pixel+channel;nativeChanged+=fabsf((float)ap[k]-an[k])>.01f;fixedChanged+=fabsf((float)bp[k]-bn[k])>.01f;
                }
                printf("actual dynamic effect changed channels native=%lu fixed=%lu\n",(unsigned long)nativeChanged,(unsigned long)fixedChanged);
                CHECK(nativeChanged>100&&fixedChanged>100);
            }
        }
        CHECK(pass.pipelineCount==1);
    }
    printf("PASS actual Signal Breach both original maps, shared baked+vertex+emission and dynamic point-light data in one immutable world pipeline.\n");
    return 0;
}}
