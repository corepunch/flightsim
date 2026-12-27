static NSHashTable *originalGeometry,*originalTextures,*originalMaterials;
static NSHashTable *WeakObjects(void) {
    return [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsWeakMemory];
}
static void Survivors(const char *point) {
    if (!originalGeometry) return;
    @autoreleasepool {
        printf("SURVIVORS %s geometries=%lu materials=%lu textures=%lu\n",point,
               originalGeometry.allObjects.count,originalMaterials.allObjects.count,originalTextures.allObjects.count);
    }
}
// Diagnostic substitutions only, after the stock world has reached readiness.
// Retain the identity/sharing pattern of distinct images, including cube faces.
static id SingleTexel(id source, NSMapTable *images) {
    if (!source) return nil;
    id result=[images objectForKey:source];
    if (result) return result;
    if ([source isKindOfClass:NSArray.class]) {
        NSMutableArray *faces=[NSMutableArray array];
        for (id face in source) {
            id tiny=SingleTexel(face,images);
            if (!tiny) return nil;
            [faces addObject:tiny];
        }
        result=[faces copy];
    } else if ([source conformsToProtocol:@protocol(MTLTexture)]) {
        id<MTLTexture> tex=source;
        if ((tex.usage&MTLTextureUsageRenderTarget) || tex.pixelFormat==MTLPixelFormatRGBA32Float ||
            (tex.textureType!=MTLTextureType2D && tex.textureType!=MTLTextureType3D && tex.textureType!=MTLTextureTypeCube)) return nil;
        MTLTextureDescriptor *d=[MTLTextureDescriptor new];
        d.textureType=tex.textureType;
        d.pixelFormat=MTLPixelFormatRGBA8Unorm;
        d.width=d.height=d.depth=1;
        d.usage=MTLTextureUsageShaderRead;
        d.storageMode=MTLStorageModeShared;
        id<MTLTexture> small=[ReviewDevice newTextureWithDescriptor:d];
        HCheck(small);
        uint32_t white=UINT32_MAX;
        if (d.textureType==MTLTextureTypeCube) {
            for (NSUInteger slice=0;slice<6;slice++)
                [small replaceRegion:MTLRegionMake3D(0,0,0,1,1,1) mipmapLevel:0 slice:slice
                           withBytes:&white bytesPerRow:4 bytesPerImage:4];
        } else if (d.textureType==MTLTextureType3D) {
            [small replaceRegion:MTLRegionMake3D(0,0,0,1,1,1) mipmapLevel:0 slice:0
                       withBytes:&white bytesPerRow:4 bytesPerImage:4];
        } else {
            [small replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0
                       withBytes:&white bytesPerRow:4];
        }
        result=small;
    } else if ([source isKindOfClass:NSURL.class] || [source isKindOfClass:NSString.class] ||
               RenderTextureRasterRepresentation(source)!=RenderTextureRasterNone) {
        CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
        CGContextRef context=CGBitmapContextCreate(NULL,1,1,8,4,rgb,kCGImageAlphaPremultipliedLast);
        CGContextSetRGBFillColor(context,1,1,1,1);
        CGContextFillRect(context,CGRectMake(0,0,1,1));
        result=CFBridgingRelease(CGBitmapContextCreateImage(context));
        CGContextRelease(context);CGColorSpaceRelease(rgb);
    }
    if (result) {[originalTextures addObject:source];[images setObject:result forKey:source];[images setObject:result forKey:result];}
    return result;
}

static SCNGeometry *Triangle(SCNGeometry *source,SCNGeometry *template) {
    // All proxies share the same streams. Preserve the source bounds for culling.
    SCNGeometry *g=[template copy];
    SCNVector3 low,high;
    if ([source getBoundingBoxMin:&low max:&high]) [g setBoundingBoxMin:&low max:&high];
    if (source.firstMaterial) g.firstMaterial=source.firstMaterial;
    return g;
}

