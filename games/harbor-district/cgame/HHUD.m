#import "Harbor.h"
#import "Common.h"
#import "../../../sources/input/Input.h"
#import "../../../plugins/city/native/CityPresentation.h"

#if TARGET_OS_OSX
#define HarborFont NSFont
#define HarborHeavy NSFontWeightHeavy
#else
#define HarborFont UIFont
#define HarborHeavy UIFontWeightHeavy
#endif

static SKColor *Ivory(void) { return [SKColor colorWithRed:.98 green:.94 blue:.83 alpha:1]; }
static SKColor *Mint(void) { return [SKColor colorWithRed:.45 green:.96 blue:.77 alpha:1]; }
static SKColor *Gold(void) { return [SKColor colorWithRed:1 green:.76 blue:.38 alpha:1]; }
static SKColor *Ink(void) { return [SKColor colorWithRed:.034 green:.083 blue:.10 alpha:1]; }

// MARK: - Outlined HUD text

@interface HLabel : SKLabelNode
- (instancetype)initWithSize:(CGFloat)size color:(SKColor *)color;
- (BOOL)show:(NSString *)text;
- (BOOL)show:(NSString *)text width:(CGFloat)width;
@end

@implementation HLabel {
    SKLabelNode *_outline;
    NSDictionary *_outlineAttributes, *_fillAttributes;
    NSString *_displayed;
}

- (instancetype)initWithSize:(CGFloat)size color:(SKColor *)color {
    if ((self = [super init])) {
        HarborFont *font = [HarborFont fontWithName:@"AvenirNextCondensed-Heavy" size:size]
            ?: [HarborFont systemFontOfSize:size weight:HarborHeavy];
        NSNumber *tracking = @(size * .02);
        // Paint the stroke behind the entire run so its inward half never cuts into the face.
        _outlineAttributes = @{ NSFontAttributeName: font, NSKernAttributeName: tracking,
                                NSStrokeColorAttributeName: Ink(), NSStrokeWidthAttributeName: @16 };
        _fillAttributes = @{ NSFontAttributeName: font, NSKernAttributeName: tracking,
                             NSForegroundColorAttributeName: color };
        self.verticalAlignmentMode = SKLabelVerticalAlignmentModeCenter;
        _outline = [SKLabelNode node];
        _outline.zPosition = -1;
        [self addChild:_outline];
    }
    return self;
}

- (BOOL)show:(NSString *)text {
    return [self show:text width:0];
}

- (BOOL)show:(NSString *)text width:(CGFloat)width {
    if (width == self.preferredMaxLayoutWidth && (text == _displayed || [_displayed isEqualToString:text])) return NO;
    _displayed = [text copy];
    // SpriteKit caches attributed text layout even when only the wrap width changes.
    if (width != self.preferredMaxLayoutWidth) {
        self.attributedText = nil;
        _outline.attributedText = nil;
        self.preferredMaxLayoutWidth = _outline.preferredMaxLayoutWidth = width;
    }
    _outline.numberOfLines = self.numberOfLines;
    _outline.lineBreakMode = self.lineBreakMode;
    _outline.horizontalAlignmentMode = self.horizontalAlignmentMode;
    _outline.verticalAlignmentMode = self.verticalAlignmentMode;
    self.attributedText = text ? [[NSAttributedString alloc] initWithString:text attributes:_fillAttributes] : nil;
    _outline.attributedText = text ? [[NSAttributedString alloc] initWithString:text attributes:_outlineAttributes] : nil;
    // SpriteKit pads stroked labels on all sides. Align the centers in label space
    // and keep the unpadded face as the layout bounds for the prompt and credit.
    _outline.position = CGPointZero;
    _outline.position = PointSub(PointSub(RectCenter(self.frame), self.position), RectCenter(_outline.frame));
    return YES;
}
@end

// MARK: - Camera-up chart

static const CGFloat MapRadius = 66, DrivingMapScale = .32;

