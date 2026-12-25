#import "CitySectionAssets.h"
#import "../../buildings/scene-kit/LCScene.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *const LCSectionErrorDomain = @"CitySectionAsset";
static void SectionError(NSError **error,NSString *message) {
    if(error)*error=[NSError errorWithDomain:LCSectionErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey:message?:@"Invalid section asset"}];
}
static BOOL SectionCheck(BOOL okay,NSError **error,NSString *message) {
    if(!okay)SectionError(error,message);return okay;
}
static BOOL Dict(id value){return [value isKindOfClass:NSDictionary.class];}
static BOOL Array(id value){return [value isKindOfClass:NSArray.class];}
static BOOL String(id value){return [value isKindOfClass:NSString.class];}
static BOOL Integer(id value,NSUInteger upper){
    if(![value isKindOfClass:NSNumber.class]||CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID())return NO;
    double n=[value doubleValue];return isfinite(n)&&n>=0&&n<=upper&&floor(n)==n;
}
static BOOL SHAString(id value){if(!String(value)||[value length]!=64)return NO;return [value rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location==NSNotFound;}
static NSString *SHA(NSData *data){
    if(!data||data.length>UINT32_MAX)return nil;unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    char text[65];const char *hex="0123456789abcdef";for(int i=0;i<CC_SHA256_DIGEST_LENGTH;++i){text[i*2]=hex[hash[i]>>4];text[i*2+1]=hex[hash[i]&15];}text[64]=0;return [NSString stringWithUTF8String:text];
}
static BOOL BaseName(id value){return String(value)&&[value length]&&[value length]<180&&![value isEqual:@"."]&&![value isEqual:@".."]&&[value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\"]].location==NSNotFound;}
static NSURL *SafeChild(NSURL *directory,id file){
    if(!BaseName(file))return nil;NSURL *url=[directory URLByAppendingPathComponent:file];
    NSString *base=directory.URLByResolvingSymlinksInPath.path.stringByStandardizingPath;
    NSString *actual=url.URLByResolvingSymlinksInPath.path.stringByStandardizingPath;
    return [actual hasPrefix:[base stringByAppendingString:@"/"]]?url:nil;
}
static NSData *Verified(NSURL *directory,id file,id hash,NSUInteger maximum,NSError **error){
    NSURL *url=SafeChild(directory,file);
    if(!SectionCheck(url&&SHAString(hash),error,@"Invalid section asset path/hash"))return nil;
    NSNumber *size=nil;if(![url getResourceValue:&size forKey:NSURLFileSizeKey error:error])return nil;
    if(!SectionCheck(size&&size.unsignedLongLongValue<=maximum,error,[NSString stringWithFormat:@"Oversize section asset %@",file]))return nil;
    NSData *data=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    if(!SectionCheck(data&&[SHA(data) isEqual:hash],error,[NSString stringWithFormat:@"Section digest mismatch %@",file]))return nil;
    return data;
}
static NSDictionary *ReadJSON(NSURL *url,NSError **error){
    NSNumber *size=nil;if(![url getResourceValue:&size forKey:NSURLFileSizeKey error:error])return nil;
    if(!SectionCheck(size&&size.unsignedLongLongValue<=4*1024*1024,error,@"Oversize section metadata"))return nil;
    NSData *data=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    id doc=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:error]:nil;
    return SectionCheck(Dict(doc),error,@"Invalid section metadata")?doc:nil;
}
static BOOL Vec(id value,simd_float3 *out){
    if(!Array(value)||[value count]!=3)return NO;simd_float3 v=0;
    for(int i=0;i<3;++i){id n=value[i];if(![n isKindOfClass:NSNumber.class]||!isfinite([n floatValue]))return NO;v[i]=[n floatValue];}
    *out=v;return YES;
}
static NSArray<NSString *> *Streams(void){return @[@"ground-base",@"ground-detail",@"building-shell",@"building-upper",@"building-street"];}
static NSString *PaletteFor(NSString *stream){return [stream hasPrefix:@"ground-"]?@"street":@"building";}
static BOOL ShadowFor(NSString *stream){return ![stream isEqual:@"ground-base"];}
static BOOL DecalFor(NSString *stream,NSInteger slot){return [stream isEqual:@"building-shell"]&&slot==LCMeshStreetArt;}
static NSArray<SCNMaterial *> *Palette(NSString *stream,NSArray<SCNMaterial *> *street,NSArray<SCNMaterial *> *building){return [PaletteFor(stream) isEqual:@"street"]?street:building;}
static NSString *Shader(NSString *stream,NSUInteger slot){return [NSString stringWithFormat:@"textures/city-section/%@-slot-%03lu",stream,(unsigned long)slot];}

@interface LCCitySectionVariant ()
@property(nonatomic) NSInteger key;
@property(nonatomic) NSArray<NSNumber *> *levels;
@property(nonatomic) NSDictionary *manifest;
@property(nonatomic) NSURL *directory;
@end
@implementation LCCitySectionVariant
- (BOOL)matchesPlans:(NSArray<LCRegionalBuilding *> *)plans levels:(NSArray<NSNumber *> *)levels {
    if(![levels isEqual:_levels]||plans.count!=_levels.count)return NO;
    NSArray *rows=_manifest[@"plans"];
    for(NSUInteger i=0;i<plans.count;++i){LCRegionalBuilding *p=plans[i];NSDictionary *r=rows[i];simd_float3 low,high;NSArray *bounds=r[@"bounds"];
        if(!Array(bounds)||bounds.count!=2||!Vec(bounds[0],&low)||!Vec(bounds[1],&high)||!simd_all(low==p.low)||!simd_all(high==p.high)||[r[@"seed"] integerValue]!=p.seed||[r[@"use"] integerValue]!=p.use||[r[@"open"] boolValue]!=p.open||[r[@"walls"] unsignedIntegerValue]!=p.walls.count)return NO;
    }return YES;
}
@end
@interface LCCookedCitySection ()
@property(nonatomic) LCCitySectionVariant *variant;
@property(nonatomic) SCNNode *terrain,*buildings,*detail;
@property(nonatomic) id<WorldRenderer> renderer;
@property(nonatomic) NSUInteger selectedTriangles,residualTriangles,originalTriangles;
@end
@implementation LCCookedCitySection
@end

@interface LCCitySectionCatalogue ()
@property(nonatomic) NSDictionary<NSNumber *,LCCitySectionVariant *> *variants;
@property(nonatomic) NSArray<NSNumber *> *keys;
@property(nonatomic) id<WorldRenderLoaderV1> loader;
@end
@implementation LCCitySectionCatalogue
- (instancetype)initWithCity:(LCCityMap *)city loader:(id<WorldRenderLoaderV1>)loader error:(NSError **)error {
    if(!loader)return nil;
    NSURL *directory=[city.directory URLByAppendingPathComponent:@"sections" isDirectory:YES],*catalog=[directory URLByAppendingPathComponent:@"catalog.json"];
    if(![NSFileManager.defaultManager fileExistsAtPath:catalog.path])return nil;
    NSDictionary *doc=ReadJSON(catalog,error);if(!doc)return nil;
    NSDictionary *source=doc[@"source"],*entries=doc[@"sections"];
    if(!SectionCheck([doc[@"schema"] isEqual:@1]&&[doc[@"geometryABI"] isEqual:@(LCCitySectionGeometryABI)]&&[doc[@"shaderNamespace"] isEqual:@"city-section"]&&Dict(source)&&Dict(entries)&&entries.count&&entries.count<=LCSurveyGridCount(city.grid)&&SHAString(doc[@"sourceAggregateSHA256"]),error,@"Incompatible section catalogue ABI or shape"))return nil;
    NSDictionary *packets=source[@"mapPacketSHA256"];NSArray *required=@[@"activity.json",@"buildings.bin",@"buildings.plan",@"layout.json",@"routes.json",@"terrain.plan",@"traffic.bin",@"world.bin"];
    if(!SectionCheck(Dict(packets)&&packets.count==required.count&&String(source[@"nativeRevision"])&&SHAString(source[@"buildingCatalogueSHA256"])&&SHAString(source[@"districtArtSHA256"]),error,@"Incomplete section source identity"))return nil;
    for(NSString *name in required)@autoreleasepool{if(!Verified(city.directory,name,packets[name],64*1024*1024,error))return nil;}
    @autoreleasepool{NSURL *catalogueURL=LCBuildingTextureFile(@"catalog.json"),*artURL=LCBuildingTextureFile(@"district-art.json");if(!SectionCheck(catalogueURL&&artURL,error,@"Section source material catalogue missing"))return nil;NSData *catalogue=[NSData dataWithContentsOfURL:catalogueURL options:NSDataReadingMappedIfSafe error:error],*art=[NSData dataWithContentsOfURL:artURL options:NSDataReadingMappedIfSafe error:error];if(!SectionCheck([SHA(catalogue) isEqual:source[@"buildingCatalogueSHA256"]]&&[SHA(art) isEqual:source[@"districtArtSHA256"]],error,@"Section source material catalogue changed"))return nil;}
    NSMutableDictionary *variants=[NSMutableDictionary dictionary];LCSurveyGrid grid=city.grid;
    for(NSString *text in entries)@autoreleasepool{
        NSInteger key=text.integerValue;NSDictionary *entry=entries[text];
        if(!SectionCheck(String(text)&&[text isEqual:[@(key) stringValue]]&&key>=0&&key<LCSurveyGridCount(grid)&&Dict(entry),error,@"Invalid section owner key"))return nil;
        // Coastal/horizon geometry currently derives a secondary extension from
        // the complete terrain vertex stream. It must remain native until the
        // cook explicitly includes that extension in the complete asset.
        NSInteger x=key%grid.columns,z=key/grid.columns;if(!SectionCheck(x>0&&z>0&&x+1<grid.columns&&z+1<grid.rows,error,@"Boundary section must include authored horizon"))return nil;
        NSURL *sub=SafeChild(directory,text);NSString *path=[text stringByAppendingPathComponent:@"section.json"];
        if(!SectionCheck(sub&&[entry[@"manifest"] isEqual:path],error,@"Invalid section manifest location"))return nil;
        NSData *bytes=Verified(sub,@"section.json",entry[@"sha256"],4*1024*1024,error);if(!bytes)return nil;
        NSDictionary *m=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:error];
        if(!SectionCheck(Dict(m)&&[m[@"schema"] isEqual:@1]&&[m[@"geometryABI"] isEqual:@(LCCitySectionGeometryABI)]&&[m[@"key"] isEqual:@(key)]&&[m[@"lighting"] isEqual:@"authored-vertex"]&&[m[@"source"] isEqual:source]&&[m[@"sourceAggregateSHA256"] isEqual:doc[@"sourceAggregateSHA256"]]&&[m[@"retainedBalconies"] isKindOfClass:NSNumber.class]&&![m[@"retainedBalconies"] boolValue],error,@"Incompatible section manifest source or unsupported balconies"))return nil;
        simd_float3 origin,lo,hi;NSArray *bounds=m[@"bounds"];simd_float2 expected=city.low+(simd_float2){x,z}*100;
        if(!SectionCheck(Vec(m[@"origin"],&origin)&&simd_all(origin.xz==expected)&&origin.y==0&&Array(bounds)&&bounds.count==2&&Vec(bounds[0],&lo)&&Vec(bounds[1],&hi)&&simd_all(lo.xz==expected)&&simd_all(hi.xz==expected+100)&&hi.y>=lo.y,error,@"Section owner placement mismatch"))return nil;
        NSArray *plans=m[@"plans"];NSMutableArray *levels=[NSMutableArray array];if(!SectionCheck(Array(plans)&&plans.count,error,@"Missing section building variant"))return nil;
        for(NSDictionary *row in plans){if(!SectionCheck(Dict(row)&&Integer(row[@"level"],LCBuildingDetailClose)&&[row[@"seed"] isKindOfClass:NSNumber.class]&&Integer(row[@"use"],UINT16_MAX)&&Integer(row[@"walls"],UINT16_MAX),error,@"Malformed section LOD plan"))return nil;[levels addObject:row[@"level"]];}
        LCCitySectionVariant *variant=[LCCitySectionVariant new];variant.key=key;variant.levels=levels.copy;variant.directory=sub;variant.manifest=m;variants[@(key)]=variant;
    }
    if((self=[super init])){_variants=variants.copy;_keys=[_variants.allKeys sortedArrayUsingSelector:@selector(compare:)];_loader=loader;}return self;
}
- (LCCitySectionVariant *)variantForKey:(NSInteger)key{return _variants[@(key)];}

static BOOL AllFinite(NSData *data){const float *values=data.bytes;for(NSUInteger i=0;i<data.length/sizeof(float);++i)if(!isfinite(values[i]))return NO;return YES;}
static LCMesh *ResidualMesh(NSURL *directory,NSDictionary *row,NSUInteger paletteCount,NSError **error){
    NSArray *groups=row[@"groups"];NSUInteger count=[row[@"vertexCount"] unsignedIntegerValue];
    if(!count)return nil;
    NSData *verts=Verified(directory,row[@"vertices"],row[@"verticesSHA256"],64*1024*1024,error),*colors=Verified(directory,row[@"colors"],row[@"colorsSHA256"],64*1024*1024,error);
    if(!SectionCheck(verts.length==count*LCMeshStride&&colors.length==count*4*sizeof(float)&&AllFinite(verts)&&AllFinite(colors),error,@"Invalid residual vertex payload"))return nil;
    NSMutableData *used=[NSMutableData dataWithLength:count];uint8_t *marks=used.mutableBytes;NSMutableArray *decoded=[NSMutableArray arrayWithCapacity:groups.count];NSUInteger triangleSum=0;
    for(NSDictionary *g in groups)@autoreleasepool{
        NSUInteger slot=[g[@"slot"] unsignedIntegerValue],triangles=[g[@"triangles"] unsignedIntegerValue];
        if(!SectionCheck(slot<paletteCount&&triangles>0&&triangles<=UINT32_MAX/12,error,@"Invalid residual group slot/count"))return nil;
        NSData *indices=Verified(directory,g[@"indices"],g[@"sha256"],64*1024*1024,error);
        if(!SectionCheck(indices.length==triangles*3*sizeof(uint32_t),error,@"Residual index payload length changed"))return nil;
        const uint32_t *p=indices.bytes;
        for(NSUInteger i=0;i<triangles*3;++i){uint32_t index=CFSwapInt32LittleToHost(p[i]);if(!SectionCheck(index<count,error,@"Residual index outside compact vertex stream"))return nil;marks[index]=1;}
        [decoded addObject:[[LCMeshGroup alloc]initWithSlot:slot indices:indices]];triangleSum+=triangles;
    }
    if(!SectionCheck(triangleSum==[row[@"triangles"] unsignedIntegerValue],error,@"Residual triangle count mismatch"))return nil;
    for(NSUInteger i=0;i<count;++i)if(!SectionCheck(marks[i],error,@"Residual contains unused original vertex records"))return nil;
    return [[LCMesh alloc]initWithVertices:verts colors:colors groups:decoded];
}
static BOOL AscendingSlots(id values,NSUInteger paletteCount){
    if(!Array(values))return NO;NSInteger previous=-1;for(NSNumber *slot in values){if(!Integer(slot,paletteCount-1)||slot.integerValue<=previous)return NO;previous=slot.integerValue;}return YES;
}
- (LCCookedCitySection *)prepare:(LCCitySectionVariant *)variant streetPalette:(NSArray<SCNMaterial *> *)street buildingPalette:(NSArray<SCNMaterial *> *)building error:(NSError **)error {
    @autoreleasepool {
        if(!SectionCheck(variant&&_variants[@(variant.key)]==variant&&street.count&&building.count,error,@"Unknown section variant or palette"))return nil;
        NSDictionary *m=variant.manifest,*bsp=m[@"bsp"];NSArray *bindings=m[@"selectedBindings"],*streams=m[@"residualStreams"],*order=m[@"materialOrder"];
        if(!SectionCheck(Dict(bsp)&&Array(bindings)&&bindings.count&&Array(streams)&&Array(order)&&order.count==streams.count&&Integer(m[@"selectedTriangles"],UINT32_MAX/12)&&Integer(m[@"retainedTriangles"],UINT32_MAX/12)&&Integer(m[@"originalTriangles"],UINT32_MAX/12)&&Integer(m[@"residualVertexCount"],UINT32_MAX/LCMeshStride)&&Integer(m[@"originalVertexCount"],UINT32_MAX/LCMeshStride)&&Integer(bsp[@"triangles"],UINT32_MAX/12)&&Integer(bsp[@"materials"],UINT16_MAX)&&Integer(bsp[@"bytes"],64*1024*1024),error,@"Invalid section asset counts"))return nil;
        NSUInteger selected=[m[@"selectedTriangles"] unsignedIntegerValue],retained=[m[@"retainedTriangles"] unsignedIntegerValue],original=[m[@"originalTriangles"] unsignedIntegerValue];
        if(!SectionCheck(selected&&selected+retained==original&&selected==[bsp[@"triangles"] unsignedIntegerValue]&&bindings.count==[bsp[@"materials"] unsignedIntegerValue],error,@"Section source triangle partition mismatch"))return nil;
        NSMutableDictionary<NSString *,NSDictionary *> *shaderRows=[NSMutableDictionary dictionary];NSMutableDictionary<NSString *,NSMutableSet *> *selectedSlots=[NSMutableDictionary dictionary];NSMutableDictionary<NSString *,SCNMaterial *> *materials=[NSMutableDictionary dictionary];NSUInteger selectedSum=0;
        for(NSDictionary *row in bindings){NSString *stream=Dict(row)?row[@"stream"]:nil;if(!SectionCheck(String(stream)&&[Streams() containsObject:stream],error,@"Unknown selected section stream"))return nil;NSArray *palette=Palette(stream,street,building);NSNumber *slot=row[@"slot"];
            if(!SectionCheck([row[@"palette"] isEqual:PaletteFor(stream)]&&Integer(slot,palette.count-1)&&Integer(row[@"triangles"],UINT32_MAX/12)&&[row[@"triangles"] unsignedIntegerValue]>0&&[row[@"castsShadow"] isEqual:@(ShadowFor(stream))]&&[row[@"renderingOrder"] isEqual:@0]&&[row[@"categoryBitMask"] isEqual:@1]&&SHAString(row[@"sourceIndexSHA256"])&&!DecalFor(stream,slot.integerValue),error,@"Unsupported selected section material policy"))return nil;
            NSString *shader=Shader(stream,slot.unsignedIntegerValue);if(!SectionCheck([row[@"shader"] isEqual:shader]&&!shaderRows[shader],error,@"Duplicate or altered section shader"))return nil;
            shaderRows[shader]=row;materials[shader]=palette[slot.unsignedIntegerValue];if(!selectedSlots[stream])selectedSlots[stream]=[NSMutableSet set];[selectedSlots[stream] addObject:slot];selectedSum+=[row[@"triangles"] unsignedIntegerValue];
        }
        if(!SectionCheck(selectedSum==selected,error,@"Selected shader triangle counts changed"))return nil;
        NSMutableDictionary<NSString *,LCMesh *> *residual=[NSMutableDictionary dictionary];NSMutableSet *seenStreams=[NSMutableSet set];NSUInteger residualSum=0,vertexSum=0;
        for(NSUInteger index=0;index<streams.count;++index)@autoreleasepool{
            NSDictionary *row=streams[index],*layout=order[index];NSString *stream=Dict(row)?row[@"id"]:nil;
            if(!SectionCheck(String(stream)&&[Streams() containsObject:stream]&&![seenStreams containsObject:stream]&&Dict(layout)&&[layout[@"stream"] isEqual:stream]&&[layout[@"palette"] isEqual:PaletteFor(stream)]&&[row[@"palette"] isEqual:PaletteFor(stream)]&&[row[@"role"] isEqual:([stream hasPrefix:@"ground-"]?@"ground":@"shell")]&&[row[@"castsShadow"] isEqual:@(ShadowFor(stream))]&&Array(row[@"groups"])&&Integer(row[@"vertexCount"],UINT32_MAX/LCMeshStride)&&Integer(row[@"triangles"],UINT32_MAX/12)&&Integer(row[@"sharedSourceVertices"],UINT32_MAX),error,@"Incompatible residual stream policy"))return nil;
            NSUInteger paletteCount=Palette(stream,street,building).count;NSArray *originalSlots=layout[@"originalSlots"],*retainedSlots=layout[@"retainedSlots"],*bakedSlots=layout[@"selectedSlots"];
            if(!SectionCheck(AscendingSlots(originalSlots,paletteCount)&&AscendingSlots(retainedSlots,paletteCount)&&AscendingSlots(bakedSlots,paletteCount),error,@"Invalid source material slot order"))return nil;
            NSMutableSet *combined=[NSMutableSet setWithArray:retainedSlots];NSSet *baked=[NSSet setWithArray:bakedSlots];if(!SectionCheck(![combined intersectsSet:baked]&&[baked isEqual:selectedSlots[stream]?:[NSSet set]],error,@"Selected/residual material overlap"))return nil;[combined unionSet:baked];if(!SectionCheck([combined isEqual:[NSSet setWithArray:originalSlots]],error,@"Missing original material slots"))return nil;
            NSArray *groups=row[@"groups"];NSMutableArray *actualRetained=[NSMutableArray array];NSUInteger streamTriangles=0;
            for(NSDictionary *g in groups){NSNumber *slot=Dict(g)?g[@"slot"]:nil;if(!SectionCheck(Integer(slot,paletteCount-1)&&Integer(g[@"triangles"],UINT32_MAX/12)&&[g[@"triangles"] unsignedIntegerValue]>0&&SHAString(g[@"sourceIndexSHA256"])&&String(g[@"reason"]),error,@"Invalid retained group metadata"))return nil;
                BOOL decal=DecalFor(stream,slot.integerValue);if(!SectionCheck([g[@"decal"] isEqual:@(decal)]&&[g[@"castsShadow"] isEqual:@(ShadowFor(stream)&&!decal)]&&[g[@"renderingOrder"] isEqual:@(decal?2:0)]&&[g[@"categoryBitMask"] isEqual:@1],error,@"Retained group draw policy differs from native"))return nil;[actualRetained addObject:slot];streamTriangles+=[g[@"triangles"] unsignedIntegerValue];}
            NSUInteger vertexCount=[row[@"vertexCount"] unsignedIntegerValue];if(!SectionCheck([actualRetained isEqual:retainedSlots]&&streamTriangles==[row[@"triangles"] unsignedIntegerValue]&&((vertexCount>0)==(streamTriangles>0)),error,@"Residual stream ordering/count mismatch"))return nil;
            if(vertexCount){LCMesh *mesh=ResidualMesh(variant.directory,row,paletteCount,error);if(!mesh)return nil;residual[stream]=mesh;}
            else if(!SectionCheck(!row[@"vertices"]&&!row[@"colors"],error,@"Empty residual must not carry an original vertex stream"))return nil;
            residualSum+=streamTriangles;vertexSum+=vertexCount;[seenStreams addObject:stream];
        }
        if(!SectionCheck([seenStreams containsObject:@"ground-base"]&&[[NSSet setWithArray:selectedSlots.allKeys] isSubsetOfSet:seenStreams]&&residualSum==retained&&vertexSum==[m[@"residualVertexCount"] unsignedIntegerValue]&&vertexSum<=[m[@"originalVertexCount"] unsignedIntegerValue],error,@"Incomplete compact residual partition"))return nil;
        NSData *bspData=Verified(variant.directory,bsp[@"file"],bsp[@"sha256"],64*1024*1024,error);if(!SectionCheck(bspData&&bspData.length==[bsp[@"bytes"] unsignedIntegerValue],error,@"Invalid cooked BSP packet"))return nil;
        NSURL *url=SafeChild(variant.directory,bsp[@"file"]);
        id<WorldRenderer> renderer=[_loader loadRendererAtURL:url unitsPerMeter:32 lighting:WorldRenderLightingAuthoredVertex materials:^SCNMaterial *(NSString *name,CGSize *size){if(size)*size=CGSizeMake(1,1);return materials[name];} error:error];
        if(!SectionCheck(renderer&&renderer.node&&!renderer.node.parentNode,error,@"Authored BSP renderer rejected the complete section"))return nil;
        NSMutableDictionary<NSString *,NSNumber *> *actual=[NSMutableDictionary dictionary];NSUInteger actualTriangles=0;BOOL valid=YES;
        for(SCNNode *node in [renderer.node childNodesPassingTest:^BOOL(SCNNode *n,BOOL *stop){return n.geometry!=nil;}]){
            NSDictionary *row=shaderRows[node.name];if(!row){valid=NO;break;}SCNMaterial *material=materials[node.name];for(SCNMaterial *m in node.geometry.materials)if(m!=material)valid=NO;
            if(!valid)break;NSUInteger triangles=0;for(SCNGeometryElement *e in node.geometry.geometryElements){if(e.primitiveType!=SCNGeometryPrimitiveTypeTriangles)valid=NO;triangles+=e.primitiveCount;}
            actual[node.name]=@([actual[node.name] unsignedIntegerValue]+triangles);actualTriangles+=triangles;node.castsShadow=[row[@"castsShadow"] boolValue];node.renderingOrder=[row[@"renderingOrder"] integerValue];node.categoryBitMask=[row[@"categoryBitMask"] unsignedIntegerValue];if(node.hidden)valid=NO;
        }
        if(!SectionCheck(valid&&actual.count==shaderRows.count&&actualTriangles==selected,error,@"Cooked BSP material/triangle bindings differ from source"))return nil;
        for(NSString *shader in shaderRows)if(!SectionCheck([actual[shader] isEqual:shaderRows[shader][@"triangles"]],error,@"Cooked BSP lost an exact source group"))return nil;
        simd_float3 origin;Vec(m[@"origin"],&origin);renderer.node.simdPosition=origin;renderer.node.name=[NSString stringWithFormat:@"CookedCitySection:%ld",(long)variant.key];
        // Construct exact host residual nodes only. The original source groups
        // are absent from this package, so selected LCMesh cannot be rebuilt.
        SCNNode *terrain=LCSceneMeshNode(residual[@"ground-base"],street)?:SCNNode.node;terrain.name=@"CityMap:terrain";terrain.castsShadow=NO;
        SCNNode *detail=LCSceneMeshNode(residual[@"ground-detail"],street);SCNNode *buildings=SCNNode.node;buildings.name=@"CityMap:buildings";
        LCSceneInstallBuildingMeshes(residual[@"building-shell"],residual[@"building-upper"],residual[@"building-street"],nil,buildings,building);
        [terrain addChildNode:renderer.node];
        LCCookedCitySection *owner=[LCCookedCitySection new];owner.variant=variant;owner.terrain=terrain;owner.detail=detail;owner.buildings=buildings;owner.renderer=renderer;owner.selectedTriangles=selected;owner.residualTriangles=retained;owner.originalTriangles=original;return owner;
    }
}
@end