static void Substitute(SCNScene *scene) {
    NSString *arm=NSProcessInfo.processInfo.environment[@"HARBOR_VARIANT"] ?: @"stock";
    if ([arm isEqual:@"stock"]) return;
    if (getenv("HARBOR_LEDGER")) {
        originalGeometry=WeakObjects();originalMaterials=WeakObjects();originalTextures=WeakObjects();
    }
    if ([arm isEqual:@"hidden"]) {
        [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop) {
            if (n.geometry) n.hidden=YES;
        }];
        [SCNTransaction flush];
        return;
    }
    BOOL pixel=[arm isEqual:@"pixel"] || [arm isEqual:@"both"];
    BOOL shared=[arm isEqual:@"shared"];
    BOOL triangle=shared || [arm isEqual:@"triangle"] || [arm isEqual:@"both"];
    BOOL flat=[arm isEqual:@"flat"], plain=[arm isEqual:@"plain"];
    HCheck(pixel || triangle || flat || plain || [arm isEqual:@"inspect"]);
    NSMapTable *images=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    NSMapTable *models=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    NSHashTable *materials=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSHashTable *seen=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSHashTable *slots=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    SCNMaterial *neutral=[SCNMaterial material];neutral.lightingModelName=SCNLightingModelConstant;
    const SCNVector3 v[]={{-1,0,0},{1,0,0},{0,1,0}},n[]={{0,0,1},{0,0,1},{0,0,1}};
    const CGPoint uv[]={{0,0},{1,0},{.5,1}};
    const uint16_t indices[]={0,1,2};
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:indices length:sizeof indices]
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:1 bytesPerIndex:2];
    SCNGeometry *proxy=[SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:v count:3],
        [SCNGeometrySource geometrySourceWithNormals:n count:3],[SCNGeometrySource geometrySourceWithTextureCoordinates:uv count:3]] elements:@[e]];
    if (shared) {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
        d.usage=MTLTextureUsageShaderRead;d.storageMode=MTLStorageModeShared;
        id<MTLTexture> tex=[ReviewDevice newTextureWithDescriptor:d];HCheck(tex);
        uint32_t white=UINT32_MAX;
        [tex replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&white bytesPerRow:4];
        neutral.diffuse.contents=tex;
        proxy.materials=@[neutral];
        printf("SHARED_TEXTURE %lu\n",(unsigned long)tex.allocatedSize);
    }
    __block NSUInteger nodes=0;
    [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop){
        SCNGeometry *original=node.geometry ?: node.skinner.baseGeometry;
        if (!original) return;
        ++nodes;
        NSMutableArray *pending=[NSMutableArray arrayWithObject:original];
        if (node.skinner.baseGeometry) [pending addObject:node.skinner.baseGeometry];
        if (node.morpher.targets) [pending addObjectsFromArray:node.morpher.targets];
        while (pending.count) {
            SCNGeometry *g=pending.lastObject;[pending removeLastObject];
            if ([seen containsObject:g]) continue;
            [seen addObject:g];
            for (SCNLevelOfDetail *lod in g.levelsOfDetail) if (lod.geometry) [pending addObject:lod.geometry];
            for (SCNMaterial *m in g.materials) [materials addObject:m];
            if (flat) g.materials=@[neutral];
            if (plain || flat) g.shaderModifiers=nil;
        }
        if (shared) {
            node.skinner=nil;node.morpher=nil;node.geometry=proxy;
        } else if (triangle) {
            SCNGeometry *small=[models objectForKey:original];
            if (!small) {small=Triangle(original,proxy);[models setObject:small forKey:original];}
            node.skinner=nil;node.morpher=nil;node.geometry=small;
        }
    }];
    if (originalGeometry) {
        for (id g in seen) [originalGeometry addObject:g];
        for (id m in materials) [originalMaterials addObject:m];
    }
    NSRegularExpression *texture=[NSRegularExpression regularExpressionWithPattern:@"texture(?:2d|3d|cube)\\s*<[^>]+>\\s+(\\w+)" options:0 error:NULL];
    for (SCNMaterial *m in materials) @autoreleasepool {
        if (plain) m.shaderModifiers=nil;
        if (!pixel && ![arm isEqual:@"inspect"]) continue;
        for (SCNMaterialProperty *slot in @[m.diffuse,m.multiply,m.normal,m.emission,m.selfIllumination,
             m.ambient,m.specular,m.roughness,m.metalness,m.reflective,m.transparent,m.ambientOcclusion,m.displacement])
            [slots addObject:slot];
        if ([m.program.fragmentFunctionName isEqual:@"horizonPixel"]) {
            SCNMaterialProperty *tile=[m valueForKey:@"horizonTile"];HCheck(tile);[slots addObject:tile];
        }
        for (NSString *code in m.shaderModifiers.allValues) {
            for (NSTextCheckingResult *match in [texture matchesInString:code options:0 range:NSMakeRange(0,code.length)]) {
                NSString *key=[code substringWithRange:[match rangeAtIndex:1]];
                // This is a linked-list data buffer accessed via integer reads.
                if ([key isEqual:@"floorPans"]) continue;
                id slot=[m valueForKey:key];
                if ([slot isKindOfClass:SCNMaterialProperty.class]) [slots addObject:slot];
            }
        }
    }
    NSUInteger changed=0;
    if (pixel) {
        [slots addObject:scene.background];[slots addObject:scene.lightingEnvironment];
        for (SCNMaterialProperty *slot in slots) @autoreleasepool {
            id small=SingleTexel(slot.contents,images);
            if (small) {slot.contents=small;++changed;}
        }
        HCheck(changed>0);
    }
    if (triangle) {
        __block NSUInteger checked=0;
        [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop){
            if (node.geometry) {
                HCheck(node.geometry.geometryElementCount==1 && [node.geometry geometryElementAtIndex:0].primitiveCount==1);
                if (shared) HCheck(node.geometry==proxy && node.geometry.firstMaterial==neutral);
                ++checked;
            }
        }];
        HCheck(checked==nodes && nodes>0);
    }
    printf("VARIANT %s nodes=%lu geometries=%lu materials=%lu bindings=%lu textures=%lu proxies=%lu\n",
           arm.UTF8String,nodes,seen.count,materials.count,changed,images.count/2,shared ? (NSUInteger)1 : models.count);
    Survivors("before-drain");
    [SCNTransaction flush];
}