@interface HMinimap : SKNode
@property(nonatomic,readonly) SKNode *chartRoot;
- (instancetype)initWithLow:(CGPoint)low high:(CGPoint)high;
- (void)updateFrame:(HarborHUDFrame)frame waypoint:(nullable NSValue *)waypoint;
- (void)setRoadRoute:(nullable HNavigationRoute *)route personal:(BOOL)personal;
@end

@implementation HMinimap {
    SKNode *_district;
    HMapRoute *_roadRoute;
    HNavigationRoute *_route;
    BOOL _personalRoute;
    SKShapeNode *_player, *_objectives[3], *_parked, *_waypoint;
    HLabel *_north,*_distance;
}

- (instancetype)initWithLow:(CGPoint)low high:(CGPoint)high {
    if (!(self = [super init])) return nil;
    SKCropNode *crop = [SKCropNode node];
    SKShapeNode *mask = [SKShapeNode shapeNodeWithCircleOfRadius:MapRadius];
    mask.fillColor = SKColor.whiteColor;
    mask.strokeColor = SKColor.clearColor;
    crop.maskNode = mask;
    [self addChild:crop];
    SKShapeNode *sea = [SKShapeNode shapeNodeWithCircleOfRadius:MapRadius];
    sea.fillColor = [SKColor colorWithRed:.07 green:.29 blue:.40 alpha:1];
    sea.strokeColor = SKColor.clearColor;
    [crop addChild:sea];
    _chartRoot = [SKNode node];
    _chartRoot.position = CGPointMake((high.x + low.x) / 2, -(high.y + low.y) / 2);
    _district = [SKNode node];
    _district.zPosition = 1;
    [_district addChild:_chartRoot];
    _roadRoute=[HMapRoute new];_roadRoute.name=@"HarborRadar:route";_roadRoute.zPosition=1;[_district addChild:_roadRoute];
    [crop addChild:_district];

    _player=HMapSymbolNode(HMapPlayer);
    for(int i=0;i<3;i++) {
        _objectives[i]=HMapSymbolNode(i?HMapAlternative:HMapObjective);
        _objectives[i].zPosition=4;[crop addChild:_objectives[i]];
    }
    _parked=HMapSymbolNode(HMapParked);_parked.zPosition=3;[crop addChild:_parked];
    _player.zPosition=5;[crop addChild:_player];
    _waypoint=HMapSymbolNode(HMapWaypoint);_waypoint.zPosition=6;[crop addChild:_waypoint];
    _waypoint.name=@"HarborRadar:waypoint";
    SKShapeNode *rim = [SKShapeNode shapeNodeWithCircleOfRadius:MapRadius];
    rim.strokeColor = Ink();
    rim.lineWidth = 4;
    rim.zPosition = 6;
    [self addChild:rim];
    _north = [[HLabel alloc] initWithSize:14 color:Ivory()];
    [_north show:L10n(@"harbor.hud.north")];
    _north.zPosition = 8;
    [self addChild:_north];
    _distance=[[HLabel alloc]initWithSize:14 color:Ivory()];_distance.position=CGPointMake(0,MapRadius+18);_distance.zPosition=8;
    _distance.name=@"HarborRadar:distance";[self addChild:_distance];
    return self;
}

- (void)setRoadRoute:(HNavigationRoute *)route personal:(BOOL)personal {
    _route=route;_personalRoute=personal;[_roadRoute setRoadRoute:route personal:personal];
}

