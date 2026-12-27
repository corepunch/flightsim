// Run separately from footprint observations. Compare physical backing identities
// with the cost of retaining each actor's own copy, for the same mounted LODs.
static NSHashTable *ObjectIDs(void) {
    return [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
}
static void AddImage(id image,NSHashTable *images,NSMutableSet *paths) {
    if (!image) return;
    if ([image isKindOfClass:NSArray.class]) {
        for(id face in image) AddImage(face,images,paths);
    } else if ([image isKindOfClass:NSURL.class] || [image isKindOfClass:NSString.class]) {
        [paths addObject:[image description]];
    } else if ([image conformsToProtocol:@protocol(MTLTexture)] ||
               RenderTextureRasterRepresentation(image)!=RenderTextureRasterNone) {
        [images addObject:image];
    }
}
static void AddMaterialImages(SCNMaterial *m,NSHashTable *images,NSMutableSet *paths) {
    for(SCNMaterialProperty *slot in @[m.diffuse,m.multiply,m.normal,m.emission,m.selfIllumination,
        m.ambient,m.specular,m.roughness,m.metalness,m.reflective,m.transparent,m.ambientOcclusion,m.displacement])
        AddImage(slot.contents,images,paths);
    static NSRegularExpression *texture;
    if (!texture) texture=[NSRegularExpression regularExpressionWithPattern:@"texture(?:2d|3d|cube)\\s*<[^>]+>\\s+(\\w+)" options:0 error:NULL];
    for(NSString *code in m.shaderModifiers.allValues) {
        for(NSTextCheckingResult *match in [texture matchesInString:code options:0 range:NSMakeRange(0,code.length)]) {
            NSString *key=[code substringWithRange:[match rangeAtIndex:1]];
            id slot=[m valueForKey:key];
            if([slot isKindOfClass:SCNMaterialProperty.class]) AddImage(((SCNMaterialProperty *)slot).contents,images,paths);
        }
    }
}
static void ShareReport(NSString *label,NSArray *records) {
    NSHashTable *templates=ObjectIDs(),*recipes=ObjectIDs(),*motions=ObjectIDs(),*clips=ObjectIDs();
    NSHashTable *seen=ObjectIDs(),*materials=ObjectIDs(),*images=ObjectIDs(),*buffers=ObjectIDs();
    NSMutableSet *streams=[NSMutableSet set],*content=[NSMutableSet set],*paths=[NSMutableSet set];
    // Some SceneKit getters expose an autoreleased snapshot. Pin every
    // observation during this diagnostic so a freed address cannot recur.
    NSMutableArray *held=[NSMutableArray array];
    __block NSUInteger standalone=0,bytes=0,distinct=0,skins=0,unstable=0;
    NSUInteger typed=0;
    for(NSArray *row in records) @autoreleasepool {
        SCNNode *root=row[0];
        [templates addObject:row[1]];
        if (row.count>2) {
            [recipes addObject:row[2]];[motions addObject:row[3]];
            NSDictionary *loaded=[row[3] valueForKey:@"typedClips"];
            if(loaded.count) ++typed;
            for(id clip in loaded.allValues)[clips addObject:clip];
        }
        NSHashTable *one=ObjectIDs(),*localBuffers=ObjectIDs();
        NSMutableSet *local=[NSMutableSet set];
        void (^account)(NSData *)=^(NSData *d){
            if(!d.length)return;
            [held addObject:d];
            standalone+=StreamBytes(local,d);
            if(StreamBytes(streams,d)){
                bytes+=d.length;
                if(![content containsObject:d]){distinct+=d.length;[content addObject:d];}
            }
        };
        NSMutableArray<SCNGeometry *> *stack=[NSMutableArray array];
        [root enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            if (n.geometry) [stack addObject:n.geometry];
            if (n.skinner) {
                ++skins;
                NSData *a=n.skinner.boneWeights.data,*b=n.skinner.boneIndices.data;
                account(a);account(b);
                if (a.bytes!=n.skinner.boneWeights.data.bytes || b.bytes!=n.skinner.boneIndices.data.bytes) ++unstable;
                if(n.skinner.baseGeometry) [stack addObject:n.skinner.baseGeometry];
            }
            if(n.morpher.targets.count)[stack addObjectsFromArray:n.morpher.targets];
        }];
        while(stack.count) {
            SCNGeometry *g=stack.lastObject;[stack removeLastObject];
            if([one containsObject:g])continue;
            [one addObject:g];[seen addObject:g];
            for(SCNMaterial *m in g.materials)if(![materials containsObject:m]){
                [materials addObject:m];AddMaterialImages(m,images,paths);
            }
            for(SCNLevelOfDetail *lod in g.levelsOfDetail)if(lod.geometry)[stack addObject:lod.geometry];
            for(SCNGeometrySource *src in g.geometrySources){
                id<MTLBuffer> b=MeshAttributeBuffer(g,src);
                if(!b){account(src.data);continue;}
                if(![localBuffers containsObject:b]){[localBuffers addObject:b];standalone+=b.length;}
                if(![buffers containsObject:b]){[buffers addObject:b];bytes+=b.length;distinct+=b.length;}
            }
            for(SCNGeometryElement *e in g.geometryElements)account(e.data);
        }
    }
    printf("SHARE %s instances=%lu templates=%lu recipes=%lu motions=%lu typedActors=%lu typedClips=%lu skins=%lu meshes=%lu materials=%lu images=%lu paths=%lu streams=%lu standalone=%lu distinct=%lu unstableSkinReads=%lu\n",
           label.UTF8String,records.count,templates.count,recipes.count,motions.count,typed,clips.count,skins,seen.count,materials.count,images.count,paths.count,bytes,standalone,distinct,unstable);
    fflush(stdout);
}
static void Sharing(HSession *session) {
    id r=[session valueForKey:@"renderer"];
    NSMutableDictionary *groups=[NSMutableDictionary dictionary];
    void (^put)(NSString *,NSString *,NSArray *)=^(NSString *prefix,NSString *name,NSArray *row){
        for (NSString *label in @[prefix,[prefix stringByAppendingFormat:@"/%@",name]]) {
            if (!groups[label]) groups[label]=[NSMutableArray array];
            [groups[label] addObject:row];
        }
    };
    NSDictionary *vehicles=[r valueForKey:@"vehicles"];
    for(id view in vehicles.allValues){
        HCarModel *model=[view valueForKey:@"model"];
        id art=[view valueForKey:@"art"];
        if(art)put(@"cars",model.identifier,@[[view valueForKey:@"root"],art]);
    }
    NSDictionary *recipes=[[[r valueForKey:@"characters"] valueForKey:@"stockRecipes"] valueForKey:@"recipes"];
    NSMutableArray *people=[NSMutableArray arrayWithObject:[r valueForKey:@"player"]];
    for(NSString *key in @[@"people",@"occupants"]) [people addObjectsFromArray:[[r valueForKey:key] allValues]];
    NSUInteger suspended=0;
    for(id view in people){
        id visual=[view valueForKey:@"visual"];
        if(![visual isKindOfClass:NSClassFromString(@"HSkinnedPerson")])continue;
        id recipe=[visual valueForKey:@"recipe"],node=[visual valueForKey:@"node"];
        if(!node){++suspended;continue;}
        NSString *name=[[[[recipes allKeysForObject:recipe] firstObject] componentsSeparatedByString:@"#"] firstObject];
        put(@"people",name?:@"unknown",@[node,[recipe valueForKey:@"templateNode"],recipe,[recipe valueForKey:@"motionTakes"]]);
    }
    printf("SHARE scope actors=%lu suspended=%lu cachedRecipes=%lu\n",people.count,suspended,recipes.count);
    for(NSString *key in [groups.allKeys sortedArrayUsingSelector:@selector(compare:)]) @autoreleasepool {ShareReport(key,groups[key]);}
}
