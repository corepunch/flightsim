#import "Mesh.h"

id<MTLLibrary> MeshSurfaceLibrary(id<MTLDevice> device) {
    if (!device) return nil;
    NSBundle *bundle=NSBundle.mainBundle;
    NSURL *url=[bundle URLForResource:@"MeshSurface" withExtension:@"metallib" subdirectory:@"shaders"];
    if (!url) {
        NSURL *bin=bundle.executableURL.URLByDeletingLastPathComponent;
        url=[bin URLByAppendingPathComponent:@"shaders/MeshSurface.metallib"];
        if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) return nil;
    }
    id<MTLLibrary> library=[device newLibraryWithURL:url error:NULL];
    if (![library.functionNames containsObject:@"meshSurfaceVertex"] ||
        ![library.functionNames containsObject:@"meshSurfacePixel"]) return nil;
    return library;
}

// The binding can outlive the scene. Retain only the fixed table, never
// the palette, program or scene, and let SceneKit own each in-flight copy.
typedef struct { simd_float4 fog; MeshSurfaceRecord rows[MeshSurfaceCapacity]; } MeshSurfaceTable;
_Static_assert(sizeof(MeshSurfaceTable)==3856, "MeshSurface.metal table ABI");
@interface MeshSurfaceStorage : NSObject {
    @public MeshSurfaceTable table;
}
@end
@implementation MeshSurfaceStorage
@end

@implementation MeshSurfacePalette {
    MeshSurfaceStorage *_storage;
    NSUInteger _count;
}

- (instancetype)initWithLibrary:(id<MTLLibrary>)library {
    if (!library || !(self=[super init])) return nil;
    MeshSurfaceStorage *storage=_storage=[MeshSurfaceStorage new];
    SCNProgram *program=[SCNProgram program];
    program.library=library;
    program.vertexFunctionName=@"meshSurfaceVertex";
    program.fragmentFunctionName=@"meshSurfacePixel";
    program.opaque=YES;
    [program handleBindingOfBufferNamed:@"surfaceTable" frequency:SCNBufferFrequencyPerFrame
                             usingBlock:^(id<SCNBufferStream> stream,SCNNode *node,id<SCNShadable> object,SCNRenderer *renderer) {
        MeshSurfaceTable snapshot;
        @synchronized(storage) { snapshot=storage->table; }
        [stream writeBytes:&snapshot length:sizeof(snapshot)];
    }];
    _material=[SCNMaterial material];
    _material.program=program;
    _material.blendMode=SCNBlendModeReplace;
    _material.readsFromDepthBuffer=YES;
    _material.writesToDepthBuffer=YES;
    return self;
}

- (NSUInteger)reserveRows:(NSUInteger)count {
    if (!count || count>MeshSurfaceCapacity-_count) return NSNotFound;
    NSUInteger first=_count;
    _count+=count;
    return first;
}

- (void)setRows:(const MeshSurfaceRecord *)rows range:(NSRange)range {
    if (!rows || range.location>_count || range.length>_count-range.location)
        [NSException raise:NSRangeException format:@"Unreserved mesh surface rows %@",NSStringFromRange(range)];
    @synchronized(_storage) {
        memcpy(_storage->table.rows+range.location,rows,range.length*sizeof(*rows));
    }
}

- (void)setFogStart:(float)start end:(float)end exponent:(float)exponent {
    @synchronized(_storage) { _storage->table.fog=(simd_float4){start,end,exponent,0}; }
}
@end