- (void)updateFrame:(HarborHUDFrame)f waypoint:(NSValue *)waypoint {
    CGFloat scale = f.driving ? DrivingMapScale : .57;
    CGFloat c = cosf(f.cameraYaw), s = sinf(f.cameraYaw);
    // World +Y points south. Project onto camera right and forward.
    CGPoint (^project)(CGPoint) = ^CGPoint(CGPoint delta) {
        return CGPointMake(delta.x * c + delta.y * s, delta.x * s - delta.y * c);
    };
    _district.position = project(PointScale(f.position, -scale));
    [_district setScale:scale];[_roadRoute setPointsPerMetre:scale];
    _district.zRotation = f.cameraYaw;
    _player.zRotation = f.cameraYaw - f.yaw;
    _north.position = project(CGPointMake(0, -MapRadius));
    CGFloat radius = MapRadius - 9;
    CGPoint parked = PointScale(PointSub(f.parked, f.position), scale);
    _parked.hidden = !f.hasParked || PointLength(parked) > radius;
    _parked.position = project(parked);
    CGFloat nearest=INFINITY;
    for (int i = 0; i < 3; i++) {
        _objectives[i].hidden = i >= f.targetCount;
        if (i >= f.targetCount) continue;
        CGPoint delta = PointScale(PointSub(f.targets[i], f.position), scale);
        _objectives[i].position = project(PointScale(delta, radius / MAX(radius, PointLength(delta))));
        nearest=fmin(nearest,PointDistance(f.targets[i],f.position));
    }
    _waypoint.hidden=waypoint==nil;
    if(waypoint){
        CGPoint delta=PointScale(PointSub(UnboxPoint(waypoint),f.position),scale);
        _waypoint.position=project(PointScale(delta,radius/MAX(radius,PointLength(delta))));
        [_distance show:_route&&_personalRoute?[NSString stringWithFormat:L10n(@"harbor.map.radar_route_pin"),HMapDistance(_route.metres)]:
                         [NSString stringWithFormat:L10n(@"harbor.map.radar_waypoint"),(int)lround(PointLength(delta)/scale)]];
    } else [_distance show:_route&&!_personalRoute?[NSString stringWithFormat:L10n(@"harbor.map.radar_route_goal"),HMapDistance(_route.metres)]:
                           isfinite(nearest)?[NSString stringWithFormat:L10n(@"harbor.map.radar_objective"),(int)lround(nearest)]:nil];
}
@end

// MARK: - Local status bar

enum { Map, Credit, Clock, Message, Prompt, CameraIcon, Bracket, MapButton, WidgetCount };
static const HUDWidgetSpec HarborWidgets[WidgetCount] = {
    [Map] = {"map"}, [Credit] = {"credit"}, [Clock] = {"clock"}, [Message] = {"message"},
    [Prompt] = {"prompt"}, [CameraIcon] = {"camera"}, [Bracket] = {"bracket"}, [MapButton] = {"mapbutton"}
};
static NSString *const HarborLayout =
    @"at bottom_left 92 102 map at bottom_left 26 13 credit at top_right -26 -38 clock "
     "at bottom 0 82 message at top_left 26 -26 prompt "
     "if 0 at top_right -41 -38 camera at native 0 0 bracket endif at top_right -26 -70 mapbutton";

@interface HHUD () <ScreenInput>
@end

@implementation HHUD {
    HUDProgram _layout;
    NSArray<SKNode *> *_widgets;
    SKNode *_polygons;
    NSData *_chartData;
    simd_float2 _chartSpan;
    CGRect _chartWindow;
    HMinimap *_map;
    HMapOverview *_overview;
    HLabel *_credit, *_clock, *_message, *_instruction, *_mapButton;
    NSString *_cityCredit;
    HLabel *_civic;unsigned _civicStage;
    HarborHUDFrame _lastFrame;
    BOOL _mapOpen,_mapPanning;
    SKNode *_prompt, *_clue;
    SKShapeNode *_backdrop, *_camera, *_bracket;
    SKSpriteNode *_flash, *_photo;
    CGRect _safe;
    int _clockSecond;
}

