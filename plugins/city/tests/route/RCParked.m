#import "../Review.h"
#import "Route.h"

// MARK: - Parked sedan comparison
// Supply the vehicle modifiers with their original object-space position,
// reflection cube and panel matrix using the route's stage interfaces.
static void ParkedMaterial(SCNMaterial *m) {
    for (SCNMaterialProperty *p in @[m.diffuse,m.ambient,m.multiply,m.emission]) {
        id source=p.contents;
        if (source && CFGetTypeID((__bridge CFTypeRef)source)==CGColorGetTypeID())
            p.contents=[NSColor colorWithCGColor:(__bridge CGColorRef)source];
    }
    NSMutableDictionary *mods=[m.shaderModifiers mutableCopy];
    NSString *g=mods[SCNShaderModifierEntryPointGeometry];
    if (![g containsString:@"out.vehicleVisibility"]) return;
    NSString *s=mods[SCNShaderModifierEntryPointSurface];
    NSString *f=mods[SCNShaderModifierEntryPointFragment] ?: @"";
    g=[g stringByReplacingOccurrencesOfString:@"#pragma body" withString:@"float3 vehiclePoint;\n#pragma body\nout.vehiclePoint=_geometry.position;"];
    s=[s stringByReplacingOccurrencesOfString:@"#pragma varyings\nfloat vehicleVisibility;\n" withString:@""];
    s=[s stringByReplacingOccurrencesOfString:@"(scn_node.inverseModelViewTransform * float4(_surface.position,1.0))" withString:@"in.vehiclePoint"];
    if ([s containsString:@"float4x4 panelData;"]) {
        simd_float4x4 columns=SCNMatrix4ToMat4([[m valueForKey:@"panelData"] SCNMatrix4Value]);
        NSMutableString *fields=[NSMutableString string];
        for (int i=0;i<4;i++) {
            NSString *key=[NSString stringWithFormat:@"vehiclePanel%d",i];
            [fields appendFormat:@"float4 %@;\n",key];
            [m setValue:[NSValue valueWithSCNVector4:SCNVector4FromFloat4(columns.columns[i])] forKey:key];
            s=[s stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"panelData[%d]",i] withString:key];
        }
        s=[s stringByReplacingOccurrencesOfString:@"float4x4 panelData;" withString:fields];
    }
    if ([m.reflective.contents isKindOfClass:NSArray.class]) {
        s=[@"#pragma arguments\ntexturecube<float> reflective;\n" stringByAppendingString:s];
        s=[s stringByReplacingOccurrencesOfString:@"#pragma body" withString:
            @"#pragma body\nconstexpr sampler skySampler(filter::linear,mip_filter::linear);\n"
             "float3 vehicleRay=(scn_frame.inverseViewTransform*float4(reflect(-_surface.view,normalize(_surface.normal)),0.0)).xyz;\n"
             "_surface.reflective.rgb=reflective.sample(skySampler,vehicleRay).rgb;"];
        if (!m.writesToDepthBuffer)
            s=[s stringByAppendingFormat:@"\n_surface.emission.rgb+=_surface.reflective.rgb*%ff;\n",(float)m.reflective.intensity];
    }
    mods[SCNShaderModifierEntryPointGeometry]=g;
    mods[SCNShaderModifierEntryPointSurface]=s;
    mods[SCNShaderModifierEntryPointFragment]=f;
    m.shaderModifiers=mods;
}

NSArray *RCParkedCars(SCNNode *root,LCCityMap *city,NSString *directory,NSString *view) {
    BOOL early=[view isEqual:@"1639"];
    BOOL crossing=[view isEqual:@"crossing"];
    ReviewRequire(early || crossing || [view isEqual:@"1718"],@"Expected parked view 1639, 1718 or crossing");
    HVehicleArtLibrary *library=[HVehicleArtLibrary new];
    NSHashTable *visited=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    struct {float x,z,yaw;uint32_t color;} poses[RCNumberOfSedans]={
        {-113.6f,early ? 36.9f : 30.7f,0,0xffca12}, {-113.6f,early ? 47.7f : 43.2f,0,0x22658b},
        {-126.4f,early ? 46.35f : 44.f,M_PI,0xbe352b}, {-126.4f,26.6f,M_PI,0xd6caac}
    };
    if (crossing) {
        // Park along the east-west street, leaving the six walking lanes clear.
        for (unsigned k=0;k<RCNumberOfSedans;k++) {
            poses[k].x=(k&1) ? -84.f : -105.f;
            poses[k].z=k<2 ? 114.8f : 125.2f;
            poses[k].yaw=k<2 ? -M_PI_2 : M_PI_2;
        }
    }
    NSMutableArray *pans=[NSMutableArray array];
    simd_float4x4 transforms[sizeof(poses)/sizeof(*poses)];
    for (unsigned k=0;k<sizeof(poses)/sizeof(*poses);k++) {
        HCar *car=[[HCar alloc] initWithID:[NSString stringWithFormat:@"street-%u",k]
            position:(simd_float2){poses[k].x,poses[k].z} yaw:poses[k].yaw style:100+k model:HCarModel.sedan];
        HVehicleArt *art=[library required:car.model];
        SCNNode *n=SCNNode.node;
        n.name=car.identifier;
        HVehicleMounted *m=[art mountOn:n paint:poses[k].color disc:k livery:-1 wear:0];
        [art setLampPower:NO on:m];
        HCarGround g=HFitCarGround(car,art.wheelWidth,1,^float(simd_float2 p){return [city surface:p from:car.travelHeight];});
        n.simdTransform=transforms[k]=g.pose;
        for (int i=0;i<4;i++) {
            simd_float3 p=[car.model center:i];
            p.y+=g.travel[i];
            m.wheels[i].simdPosition=p;
        }
        [n enumerateChildNodesUsingBlock:^(SCNNode *part,BOOL *stop){
            for (SCNMaterial *mat in part.geometry.materials) if (![visited containsObject:mat]) {
                [visited addObject:mat];
                ParkedMaterial(mat);
            }
        }];
        [root addChildNode:n];
        HVehicleFloorPan floor=art.floorPan;
        [pans addObject:HVehicleShadow(g.pose,floor.center,floor.extent)];
    }
    NSData *records=[NSData dataWithBytes:transforms length:sizeof(transforms)];
    ReviewRequire([records writeToFile:[directory stringByAppendingPathComponent:@"parked.bin"] atomically:YES],
                  @"Cannot write parked poses");
    return pans;
}
