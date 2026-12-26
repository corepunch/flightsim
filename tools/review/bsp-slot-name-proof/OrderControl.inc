static BOOL RQSourceOpaque(id value) {
    if (!value) return YES;
    if ([value isKindOfClass:NSColor.class]) return [(NSColor*)value alphaComponent]>=1;
    if ([value isKindOfClass:NSImage.class] || [value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) return NO;
    if(CFGetTypeID((__bridge CFTypeRef)value)!=CGImageGetTypeID())return NO;
    CGImageAlphaInfo a=CGImageGetAlphaInfo((__bridge CGImageRef)value);
    return a==kCGImageAlphaNone||a==kCGImageAlphaNoneSkipFirst||a==kCGImageAlphaNoneSkipLast;
}
static BOOL RQOpaque(SCNNode *n) {
    if (!n.geometry || ![n.name hasPrefix:@"textures/"] || n.renderingOrder!=0) return NO;
    for(SCNNode*p=n;p;p=p.parentNode)if(p.opacity!=1)return NO;
    for(SCNMaterial *m in n.geometry.materials){
        if(!m.readsFromDepthBuffer||!m.writesToDepthBuffer||m.transparency!=1||m.program||m.shaderModifiers.count) return NO;
        if(m.transparent.contents) {
          if(![m.transparent.contents isKindOfClass:NSColor.class])return NO;
          NSColor *c=[(NSColor*)m.transparent.contents colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
          if(!c||c.redComponent!=1||c.greenComponent!=1||c.blueComponent!=1||c.alphaComponent!=1||m.transparent.intensity!=1)return NO;
        }
        if(m.blendMode!=SCNBlendModeAlpha && m.blendMode!=SCNBlendModeReplace)return NO;
        if(!RQSourceOpaque(m.diffuse.contents)) return NO;
    }
    // Existing static geometry can carry vertex alpha. Certify the REAL bytes,
    // respecting each interleaved stream's offsets and strides.
    for(SCNGeometrySource *c in [n.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor]){
        if(c.componentsPerVector==3)continue;
        if(c.componentsPerVector!=4||!c.data||!c.vectorCount)return NO;
        NSUInteger stride=c.dataStride?:c.bytesPerComponent*4,off=c.dataOffset,bpc=c.bytesPerComponent;
        if(!bpc||stride<4*bpc||off>c.data.length||4*bpc>c.data.length-off||(c.vectorCount-1)>(c.data.length-off-4*bpc)/stride)return NO;
        const uint8_t*p=c.data.bytes;
        for(NSUInteger i=0;i<c.vectorCount;i++){
           const uint8_t *a=p+off+i*stride+bpc*3;
           if(c.floatComponents&&bpc==4){float v;memcpy(&v,a,4);if(v!=1.f)return NO;}
           else if(!c.floatComponents&&bpc==1){if(*a!=255)return NO;}else return NO;
        }
    }
    return n.geometry.materials.count>0;
}


static void HCLoadOrderControl(SCNRenderer *r,NSArray *cast,NSTimeInterval time,CGSize size,NSURL *out,NSUInteger camera) {
    NSMutableArray *ordered=[NSMutableArray array],*excluded=[NSMutableArray array];
    [r.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
        if(!n.geometry)return;
        if(RQOpaque(n)) [ordered addObject:n];
        else [excluded addObject:@[n,@(n.renderingOrder)]];
    }];
    CHECK(ordered.count>0);
    NSInteger order=-(NSInteger)ordered.count;
    for(SCNNode *n in ordered) n.renderingOrder=order++;
    [SCNTransaction flush];
    SaveEnvironmentFrame(r,cast,time,size,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"stable-%02lu.png",(unsigned long)camera]]);
    for(SCNNode*n in ordered) n.renderingOrder=0;
    [SCNTransaction flush];
    for(NSArray *slot in excluded) CHECK(((SCNNode*)slot[0]).renderingOrder==[slot[1]integerValue]);
    SaveEnvironmentFrame(r,cast,time,size,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"restored-%02lu.png",(unsigned long)camera]]);
    printf("QA scene %lu: controlled %lu already opaque static faces, kept %lu noneligible, preserved authored order and restored default.\n",(unsigned long)camera,(unsigned long)ordered.count,(unsigned long)excluded.count);
}