// Crop before SpriteKit builds fill geometry. The radar turns with the
// camera, so the complete visible disk must fit inside the window at any
// heading. The extra margin avoids rebuilding on every step or direction change.
- (BOOL)drawChartAt:(CGPoint)position overview:(BOOL)overview {
    CGFloat radius=MapRadius/DrivingMapScale+2;
    CGPoint center=CGPointMake(position.x-_map.chartRoot.position.x,-position.y-_map.chartRoot.position.y);
    CGRect visible=CGRectMake(center.x-radius,center.y-radius,radius*2,radius*2);
    if(!overview && !CGRectIsInfinite(_chartWindow) && CGRectContainsRect(_chartWindow,visible))return YES;
    CGRect window=overview ? CGRectInfinite : CGRectInset(visible,-64,-64);
    NSArray *layers=_polygons.children;
    __block NSUInteger index=0;
    if(!HCityDrawChart(_chartData,_chartSpan,window,^(uint32_t rgb,CGPathRef path) {
        SKShapeNode *layer;
        if(index<layers.count)layer=layers[index];
        else {
            layer=[SKShapeNode node];
            layer.strokeColor=SKColor.clearColor;
            layer.lineWidth=0;
            layer.fillColor=[SKColor colorWithRed:(rgb>>16)/255.0 green:((rgb>>8)&255)/255.0 blue:(rgb&255)/255.0 alpha:1];
            layer.zPosition=1.0-1.0/(index+1);
            [self->_polygons addChild:layer];
        }
        layer.hidden=CGPathIsEmpty(path);
        layer.path=layer.hidden ? NULL : path;
        index++;
    }))return NO;
    _chartWindow=window;
    return YES;
}

- (instancetype)initWithCity:(id<HCity>)city low:(CGPoint)low high:(CGPoint)high credit:(NSString *)credit {
    if (!(self = [super initWithSize:CGSizeMake(1280, 720)])) return nil;
    if (!HUDCompile(HarborLayout, HarborWidgets, WidgetCount, &_layout)) return nil;
    self.scaleMode = SKSceneScaleModeAspectFit;
    self.backgroundColor = SKColor.clearColor;
    _chartData=HCityChartData(city);
    if(!_chartData)return nil;
    _chartSpan=city.high-city.low;
    _polygons=[SKNode node];
    _polygons.name=@"HarborChart:polygons";
    _map = [[HMinimap alloc] initWithLow:low high:high];
    [_map.chartRoot addChild:_polygons];
    if(![self drawChartAt:CGPointZero overview:NO])return nil;
    _map.name=@"HarborRadar";
    _overview=[[HMapOverview alloc]initWithLow:low high:high credit:credit];
    _overview.hidden=YES;_overview.zPosition=100;_overview.name=@"HarborMap";[self addChild:_overview];
    _mapButton=[[HLabel alloc]initWithSize:17 color:Ivory()];
    _mapButton.horizontalAlignmentMode=SKLabelHorizontalAlignmentModeRight;_mapButton.name=@"HarborHUD:map-button";
    [_mapButton show:L10n(@"harbor.map.button")];
    _credit = [[HLabel alloc] initWithSize:13 color:Ivory()];
    _credit.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _cityCredit=[credit copy];[_credit show:credit];
    _clock = [[HLabel alloc] initWithSize:27 color:Gold()];
    _clock.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeRight;_clock.name=@"HarborHUD:clock";
    _clockSecond = -1;
    _civic=[[HLabel alloc]initWithSize:17 color:Gold()];_civic.name=@"HarborHUD:civic-alert";
    _civic.horizontalAlignmentMode=SKLabelHorizontalAlignmentModeRight;_civic.hidden=YES;[self addChild:_civic];
    _message = [[HLabel alloc] initWithSize:23 color:Ivory()];
    _message.numberOfLines = 2;
    _message.lineBreakMode = NSLineBreakByTruncatingTail;
    _prompt = [SKNode node];_prompt.name=@"HarborHUD:prompt";
    _backdrop = [SKShapeNode node];
    _backdrop.strokeColor = SKColor.clearColor;
    _backdrop.fillColor = [Ink() colorWithAlphaComponent:.88];
    [_prompt addChild:_backdrop];
    _instruction = [[HLabel alloc] initWithSize:21 color:Ivory()];
    _instruction.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _instruction.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _instruction.numberOfLines = 0;
    _instruction.lineBreakMode = NSLineBreakByWordWrapping;
    _instruction.position = CGPointMake(12, -12);
    _instruction.zPosition = 2;
    [_prompt addChild:_instruction];
    // Side profile from the Cayo roofline and axle positions.
    CGPoint outline[] = {{0,6},{2,19},{17,21},{25,32},{69,32},{73,6},{0,6}};
    SKShapeNode *clue = [SKShapeNode shapeNodeWithPoints:outline count:7];
    clue.fillColor = Gold();
    clue.strokeColor = Ink();
    for (int i = 0; i < 2; i++) {
        SKShapeNode *wheel = [SKShapeNode shapeNodeWithCircleOfRadius:7];
        wheel.position = CGPointMake(15+40*i,7);
        wheel.fillColor = Ink();
        [clue addChild:wheel];
    }
    clue.zPosition = 1;
    _clue = clue;
    [_prompt addChild:clue];
    _photo = [SKSpriteNode spriteNodeWithColor:Ivory() size:CGSizeMake(144,81)];
    _photo.anchorPoint = CGPointZero;
    _photo.zPosition = 1;
    [_prompt addChild:_photo];
    [self buildCamera];
    _widgets = @[_map, _credit, _clock, _message, _prompt, _camera, _bracket, _mapButton];
    for (SKNode *node in _widgets) [self addChild:node];
    _flash = [SKSpriteNode spriteNodeWithColor:SKColor.whiteColor size:CGSizeZero];
    _flash.alpha = 0;
    _flash.zPosition = 40;
    [self addChild:_flash];
    return self;
}

