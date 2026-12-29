#import "CityRender.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#import "../../buildings/src/LCBuilding.h"
#import "../../mesh/MeshPickableAttributes.h"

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

static NSData *PropAsset(NSArray<NSURL *> *roots,NSString *path) {
    NSData *data=nil;
    for(NSURL *root in roots){
        data=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:[path stringByAppendingPathExtension:@"hprop"]]
                                   options:NSDataReadingMappedIfSafe error:NULL];
        if(data)break;
    }
    RequireProp(data.length>=4&&!memcmp(data.bytes,"HPR5",4),path);
    return data;
}

// Inspect only the first level, whose vertex stream determines the native
// bounds. Never decode finishes or construct a scene object for a height.
float LCPropTop(NSArray<NSURL *> *roots,NSString *path) {
    NSData *data=PropAsset(roots,path);
    NSUInteger cursor=4;
    NSUInteger vertices=PropWord(data,&cursor,path),groups=PropWord(data,&cursor,path);
    RequireProp(vertices && vertices<=65536 && groups && groups<=(data.length-cursor)/8,path);
    cursor+=groups*8;
    RequireProp(vertices<=(data.length-cursor)/32,path);
    float top=-INFINITY;
    for (NSUInteger i=0;i<vertices;i++) {
        float y;
        memcpy(&y,(const uint8_t *)data.bytes+cursor+32*i+sizeof(float),sizeof(y));
        RequireProp(isfinite(y),path);
        top=fmaxf(top,y);
    }
    return top;
}

NSArray<SCNGeometry *> *LCPropModelsOnDevice(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes,id<MTLDevice> device) {
    NSData *data=PropAsset(roots,path);
    NSMutableArray<LCPropPart *> *parts=[NSMutableArray arrayWithCapacity:2];
    NSUInteger cursor=4;BOOL compact=(device!=nil);
    while(cursor<data.length){
        RequireProp(parts.count<2,path);
        NSUInteger vertices=PropWord(data,&cursor,path),groups=PropWord(data,&cursor,path);
        RequireProp(vertices&&vertices<=65536&&groups&&groups<=finishes.count,path);
        NSMutableArray<NSNumber*> *counts=[NSMutableArray arrayWithCapacity:groups];
        NSMutableArray<SCNMaterial*> *materials=[NSMutableArray arrayWithCapacity:groups];
        NSUInteger total=0;
        for(NSUInteger i=0;i<groups;++i){
            NSNumber *slot=@(PropWord(data,&cursor,path));NSUInteger ix=PropWord(data,&cursor,path);
            SCNMaterial *material=finishes[slot];
            RequireProp(ix&&ix%3==0&&material&&ix<=(NSUIntegerMax-total),path);
            LCUseVertexVisibility(material,NO);
            [counts addObject:@(ix)];[materials addObject:material];total+=ix;
        }
        RequireProp(cursor<=data.length && vertices<=(data.length-cursor)/32,path);
        NSUInteger index=cursor+32*vertices;RequireProp(total<=(data.length-index)/2,path);
        NSUInteger colors=index+2*total;RequireProp(vertices<=data.length-colors,path);
        NSUInteger end=colors+vertices;RequireProp(end<=NSUIntegerMax-3,path);end=(end+3)&~(NSUInteger)3;
        RequireProp(end<=data.length,path);
        const uint8_t *base=data.bytes;
        for(NSUInteger i=0;i<vertices;i++){
            float v[8];memcpy(v,base+cursor+32*i,32);
            for(NSUInteger j=0;j<8;j++)RequireProp(isfinite(v[j]),path);
            // Do not change the meaning of any out-of-range authored normal.
            for(NSUInteger j=3;j<6;j++)if(fabsf(v[j])>1.000001f)compact=NO;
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
    NSUInteger totalVertices=0;for(LCPropPart *p in parts)totalVertices+=p.vertices;
    const uint8_t *base=data.bytes;NSData *surface=nil;id<MTLBuffer>shading=nil;
    if(compact) {
        size_t bytes=totalVertices*sizeof(MeshPickableVertex);MeshPickableVertex *cpu=malloc(bytes);
        shading=[device newBufferWithLength:totalVertices*sizeof(MeshShadingVertex) options:MTLResourceStorageModeShared];
        if(!cpu||!shading){free(cpu);shading=nil;compact=NO;}
        else {
            shading.label=[@"HPR: normal and ambient visibility / " stringByAppendingString:path];
            MeshShadingVertex *gpu=shading.contents;NSUInteger first=0;
            for(LCPropPart *p in parts){
                for(NSUInteger j=0;j<p.vertices;j++){
                    const uint8_t *v=base+p.posOffset+j*32;float n[3];memcpy(n,v+12,12);
                    memcpy(cpu[first+j].xyz,v,12);memcpy(cpu[first+j].uv,v+24,8);
                    for(unsigned k=0;k<3;k++)gpu[first+j].normal[k]=(int8_t)lrintf(fmaxf(-1.f,fminf(1.f,n[k]))*127.f);
                    gpu[first+j].ambientVisibility=base[p.visOffset+j];
                }first+=p.vertices;
            }
            surface=[NSData dataWithBytesNoCopy:cpu length:bytes freeWhenDone:YES];
        }
    }
    NSMutableArray *models=[NSMutableArray arrayWithCapacity:parts.count];NSUInteger first=0;
    for(LCPropPart *p in parts){
        SCNGeometry *g=nil;
        if(compact)g=MeshPickableGeometry(surface,shading,first,p.vertices,p.elements);
        else {
            // Non-Metal inspection or a legacy file with non-unit source
            // normals: preserve its original semantics without an invented device.
            NSMutableArray *legacy=[NSMutableArray arrayWithCapacity:4];
            NSArray *meaning=@[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord];
            for(NSUInteger i=0;i<3;i++)[legacy addObject:[SCNGeometrySource geometrySourceWithData:data semantic:meaning[i] vectorCount:p.vertices floatComponents:YES componentsPerVector:i==2?2:3 bytesPerComponent:4 dataOffset:p.posOffset+12*i dataStride:32]];
            [legacy addObject:LCVertexAO([data subdataWithRange:NSMakeRange(p.visOffset,p.vertices)])];
            g=[SCNGeometry geometryWithSources:legacy elements:p.elements];
        }
        RequireProp(g!=nil,path);
        g.materials=p.materials;[models addObject:g];first+=p.vertices;
    }
    return models;
}
NSArray<SCNGeometry *> *LCPropModels(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes){
    return LCPropModelsOnDevice(roots,path,finishes,nil);
}
