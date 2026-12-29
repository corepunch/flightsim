#import "Route.h"

@implementation RCSurface
@end

@implementation RCProgram
@end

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

@implementation RCShader
// The exporter and shader compiler must bind maps and uniforms in the same order.
+ (RCProgram *)layoutForModifiers:(NSDictionary *)modifiers {
    RCProgram *layout=[RCProgram new];
    NSMutableArray *maps=[NSMutableArray array],*values=[NSMutableArray array];
    for (NSString *stage in @[@"geometry",@"surface",@"lighting",@"fragment"])
        Body(modifiers[stage],maps,values,nil,nil,nil);
    layout->maps=maps;
    layout->values=values;
    return layout;
}

+ (RCProgram *)compileDevice:(id<MTLDevice>)device base:(NSString *)base modifiers:(NSDictionary<NSString *,NSString *> *)modifiers blend:(BOOL)blend label:(NSString *)label direct:(BOOL)direct {
    NSMutableString *source=[base mutableCopy],*textures=[NSMutableString string],*bindings=[NSMutableString string],*varyings=[NSMutableString string];
    if (direct) [source insertString:@"#define RC_DIRECT 1\n" atIndex:0];
    NSMutableArray *maps=[NSMutableArray array],*values=[NSMutableArray array];
    NSString *fragment=modifiers[@"fragment"] ?: @"";
    BOOL alphaTest=[fragment containsString:@"discard_fragment"];
    if (alphaTest) [source appendString:[NSString stringWithContentsOfFile:@"plugins/city/tests/route/Cutout.metal" encoding:NSUTF8StringEncoding error:NULL] ?: @""];
    NSArray *stages=@[@"geometry",@"surface",@"lighting",@"fragment"],*tokens=@[@"// @geometry",@"// @surface",@"// @lighting",@"// @fragment"];
    for (NSUInteger i=0;i<stages.count;i++) {
        NSString *body=Body(modifiers[stages[i]],maps,values,textures,bindings,varyings);
        if (!body.length && i==2) body=@"_lightingContribution.diffuse+=saturate(dot(_surface.normal,_light.direction))*_light.intensity.rgb*(k==0 ? shade : 1.f);";
        [source replaceOccurrencesOfString:tokens[i] withString:body options:0 range:NSMakeRange(0,source.length)];
    }
    [source replaceOccurrencesOfString:@"// @varyings" withString:varyings options:0 range:NSMakeRange(0,source.length)];
    [source replaceOccurrencesOfString:@"/* @maps */" withString:textures options:0 range:NSMakeRange(0,source.length)];
    [source replaceOccurrencesOfString:@"// @uniforms" withString:bindings options:0 range:NSMakeRange(0,source.length)];
    NSError *error=nil; id<MTLLibrary> lib=[device newLibraryWithSource:source options:nil error:&error];
    if (!lib) [NSException raise:@"CityMaterial" format:@"%@ shader failed: %@",label,error.localizedDescription];
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new]; p.label=label;
    p.vertexFunction=[lib newFunctionWithName:@"cityVertex"]; p.fragmentFunction=[lib newFunctionWithName:@"cityPixel"];
    if (!direct) {
#ifndef RC_DIRECT
        MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor]; v.layouts[0].stride=sizeof(RCVertex);
        v.attributes[0].format=MTLVertexFormatFloat3; v.attributes[1].format=MTLVertexFormatFloat2; v.attributes[1].offset=offsetof(RCVertex,uv); p.vertexDescriptor=v;
#endif
    }
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    MTLRenderPipelineColorAttachmentDescriptor *color=p.colorAttachments[0]; color.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    if (blend) { color.blendingEnabled=YES; color.sourceRGBBlendFactor=color.sourceAlphaBlendFactor=MTLBlendFactorOne; color.destinationRGBBlendFactor=color.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha; }
    RCProgram *program=[RCProgram new]; program->pipeline=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if (!program->pipeline) [NSException raise:@"CityMaterial" format:@"%@ pipeline: %@",label,error.localizedDescription];
    if (alphaTest) {
        MTLRenderPipelineDescriptor *shadow=[MTLRenderPipelineDescriptor new];
        if (!direct) {
#ifndef RC_DIRECT
            shadow.vertexDescriptor=p.vertexDescriptor;
#endif
        }
        shadow.vertexFunction=[lib newFunctionWithName:@"cutoutVertex"]; shadow.fragmentFunction=[lib newFunctionWithName:@"cutoutPixel"];
        shadow.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float; program->cutout=[device newRenderPipelineStateWithDescriptor:shadow error:&error];
        if (!program->cutout) [NSException raise:@"CityMaterial" format:@"Cutout pipeline: %@",error];
    }
    program->values=values; program->maps=maps; return program;
}
@end