- (void)buildCamera {
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRoundedRect(path, NULL, CGRectMake(-15, -10, 30, 20), 3, 3);
    CGPathAddEllipseInRect(path, NULL, CGRectMake(-5, -5, 10, 10));
    CGPathMoveToPoint(path, NULL, -8, 10);
    CGPathAddLineToPoint(path, NULL, -5, 14);
    CGPathAddLineToPoint(path, NULL, 5, 14);
    CGPathAddLineToPoint(path, NULL, 8, 10);
    _camera = [SKShapeNode shapeNodeWithPath:path];
    _camera.strokeColor = Ink();
    _camera.lineWidth = 5;
    SKShapeNode *face = [SKShapeNode shapeNodeWithPath:path];
    face.strokeColor = Ivory();
    face.lineWidth = 2;
    [_camera addChild:face];
    CGPathRelease(path);

    path = CGPathCreateMutable();
    for (int x = -104; x <= 104; x += 208) for (int y = -62; y <= 62; y += 124) {
        CGPathMoveToPoint(path, NULL, x * .78, y);
        CGPathAddLineToPoint(path, NULL, x, y);
        CGPathAddLineToPoint(path, NULL, x, y * .65);
    }
    CGPathMoveToPoint(path, NULL, -5, 0);
    CGPathAddLineToPoint(path, NULL, 5, 0);
    CGPathMoveToPoint(path, NULL, 0, -5);
    CGPathAddLineToPoint(path, NULL, 0, 5);
    _bracket = [SKShapeNode shapeNodeWithPath:path];
    _bracket.lineWidth = 2;
    CGPathRelease(path);
}

