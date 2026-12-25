#import "CityPropFile.h"
#import "../../mesh/packed/SceneStatic.h"

static void RequireProp(BOOL valid,NSString *path) {
    if (!valid) [NSException raise:NSInternalInconsistencyException format:@"Missing or invalid prop: %@",path];
}

static uint32_t PropWord(NSData *data,NSUInteger *cursor,NSString *path) {
    RequireProp(*cursor<=data.length && data.length-*cursor>=4,path);
    uint32_t value;
    memcpy(&value,(const uint8_t *)data.bytes+*cursor,4);
    *cursor += 4;
    return value;
}

@interface LCPropPart : NSObject
@property(nonatomic) NSUInteger vertices,posOffset,visOffset;
@property(nonatomic,strong) NSArray<SCNGeometryElement *> *elements;
@property(nonatomic,strong) NSArray<SCNMaterial *> *materials;
@end
@implementation LCPropPart
@end

NSArray<SCNGeometry *> *LCPackedPropFile(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes,id<MTLDevice> device) {
    NSData *data=nil;
    for(NSURL *root in roots){
        data=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:[path stringByAppendingPathExtension:@"hprop"]]
                                   options:NSDataReadingMappedIfSafe error:NULL];
        if(data)break;
    }
    RequireProp(data.length>=4&&!memcmp(data.bytes,"HPR5",4),path);
    NSMutableArray<LCPropPart *> *parts=[NSMutableArray arrayWithCapacity:2];
    NSUInteger cursor=4; float low[3]={INFINITY,INFINITY,INFINITY},high[3]={-INFINITY,-INFINITY,-INFINITY};
    while(cursor<data.length){
        RequireProp(parts.count<2,path);
        NSUInteger vertices=PropWord(data,&cursor,path),groups=PropWord(data,&cursor,path);
        RequireProp(vertices&&vertices<=65536&&groups&&groups<=finishes.count,path);
        NSMutableArray<NSNumber*> *counts=[NSMutableArray arrayWithCapacity:groups];
        NSMutableArray<SCNMaterial*> *materials=[NSMutableArray arrayWithCapacity:groups];
        NSUInteger total=0;
        for(NSUInteger i=0;i<groups;++i){
            NSNumber *slot=@(PropWord(data,&cursor,path));NSUInteger ix=PropWord(data,&cursor,path);
            RequireProp(ix&&ix%3==0&&finishes[slot]&&ix<=(NSUIntegerMax-total),path);
            [counts addObject:@(ix)];[materials addObject:finishes[slot]];total+=ix;
        }
        RequireProp(cursor<=data.length && vertices<=(data.length-cursor)/32,path);
        NSUInteger index=cursor+32*vertices;RequireProp(total<=(data.length-index)/2,path);
        NSUInteger colors=index+2*total;RequireProp(vertices<=data.length-colors,path);
        NSUInteger end=colors+vertices;RequireProp(end<=NSUIntegerMax-3,path);end=(end+3)&~(NSUInteger)3;
        RequireProp(end<=data.length,path);
        const uint8_t *base=data.bytes;
        for(NSUInteger i=0;i<vertices;i++){
            float v[3];memcpy(v,base+cursor+32*i,12);
            for(unsigned k=0;k<3;k++){RequireProp(isfinite(v[k]),path);low[k]=fminf(low[k],v[k]);high[k]=fmaxf(high[k],v[k]);}
        }
        NSMutableArray *elements=[NSMutableArray arrayWithCapacity:groups];
        for(NSNumber *c in counts){
            NSUInteger n=c.unsignedIntegerValue;
            for(NSUInteger j=0;j<n;++j){uint16_t ix;memcpy(&ix,base+index+2*j,2);RequireProp(ix<vertices,path);}
            NSData *indices=[data subdataWithRange:NSMakeRange(index,n*2)];
            [elements addObject:[SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                           primitiveCount:n/3 bytesPerIndex:2]];
            index+=n*2;
        }
        LCPropPart *part=[LCPropPart new];part.posOffset=cursor;part.visOffset=colors;part.vertices=vertices;
        part.materials=materials;part.elements=elements;[parts addObject:part];cursor=end;
    }
    RequireProp(parts.count>0,path);
    // Identical model-space grid for all draws and all LODs.
    MeshPropFrame frame={0};RequireProp(MeshPropFrameForBounds(low,high,&frame),path);
    RequireProp(device!=nil,path);
    NSMutableArray *models=[NSMutableArray arrayWithCapacity:parts.count];const uint8_t *base=data.bytes;
    // A real HPR near/far pair shares lifetime and lattice. Preserve both
    // geometry elements but allocate one Metal vertex buffer, not two 16 KiB
    // minimum driver allocations for small props.
    NSUInteger totalVertices=0;for(LCPropPart *p in parts)totalVertices+=p.vertices;
    id<MTLBuffer> buffer=[device newBufferWithLength:totalVertices*sizeof(MeshPropVertex) options:MTLResourceStorageModeShared];
    RequireProp(buffer!=nil,path);buffer.label=path;NSUInteger offset=0;
    for(LCPropPart *p in parts){
        MeshStaticPropStream *stream=[[MeshStaticPropStream alloc]initWithBuffer:buffer offset:offset vertices:base+p.posOffset
                       count:p.vertices visibility:base+p.visOffset frame:frame];
        RequireProp(stream!=nil,path);offset+=stream.byteLength;NSArray *sources=stream.sources;RequireProp(sources.count==4,path);
        SCNGeometry *g=[SCNGeometry geometryWithSources:sources elements:p.elements];
        MeshStaticPropBind(g,stream);
        simd_float3 a=stream.authoredLow*frame.ticks-stream.centerTicks,b=stream.authoredHigh*frame.ticks-stream.centerTicks;
        SCNVector3 lo=SCNVector3FromFloat3(a),hi=SCNVector3FromFloat3(b);[g setBoundingBoxMin:&lo max:&hi];
        for(SCNMaterial *m in p.materials)MeshStaticPropApplyUV(m.diffuse);
        g.name=[NSString stringWithFormat:@"%@#%lu",path,(unsigned long)models.count];
        g.materials=p.materials;[models addObject:g];
    }
    return models;
}
