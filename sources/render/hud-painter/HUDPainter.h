#pragma once
/* Typed host/MSL contract. Color is linear straight RGBA8 packed r in low byte.
   Scene coordinates are points, Y up. Textured quads use normalized top-left UVs
   (v0 is sampled at the *top* of the quad). No NSString/MSL generation. */
#ifdef __METAL_VERSION__
typedef uint HUDUInt;
#else
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
typedef uint32_t HUDUInt;
#endif

enum { HUDInstances=0, HUDProjection=1, HUDPaintState=0, HUDAtlas=0 };
enum { HUDSolid=0, HUDPremultipliedTexture=1, HUDGlyphCoverage=2 };
typedef struct {
    float x,y, ax,ay, bx,by; // origin, two edge vectors including rotation/scale
    float u0,v0,u1,v1;
    HUDUInt rgba;
} HUDQuad;
typedef struct { float left,bottom,right,top,cx,cy,radius; } HUDClip; // negative radius: no circle
typedef struct { HUDClip clip; HUDUInt kind; } HUDState;
typedef struct { float width,height; } HUDCanvas;
#ifndef __METAL_VERSION__
typedef struct { uint32_t first,count,texture; HUDState state; } HUDBatch;
typedef struct { HUDCanvas canvas; HUDQuad *quads; HUDBatch *batches;
    uint32_t quadLimit,batchLimit,quadCount,batchCount; bool invalid; } HUDList;
#define HUD_NO_TEXTURE UINT32_MAX
_Static_assert(sizeof(HUDQuad)==44 && offsetof(HUDQuad,rgba)==40,"HUDQuad ABI");
_Static_assert(sizeof(HUDState)==32 && offsetof(HUDState,kind)==28,"HUDState ABI");
bool HUDListBegin(HUDList *,HUDCanvas,HUDQuad *,uint32_t,HUDBatch *,uint32_t);
HUDClip HUDViewportClip(HUDCanvas);
bool HUDListDraw(HUDList *,HUDQuad,uint32_t kind,uint32_t texture,HUDClip);
#ifdef __OBJC__
#import <Metal/Metal.h>
#import <CoreText/CoreText.h>
// Copy exactly the filled slices, retained texture references only; no mutable
// SpriteKit hierarchy, AppKit wrapper, or simulation state crosses the thread.
@interface HUDPacket : NSObject
+ (instancetype)packetFromList:(const HUDList *)list textures:(NSArray<id<MTLTexture>> *)textures;
@end
// One immutable, single-channel page. Build at scale changes or glyph misses;
// reuse across scene frames. Fallback/color fonts require their OWN page or legacy.
// A page has a hard dimension limit and never overwrites GPU-visible glyphs.
@interface HUDGlyphPage : NSObject
@property(nonatomic,readonly) id<MTLTexture> texture;
- (instancetype)initWithDevice:(id<MTLDevice>)device font:(CTFontRef)font
    glyphs:(const CGGlyph *)glyphs count:(size_t)count pixelScale:(CGFloat)scale
    strokeWidth:(CGFloat)stroke; // zero=fill, otherwise stroke in points
- (BOOL)appendRun:(CTRunRef)run atBaseline:(CGPoint)baseline
       pageIndex:(uint32_t)page rgba:(uint32_t)rgba clip:(HUDClip)clip to:(HUDList *)list;
@end
// Main-thread bridge; unsupported rendering semantics reject the *entire* frame.
// Bind assets from their original owner (never read a GPU SKTexture back to CPU).
// The resolver supplies the texture table for this packet only. Positions of
// primitives appended by appendLabel/appendShape are in node-local points.
@class SKScene,SKNode,SKLabelNode,SKShapeNode,SKTexture;
@protocol HUDSceneAssets
- (BOOL)resolveTexture:(SKTexture *)texture index:(uint32_t *)page uv:(CGRect *)topLeftUV;
- (NSArray<id<MTLTexture>> *)packetTextures;
- (BOOL)appendLabel:(SKLabelNode *)label alpha:(CGFloat)alpha clip:(HUDClip)clip to:(HUDList *)list;
- (BOOL)appendShape:(SKShapeNode *)shape alpha:(CGFloat)alpha clip:(HUDClip)clip to:(HUDList *)list;
@end
@interface HUDSceneSnapshot : NSObject
// Empty transparent containers need no artist-specific adapters. Scene layout,
// SKActions, input, and safe area continue to be owned by the UI/simulation host.
// Call only after the owner has advanced actions on its existing clock.
- (HUDPacket *)capture:(SKScene *)scene assets:(id<HUDSceneAssets>)assets;
@property(nonatomic,readonly) NSString *unsupported;
@end
@interface HUDPainter : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device compiledLibrary:(id<MTLLibrary>)library;
// Call AFTER the world's final pass (including postprocessing and MSAA resolve)
// on its same command buffer, before present. Existing single-sample color only.
// False means this frame is unsupported: caller must retain legacy presentation.
- (BOOL)encodePacket:(HUDPacket *)packet intoColor:(id<MTLTexture>)color commandBuffer:(id<MTLCommandBuffer>)cb error:(NSError **)error;
@end
#endif
#endif