- (void)layoutViewport:(CGSize)viewport {
    if (viewport.width <= 0 || viewport.height <= 0) return;
    CGSize size = CGSizeMake(viewport.width * 720 / viewport.height, 720);
    CGRect safe = (CGRect){.size = size};
#if !TARGET_OS_OSX
    if (self.view.bounds.size.height > 0) {
        UIEdgeInsets i = self.view.safeAreaInsets;
        CGFloat scale = size.height / self.view.bounds.size.height;
        safe.origin = CGPointMake(i.left * scale, i.bottom * scale);
        safe.size.width -= (i.left + i.right) * scale;
        safe.size.height -= (i.top + i.bottom) * scale;
    }
#endif
    if (CGSizeEqualToSize(self.size, size) && CGRectEqualToRect(_safe, safe)) return;
    self.size = size;
    _safe = safe;
    CGPoint center = RectCenter((CGRect){.size = size});
    for (int i = 0; i < WidgetCount; i++)
        _widgets[i].position = HUDPosition(_layout.commands[i], safe, center, center);
    [_credit setScale:1];
    [_credit setScale:MIN(1, MAX(1, safe.size.width - 52) / MAX(1, _credit.frame.size.width))];
    _flash.position = center;
    _flash.size = size;
}

- (void)setNavigationDistricts:(NSArray<NSDictionary *> *)districts {[_overview setDistricts:districts];}
- (void)setRoadRoute:(HNavigationRoute *)route personal:(BOOL)personal requested:(BOOL)requested
             district:(NSString *)district currentDistrict:(NSString *)currentDistrict {
    [_overview setRoadRoute:route personal:personal requested:requested district:district];
    [_map setRoadRoute:route personal:personal];
    NSString *credit=currentDistrict.length?[NSString stringWithFormat:@"%@ · %@",_cityCredit,currentDistrict]:_cityCredit;
    if([_credit show:credit]){[_credit setScale:1];[_credit setScale:MIN(1,MAX(1,_safe.size.width-52)/MAX(1,_credit.frame.size.width))];}
}

- (void)updateFrame:(HarborHUDFrame)frame message:(NSString *)message prompt:(NSString *)prompt {
    [self layoutViewport:frame.viewport];_lastFrame=frame;
    _civic.hidden=_mapOpen||frame.civicAlert==0;
    if(!_civic.hidden){_civic.position=CGPointMake(CGRectGetMaxX(_safe)-26,CGRectGetMaxY(_safe)-104);
        if(_civicStage!=frame.civicAlert){NSArray *labels=@[@"",@"harbor.civic.one",@"harbor.civic.two",@"harbor.civic.three"];[_civic show:L10n(labels[MIN(3,frame.civicAlert)])];}}
    _civicStage=frame.civicAlert;
    if(_mapOpen){
        for(SKNode *n in _widgets)n.hidden=YES;
        [_overview updateFrame:frame safe:_safe brief:prompt];
        return;
    }
    int16_t stats[MAX_STATS] = { frame.photoMode };
    for (int i = 0; i < WidgetCount; i++) _widgets[i].hidden = !HUDVisible(_layout.commands[i], stats);
    [self drawChartAt:frame.position overview:NO];
    [_map updateFrame:frame waypoint:_overview.waypoint];
    int seconds = (int)frame.elapsed;
    if (seconds != _clockSecond) {
        _clockSecond = seconds;
        [_clock show:[NSString stringWithFormat:@"%02d:%02d", seconds / 60, seconds % 60]];
    }
    CGPoint clock = HUDPosition(_layout.commands[Clock], _safe, CGPointZero, CGPointZero);
    if (!_camera.hidden) clock.x -= 41;
    _clock.position = clock;
    _bracket.strokeColor = frame.shotReady ? Mint() : Ivory();
    [_message show:message width:MAX(1, _safe.size.width - 2 * (26 + 2 * MapRadius + 16))];
    _prompt.hidden = _prompt.hidden || !prompt;
    CGFloat width = MAX(1, MIN(376, _safe.size.width * .41) - 24);
    BOOL photo = frame.frontPage && _evidence;
    if (prompt && ([_instruction show:prompt width:width] ||
                   _clue.hidden == frame.carClue || _photo.hidden == photo)) {
        _photo.hidden = !photo;
        _photo.texture = _evidence;
        _clue.hidden = !frame.carClue;
        CGRect rect = CGRectInset(_instruction.frame, -12, -12);
        if (frame.carClue || photo) {
            SKNode *inset = photo ? _photo : _clue;
            CGFloat extra = inset.frame.size.height + 10;
            rect.origin.y -= extra;
            rect.size.height += extra;
            inset.position = CGPointMake(12, rect.origin.y+10);
        }
        CGPathRef path = CGPathCreateWithRoundedRect(rect, 6, 6, NULL);
        _backdrop.path = path;
        CGPathRelease(path);
    }
}

