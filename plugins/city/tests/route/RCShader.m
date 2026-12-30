#import "Route.h"

@implementation RCSurface
@end

@implementation RCProgram
@end

#ifndef RC_DIRECT
static NSString *Body(NSString *source,NSMutableArray *maps,NSMutableArray *values,
                      NSMutableString *declarations,NSMutableString *bindings,NSMutableString *varyings) {
    if (!source.length) return @"";
    NSRange start=[source rangeOfString:@"#pragma body"];
    if (start.location==NSNotFound) return source;
    NSString *section=@"";
    for (NSString *raw in [[source substringToIndex:start.location] componentsSeparatedByString:@"\n"]) {
        NSString *line=[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!line.length || [line hasPrefix:@"//"]) continue;
        if ([line hasPrefix:@"#pragma"]) { section=line; continue; }
        if ([section isEqual:@"#pragma varyings"]) { [varyings appendFormat:@"%@\n",line]; continue; }
        for (NSString *field in [line componentsSeparatedByString:@";"]) {
            NSString *decl=[field stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!decl.length || [decl hasPrefix:@"//"]) continue;
            NSArray *tokens=[decl componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            NSString *type=tokens.firstObject,*name=tokens.lastObject;
            if ([type hasPrefix:@"texture"]) {
                if ([maps containsObject:name]) continue;
                [declarations appendFormat:@", %@ [[texture(%lu)]]",decl,(unsigned long)maps.count+2];
                [maps addObject:name];
            } else {
                if ([values containsObject:name]) continue;
                NSString *channels=@{@"float":@"x",@"float2":@"xy",@"float3":@"xyz",@"float4":@"xyzw"}[type];
                if (!channels || values.count>=12) [NSException raise:@"CityMaterial" format:@"Unsupported shader field %@",decl];
                [bindings appendFormat:@"%@=mat.args[%lu].%@;\n",decl,(unsigned long)values.count,channels];
                [values addObject:name];
            }
        }
    }
    return [source substringFromIndex:NSMaxRange(start)];
}

static NSString *ReplaceToken(NSString *source,NSString *token,NSString *replacement) {
    NSString *pattern=[NSString stringWithFormat:@"\\b%@\\b",[NSRegularExpression escapedPatternForString:token]];
    NSRegularExpression *regex=[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    return [regex stringByReplacingMatchesInString:source options:0 range:NSMakeRange(0,source.length) withTemplate:replacement];
}

// The cooker emits a single declaration of each stage interface. Abort on
// template drift before computing any substring based on a missing marker.
static NSRange RCShaderMarker(NSString *source,NSString *marker,NSUInteger start) {
    NSRange r=[source rangeOfString:marker options:0 range:NSMakeRange(start,source.length-start)];
    if (r.location==NSNotFound)
        [NSException raise:@"CityMaterial" format:@"Missing Metal template marker %@",marker];
    return r;
}

static uint16_t InternStage(NSMutableArray *entries,id key) {
    NSUInteger i=[entries indexOfObject:key];
    if (i==NSNotFound) {
        i=entries.count;
        if (i>=UINT16_MAX) [NSException raise:@"CityMaterial" format:@"Too many offline shader functions"];
        [entries addObject:key];
    }
    return (uint16_t)i;
}

@implementation RCShader
+ (RCProgram *)layoutForModifiers:(NSDictionary *)modifiers {
    RCProgram *layout=[RCProgram new];
    NSMutableArray *maps=[NSMutableArray array],*values=[NSMutableArray array];
    for (NSString *stage in @[@"geometry",@"surface",@"lighting",@"fragment"])
        Body(modifiers[stage],maps,values,nil,nil,nil);
    layout->maps=maps; layout->values=values;
    return layout;
}

+ (NSData *)writeLibrarySource:(NSString *)path materials:(NSArray<NSDictionary *> *)materials {
    NSString *base=[NSString stringWithContentsOfFile:@"plugins/city/tests/route/City.metal" encoding:NSUTF8StringEncoding error:NULL];
    NSString *cutout=[NSString stringWithContentsOfFile:@"plugins/city/tests/route/Cutout.metal" encoding:NSUTF8StringEncoding error:NULL];
    NSString *packed=[NSString stringWithContentsOfFile:@"plugins/city/tests/route/Packed.metal" encoding:NSUTF8StringEncoding error:NULL];
    if (!base.length || !cutout.length || !packed.length) [NSException raise:@"CityMaterial" format:@"Missing offline Metal template"];

    NSRange rasterStart=RCShaderMarker(base,@"struct Raster {",0);
    NSRange rasterClose=RCShaderMarker(base,@"};",NSMaxRange(rasterStart));
    NSRange vertexStart=RCShaderMarker(base,@"#ifdef RC_DIRECT",NSMaxRange(rasterClose));
    NSRange helperStart=RCShaderMarker(base,@"static float sunVisibility",NSMaxRange(vertexStart));
    NSRange pixelStart=RCShaderMarker(base,@"fragment CityPixel cityPixel",NSMaxRange(helperStart));
    NSString *common=[base substringToIndex:rasterStart.location];
    NSString *rasterTemplate=[base substringWithRange:NSMakeRange(rasterStart.location,NSMaxRange(rasterClose)-rasterStart.location)];
    NSString *declarations=[base substringWithRange:NSMakeRange(NSMaxRange(rasterClose),vertexStart.location-NSMaxRange(rasterClose))];
    NSString *vertexTemplate=[base substringWithRange:NSMakeRange(vertexStart.location,helperStart.location-vertexStart.location)];
    NSString *helpers=[base substringWithRange:NSMakeRange(helperStart.location,pixelStart.location-helperStart.location)];
    NSString *pixelTemplate=[base substringFromIndex:pixelStart.location];

    NSMutableArray<NSDictionary *> *vertices=[NSMutableArray array],*pixels=[NSMutableArray array];
    NSMutableArray<NSString *> *rasters=[NSMutableArray array],*cutouts=[NSMutableArray array];
    NSMutableData *data=[NSMutableData dataWithLength:materials.count*sizeof(RCPFunctions)];
    RCPFunctions *records=data.mutableBytes;
    for (NSUInteger i=0;i<materials.count;i++) {
        NSDictionary *recipe=materials[i],*mods=recipe[@"stages"] ?: @{};
        NSMutableString *textures=[NSMutableString string],*bindings=[NSMutableString string],*varyings=[NSMutableString string];
        NSMutableArray *maps=[NSMutableArray array],*values=[NSMutableArray array];
        NSString *bodies[4]; NSArray *stages=@[@"geometry",@"surface",@"lighting",@"fragment"];
        for(NSUInteger j=0;j<4;j++) {
            bodies[j]=Body(mods[stages[j]],maps,values,textures,bindings,varyings);
            if(!bodies[j].length && j==2) bodies[j]=@"_lightingContribution.diffuse+=saturate(dot(_surface.normal,_light.direction))*_light.intensity.rgb*(k==0 ? shade : 1.f);";
        }
        NSNumber *raster=@(InternStage(rasters,varyings));
        uint16_t vi=InternStage(vertices,@{@"geometry":bodies[0],@"raster":raster});
        uint16_t pi=InternStage(pixels,@{@"raster":raster,@"surface":bodies[1],@"lighting":bodies[2],
            @"fragment":bodies[3],@"textures":textures,@"bindings":bindings});
        uint16_t ci=[bodies[3] containsString:@"discard_fragment"] ? InternStage(cutouts,bodies[3]) : UINT16_MAX;
        records[i]=(RCPFunctions){vi,pi,ci};
    }

    NSMutableString *out=[NSMutableString stringWithFormat:@"#define RC_DIRECT 1\n%@\n%@\n",packed,common];
    for (NSUInteger i=0;i<rasters.count;i++) {
        NSString *name=[NSString stringWithFormat:@"Raster%lu",(unsigned long)i];
        NSString *body=ReplaceToken(rasterTemplate,@"Raster",name);
        [out appendFormat:@"\n%@\n",[body stringByReplacingOccurrencesOfString:@"// @varyings" withString:rasters[i]]];
    }
    [out appendString:declarations];
    [out appendString:helpers];
    for(NSUInteger vi=0;vi<vertices.count;vi++) {
        NSString *source=ReplaceToken(vertexTemplate,@"Raster",[NSString stringWithFormat:@"Raster%@",vertices[vi][@"raster"]]);
        source=ReplaceToken(source,@"cityVertex",[NSString stringWithFormat:@"cityVertex%lu",(unsigned long)vi]);
        [out appendFormat:@"\n%@\n",[source stringByReplacingOccurrencesOfString:@"// @geometry" withString:vertices[vi][@"geometry"]]];
    }
    for(NSUInteger pi=0;pi<pixels.count;pi++) {
        NSDictionary *entry=pixels[pi];
        NSString *source=ReplaceToken(pixelTemplate,@"Raster",[NSString stringWithFormat:@"Raster%@",entry[@"raster"]]);
        source=ReplaceToken(source,@"cityPixel",[NSString stringWithFormat:@"cityPixel%lu",(unsigned long)pi]);
        source=[source stringByReplacingOccurrencesOfString:@"// @surface" withString:entry[@"surface"]];
        source=[source stringByReplacingOccurrencesOfString:@"// @lighting" withString:entry[@"lighting"]];
        source=[source stringByReplacingOccurrencesOfString:@"// @fragment" withString:entry[@"fragment"]];
        source=[source stringByReplacingOccurrencesOfString:@"/* @maps */" withString:entry[@"textures"]];
        source=[source stringByReplacingOccurrencesOfString:@"// @uniforms" withString:entry[@"bindings"]];
        [out appendFormat:@"\n%@\n",source];
    }
    NSUInteger split=RCShaderMarker(cutout,@"fragment void cutoutPixel",0).location;
    NSString *cutoutVertex=[cutout substringToIndex:split];
    [out appendFormat:@"\n%@\n",cutoutVertex];
    NSString *cutoutPixel=[cutout substringFromIndex:split];
    for(NSUInteger ci=0;ci<cutouts.count;ci++) {
        NSString *source=ReplaceToken(cutoutPixel,@"cutoutPixel",[NSString stringWithFormat:@"cutoutPixel%lu",(unsigned long)ci]);
        source=[source stringByReplacingOccurrencesOfString:@"// @fragment" withString:cutouts[ci]];
        [out appendFormat:@"\n%@\n",source];
    }
    NSError *error=nil;
    if(![out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error])
        [NSException raise:@"CityMaterial" format:@"Cannot write offline shader source: %@",error.localizedDescription];
    return data;
}

+ (RCProgram *)compileDevice:(id<MTLDevice>)device base:(NSString *)base modifiers:(NSDictionary<NSString *,NSString *> *)modifiers blend:(BOOL)blend label:(NSString *)label {
    NSMutableString *source=[base mutableCopy],*textures=[NSMutableString string],*bindings=[NSMutableString string],*varyings=[NSMutableString string];
    NSMutableArray *maps=[NSMutableArray array],*values=[NSMutableArray array];
    NSString *fragment=modifiers[@"fragment"] ?: @""; BOOL alphaTest=[fragment containsString:@"discard_fragment"];
    if(alphaTest) [source appendString:[NSString stringWithContentsOfFile:@"plugins/city/tests/route/Cutout.metal" encoding:NSUTF8StringEncoding error:NULL] ?: @""];
    NSArray *stages=@[@"geometry",@"surface",@"lighting",@"fragment"],*tokens=@[@"// @geometry",@"// @surface",@"// @lighting",@"// @fragment"];
    for(NSUInteger i=0;i<stages.count;i++) {
        NSString *body=Body(modifiers[stages[i]],maps,values,textures,bindings,varyings);
        if(!body.length && i==2) body=@"_lightingContribution.diffuse+=saturate(dot(_surface.normal,_light.direction))*_light.intensity.rgb*(k==0 ? shade : 1.f);";
        [source replaceOccurrencesOfString:tokens[i] withString:body options:0 range:NSMakeRange(0,source.length)];
    }
    [source replaceOccurrencesOfString:@"// @varyings" withString:varyings options:0 range:NSMakeRange(0,source.length)];
    [source replaceOccurrencesOfString:@"/* @maps */" withString:textures options:0 range:NSMakeRange(0,source.length)];
    [source replaceOccurrencesOfString:@"// @uniforms" withString:bindings options:0 range:NSMakeRange(0,source.length)];
    NSError *error=nil; id<MTLLibrary> lib=[device newLibraryWithSource:source options:nil error:&error];
    if(!lib) [NSException raise:@"CityMaterial" format:@"%@ shader failed: %@",label,error.localizedDescription];
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new]; p.label=label;
    p.vertexFunction=[lib newFunctionWithName:@"cityVertex"]; p.fragmentFunction=[lib newFunctionWithName:@"cityPixel"];
    MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor]; v.layouts[0].stride=sizeof(RCVertex);
    v.attributes[0].format=MTLVertexFormatFloat3; v.attributes[1].format=MTLVertexFormatFloat2; v.attributes[1].offset=offsetof(RCVertex,uv); p.vertexDescriptor=v;
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    MTLRenderPipelineColorAttachmentDescriptor *color=p.colorAttachments[0]; color.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    if(blend) { color.blendingEnabled=YES; color.sourceRGBBlendFactor=color.sourceAlphaBlendFactor=MTLBlendFactorOne; color.destinationRGBBlendFactor=color.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha; }
    RCProgram *program=[RCProgram new]; program->pipeline=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if(!program->pipeline) [NSException raise:@"CityMaterial" format:@"%@ pipeline: %@",label,error.localizedDescription];
    if(alphaTest) {
        MTLRenderPipelineDescriptor *shadow=[MTLRenderPipelineDescriptor new];
        shadow.vertexDescriptor=p.vertexDescriptor;
        shadow.vertexFunction=[lib newFunctionWithName:@"cutoutVertex"]; shadow.fragmentFunction=[lib newFunctionWithName:@"cutoutPixel"];
        shadow.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float; program->cutout=[device newRenderPipelineStateWithDescriptor:shadow error:&error];
        if(!program->cutout) [NSException raise:@"CityMaterial" format:@"Cutout pipeline: %@",error.localizedDescription];
    }
    program->values=values; program->maps=maps; return program;
}
@end
#endif
