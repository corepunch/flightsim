// Private to native art witnesses. Requires CHECK and the SceneKit/AppKit types.
#pragma once
static void SaveImage(NSImage *image,NSURL *url) {
    NSData *png=[[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CHECK(png.length>12000 && [png writeToURL:url atomically:YES]);
}
// A second, explicitly environment-only frame for public map reviews. The
// ordinary game pass above/below still validates every real actor and its
// animation. Nothing about collision, the scene camera, lights or game time
// changes; save and restore each visibility bit before the next game tick.
static void SaveEnvironmentFrame(SCNRenderer *renderer, NSArray<SCNNode *> *cast,
                                 double time, CGSize size, NSURL *url) {
    CHECK(cast.count && [NSSet setWithArray:cast].count == cast.count);
    NSMutableArray<NSNumber *> *wasHidden = [NSMutableArray arrayWithCapacity:cast.count];
    SKScene *overlay = renderer.overlaySKScene;
    [SCNTransaction begin]; [SCNTransaction setAnimationDuration:0];
    for (SCNNode *n in cast) {
        CHECK(n.parentNode && n != renderer.pointOfView);
        [wasHidden addObject:@(n.hidden)];
        n.hidden = YES;   // excludes geometry and shadow casters from this pass
    }
    renderer.overlaySKScene = nil;
    [SCNTransaction commit]; [SCNTransaction flush];
    NSImage *frame = [renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeNone];
    [SCNTransaction begin]; [SCNTransaction setAnimationDuration:0];
    for (NSUInteger i=0; i<cast.count; ++i) cast[i].hidden = wasHidden[i].boolValue;
    renderer.overlaySKScene = overlay;
    [SCNTransaction commit]; [SCNTransaction flush];
    SaveImage(frame,url);
}