- (void)setEvidenceImage:(id)image { self.evidence=[SKTexture textureWithImage:image]; }
- (BOOL)mapOpen {return _mapOpen;}
- (void)setMapOpen:(BOOL)mapOpen {
    if(_mapOpen==mapOpen)return;
    [self drawChartAt:_lastFrame.position overview:mapOpen];
    [_polygons removeFromParent];
    [(mapOpen ? _overview.chartRoot : _map.chartRoot) addChild:_polygons];
    _mapOpen=mapOpen;_overview.hidden=!mapOpen;_mapPanning=NO;[_overview endPan];
    if(mapOpen){[_overview openAt:_lastFrame.position];[_flash removeAllActions];_flash.alpha=0;}
    else [_overview cancelCheckpointRestart];
}
- (void)setCheckpointResetAvailable:(BOOL)available {[_overview setCheckpointResetAvailable:available];}
- (void)confirmCheckpointRestart {if(_mapOpen)[_overview confirmCheckpointRestart];}
- (BOOL)consumeCheckpointRestart {return _mapOpen&&[_overview consumeCheckpointRestart];}
- (void)checkpointResetFinished:(BOOL)success {[_overview checkpointResetFinished:success];}
- (NSValue *)waypoint {return _overview.waypoint;}
- (void)moveMapCursor:(CGPoint)delta {if(_mapOpen){[_overview cancelCheckpointRestart];[_overview moveCursor:delta];}}
- (void)confirmMapWaypoint {if(_mapOpen){[_overview cancelCheckpointRestart];[_overview confirmWaypoint];}}
- (void)clearMapWaypoint {if(_mapOpen){[_overview cancelCheckpointRestart];[_overview clearWaypoint];}}
- (void)zoomMap:(CGFloat)logScale {if(_mapOpen){[_overview cancelCheckpointRestart];[_overview zoom:logScale at:CGPointZero];}}
- (CGPoint)viewPoint:(CGPoint)fraction {return PointMultiply(fraction,self.size);}
- (BOOL)pointerDefersClickUntilRelease {return YES;}
- (void)pointerClick:(CGPoint)at {
    CGPoint p=[self viewPoint:at];
    if(_mapOpen){if([_overview click:p])self.mapOpen=NO;return;}
    if(PointDistance(p,_map.position)<=MapRadius+7||CGRectContainsPoint(CGRectInset(_mapButton.frame,-12,-12),p))self.mapOpen=YES;
}
- (void)pointerDown:(CGPoint)at {if(_mapOpen){_mapPanning=YES;[_overview beginPan:[self viewPoint:at]];}}
- (void)pointerDrag:(CGPoint)at {if(_mapPanning)[_overview pan:[self viewPoint:at]];}
- (void)pointerUp:(CGPoint)at {[self pointerCancel];}
- (void)pointerCancel {_mapPanning=NO;[_overview endPan];}
- (void)pointerMagnify:(CGFloat)delta at:(CGPoint)at {if(_mapOpen)[_overview zoom:delta at:[self viewPoint:at]];}
- (void)pointerScroll:(CGFloat)delta at:(CGPoint)at {
#if TARGET_OS_OSX
    if(_mapOpen&&!_mapPanning)[_overview zoom:-delta*.012 at:[self viewPoint:at]];
#endif
}

- (void)shutter {
    [_flash removeAllActions];
    _flash.alpha = .68;
    [_flash runAction:[SKAction fadeOutWithDuration:.23]];
}
@end
