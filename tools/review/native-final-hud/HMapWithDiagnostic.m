#import "Harbor.h"
#import "Common.h"

static SKColor *MapInk(void) { return [SKColor colorWithRed:.034 green:.083 blue:.10 alpha:1]; }
static SKColor *MapPaper(void) { return [SKColor colorWithRed:.98 green:.94 blue:.83 alpha:1]; }
static SKColor *MapMint(void) { return [SKColor colorWithRed:.45 green:.96 blue:.77 alpha:1]; }
static SKColor *MapGold(void) { return [SKColor colorWithRed:1 green:.76 blue:.38 alpha:1]; }
static SKColor *MapBlue(void) { return [SKColor colorWithRed:.57 green:.72 blue:1 alpha:1]; }

SKShapeNode *HMapSymbolNode(HMapSymbol symbol) {
    SKShapeNode *node;
    switch(symbol) {
        case HMapPlayer: {
            CGPoint arrow[]={{0,9},{-6,-6},{0,-3},{6,-6},{0,9}};
            node=[SKShapeNode shapeNodeWithPoints:arrow count:5];node.fillColor=MapMint();break;
        }
        case HMapParked:
            node=[SKShapeNode shapeNodeWithRectOfSize:CGSizeMake(7,7) cornerRadius:1];node.fillColor=MapPaper();break;
        case HMapWaypoint:
            node=[SKShapeNode shapeNodeWithCircleOfRadius:7];node.fillColor=MapBlue();
            // Ring/dot combination remains distinct from the filled mission
            // diamonds, even on a monochrome display.
            { SKShapeNode *dot=[SKShapeNode shapeNodeWithCircleOfRadius:2];dot.fillColor=MapInk();dot.strokeColor=MapInk();[node addChild:dot]; }
            break;
        default:
            node=[SKShapeNode shapeNodeWithRectOfSize:CGSizeMake(10,10) cornerRadius:1];
            node.zRotation=M_PI_4;node.fillColor=symbol==HMapObjective?MapGold():MapMint();break;
    }
    node.strokeColor=MapInk();node.lineWidth=2;
    return node;
}

NSString *HMapDistance(float metres) {
    return metres>=1000?[NSString stringWithFormat:L10n(@"harbor.map.kilometres"),metres/1000.f]:
        [NSString stringWithFormat:L10n(@"harbor.map.scale"),(int)lroundf(metres)];
}

// Raw route samples carry accurate heights and stations for the planner.
// Cartography only needs their X/Z projection. Remove duplicate projected
// endpoints and simplify at subpixel tolerance (15 cm even at max map zoom),
// preserving every visible bend. This keeps SpriteKit from tessellating
// hundreds of microscopic collinear stroke joins on a straight road.
static CGPathRef RoadDisplayPath(NSData *data) {
    const simd_float3 *source=data.bytes;NSUInteger n=data.length/sizeof(*source);
    NSMutableData *planar=[NSMutableData dataWithCapacity:n*sizeof(simd_float2)];
    simd_float2 previous=0;
    for(NSUInteger i=0;i<n;i++){
        simd_float2 p={source[i].x,-source[i].z};
        if(i&&simd_distance_squared(previous,p)<.000001f)continue;
        [planar appendBytes:&p length:sizeof(p)];previous=p;
    }
    n=planar.length/sizeof(simd_float2);if(n<2)return nil;
    const simd_float2 *points=planar.bytes;
    typedef struct{NSUInteger lo,hi;} Range;
    NSMutableData *ranges=[NSMutableData dataWithLength:n*sizeof(Range)],*marks=[NSMutableData dataWithLength:n];
    Range *stack=ranges.mutableBytes;uint8_t *keep=marks.mutableBytes;
    NSUInteger count=0;keep[0]=keep[n-1]=1;stack[count++]=(Range){0,n-1};
    const float tolerance=.15f*.15f;
    while(count){
        Range span=stack[--count];simd_float2 a=points[span.lo],v=points[span.hi]-a;
        float length=simd_length_squared(v),best=tolerance;NSUInteger index=0;
        for(NSUInteger i=span.lo+1;i<span.hi;i++){
            float t=length>0?HClamp(simd_dot(points[i]-a,v)/length,0,1):0;
            float deviation=simd_distance_squared(points[i],a+v*t);
            if(deviation>best){best=deviation;index=i;}
        }
        if(index){keep[index]=1;stack[count++]=(Range){span.lo,index};stack[count++]=(Range){index,span.hi};}
    }
    CGMutablePathRef path=CGPathCreateMutable();CGPathMoveToPoint(path,NULL,points[0].x,points[0].y);
    for(NSUInteger i=1;i<n;i++)if(keep[i])CGPathAddLineToPoint(path,NULL,points[i].x,points[i].y);
    return path;
}

// One polyline representation for the north-up chart and rotated radar.
// Local path units are metres, matching the chart coordinate system.
@implementation HMapRoute {
    HNavigationRoute *_route;
    SKShapeNode *_casing,*_line;
    CGFloat _scale;
    BOOL _personal;
}
- (instancetype)init {
    if(!(self=[super init]))return nil;
    _casing=[SKShapeNode node];_line=[SKShapeNode node];
    _casing.strokeColor=[MapInk() colorWithAlphaComponent:.92];
    for(SKShapeNode *n in @[_casing,_line]){n.lineCap=kCGLineCapRound;n.lineJoin=kCGLineJoinRound;n.antialiased=YES;[self addChild:n];}
    _line.zPosition=1;self.hidden=YES;return self;
}
- (void)setPointsPerMetre:(CGFloat)scale {
    if(scale<=0||scale==_scale)return;
    _scale=scale;_casing.lineWidth=7/scale;_line.lineWidth=4/scale;
}
- (void)setRoadRoute:(HNavigationRoute *)route personal:(BOOL)personal {
    if(_route==route&&_personal==personal)return;
    _personal=personal;_line.strokeColor=personal?MapBlue():MapGold();
    if(_route!=route){
        _route=route;CGPathRef path=RoadDisplayPath(route.points);
        self.hidden=path==nil;_casing.path=_line.path=path;
        if(path)CGPathRelease(path);
    }
}
@end

static SKLabelNode *MapText(NSString *text,CGFloat size,SKColor *color,BOOL heavy) {
    SKLabelNode *label=[SKLabelNode labelNodeWithFontNamed:heavy?@"AvenirNext-DemiBold":@"AvenirNext-Medium"];
    label.fontSize=size;label.fontColor=color;label.text=text;
    label.horizontalAlignmentMode=SKLabelHorizontalAlignmentModeLeft;
    label.verticalAlignmentMode=SKLabelVerticalAlignmentModeTop;
    return label;
}
static SKShapeNode *MapPanel(CGRect frame,SKColor *color) {
    SKShapeNode *panel=[SKShapeNode shapeNodeWithRect:frame cornerRadius:6];panel.fillColor=color;panel.strokeColor=SKColor.clearColor;
    return panel;
}
static SKShapeNode *MapButton(NSString *text,BOOL primary,CGFloat width) {
    SKShapeNode *button=[SKShapeNode shapeNodeWithRectOfSize:CGSizeMake(width,32) cornerRadius:5];
    button.fillColor=primary?MapMint():[MapPaper() colorWithAlphaComponent:.12];button.strokeColor=SKColor.clearColor;
    SKLabelNode *label=MapText(text,14,primary?MapInk():MapPaper(),YES);
    label.horizontalAlignmentMode=SKLabelHorizontalAlignmentModeCenter;label.verticalAlignmentMode=SKLabelVerticalAlignmentModeCenter;
    [button addChild:label];return button;
}
static void FitMapButton(SKShapeNode *button,CGFloat width) {
    CGPathRef path=CGPathCreateWithRoundedRect(CGRectMake(-width/2,-16,width,32),5,5,NULL);
    button.path=path;CGPathRelease(path);
    SKLabelNode *label=(SKLabelNode *)button.children.firstObject;
    label.fontSize=14;CGFloat available=width-12;
    if(label.frame.size.width>available)label.fontSize*=available/label.frame.size.width;
}
static CGPoint ClampPoint(CGPoint p,CGPoint low,CGPoint high) {
    return CGPointMake(fmax(low.x,fmin(high.x,p.x)),fmax(low.y,fmin(high.y,p.y)));
}

@implementation HMapOverview {
    CGPoint _low,_high,_center,_cursor,_panLast;
    CGFloat _fit,_zoom,_rulerScale,_restartWidth;
    CGRect _safe,_pane;
    BOOL _panActive,_restartAvailable,_restartArmed,_restartRequested,_restartDone;
    SKSpriteNode *_shade,*_chart;
    SKCropNode *_crop;
    SKNode *_cropContent;
    SKSpriteNode *_rectangularMask;
    BOOL _flatClip;
    SKSpriteNode *_surround[4];
    SKShapeNode *_mask,*_frame,*_player,*_targets[3],*_parked,*_pin,*_crosshair,*_clear,*_close,*_plus,*_minus,*_panel,*_ruler,*_restart;
    SKLabelNode *_title,*_subtitle,*_briefTitle,*_brief,*_distance,*_destination,*_controls,*_north,*_scaleBar;
    NSArray<SKNode *> *_legend;
    HMapRoute *_roadRoute;
    HNavigationRoute *_route;
    NSArray<NSDictionary *> *_districts;
    NSArray<SKLabelNode *> *_districtLabels;
    NSString *_district;
    BOOL _routeRequested,_routePersonal;
    HarborHUDFrame _last;
    NSValue *_waypoint;
}

- (instancetype)initWithTexture:(SKTexture *)texture low:(CGPoint)low high:(CGPoint)high credit:(NSString *)credit {
    if(!(self=[super init]))return nil;
    _low=low;_high=high;_center=PointScale(PointAdd(low,high),.5);_cursor=_center;_zoom=1;
    _shade=[SKSpriteNode spriteNodeWithColor:MapInk() size:CGSizeZero];_shade.anchorPoint=CGPointZero;[self addChild:_shade];
    _title=MapText(L10n(@"harbor.map.title"),29,MapPaper(),YES);
    _subtitle=MapText(credit,16,[MapPaper() colorWithAlphaComponent:.72],NO);
    _flatClip=getenv("HARBOR_HUD_QA_PAINT_CLIP")!=NULL;
    if(!_flatClip){_crop=[SKCropNode node];_crop.zPosition=1;[self addChild:_crop];}
    if(_flatClip){
        // The entire chart screen has an opaque, uniform background. Four
        // strips can clip all chart items without a screen-sized offscreen mask.
        _cropContent=[SKNode node];_cropContent.zPosition=1;[self addChild:_cropContent];
        for(int i=0;i<4;i++){SKSpriteNode *bar=[SKSpriteNode spriteNodeWithColor:_shade.color size:CGSizeZero];
            bar.anchorPoint=CGPointZero;bar.zPosition=9;_surround[i]=bar;[self addChild:bar];}
    }else if(getenv("HARBOR_HUD_QA_LOCAL_MASK")) {
        // Keep geometry in its existing map coordinate space, but express the
        // mask in its OWN local pixel extent, not at a translated scene origin.
        _cropContent=[SKNode node]; [_crop addChild:_cropContent];
        _rectangularMask=[SKSpriteNode spriteNodeWithColor:SKColor.whiteColor size:CGSizeMake(1,1)];
        _rectangularMask.anchorPoint=CGPointZero;_crop.maskNode=_rectangularMask;
    } else {
        _cropContent=_crop;
        _mask=[SKShapeNode node];_mask.fillColor=SKColor.whiteColor;_mask.strokeColor=SKColor.clearColor;_crop.maskNode=_mask;
    }
    _cropContent.name=@"HarborMap:QA-cartography";
    _chart=[SKSpriteNode spriteNodeWithTexture:texture];_chart.name=@"HarborMap:chart";[_cropContent addChild:_chart];
    _roadRoute=[HMapRoute new];_roadRoute.name=@"HarborMap:route";_roadRoute.zPosition=1;[_cropContent addChild:_roadRoute];
    _player=HMapSymbolNode(HMapPlayer);_player.name=@"HarborMap:player";
    _parked=HMapSymbolNode(HMapParked);_parked.name=@"HarborMap:parked";
    _pin=HMapSymbolNode(HMapWaypoint);_pin.name=@"HarborMap:waypoint";
    for(int i=0;i<3;i++){_targets[i]=HMapSymbolNode(i?HMapAlternative:HMapObjective);_targets[i].name=[NSString stringWithFormat:@"HarborMap:objective%d",i];_targets[i].zPosition=3;[_cropContent addChild:_targets[i]];}
    _parked.zPosition=2;_player.zPosition=4;_pin.zPosition=5;
    for(SKShapeNode *symbol in @[_parked,_player,_pin]){[symbol setScale:1.35];[_cropContent addChild:symbol];}
    // Cursor is a light cross, not the persistent waypoint. A gamepad can
    // navigate without accidentally adding pins while moving the cursor.
    CGMutablePathRef path=CGPathCreateMutable();
    for(int i=-1;i<=1;i+=2){CGPathMoveToPoint(path,NULL,i*14,0);CGPathAddLineToPoint(path,NULL,i*7,0);CGPathMoveToPoint(path,NULL,0,i*14);CGPathAddLineToPoint(path,NULL,0,i*7);}
    _crosshair=[SKShapeNode shapeNodeWithPath:path];CGPathRelease(path);_crosshair.strokeColor=MapInk();_crosshair.lineWidth=4;_crosshair.zPosition=6;_crosshair.name=@"HarborMap:cursor";
    SKShapeNode *cross=[SKShapeNode shapeNodeWithPath:_crosshair.path];cross.strokeColor=SKColor.whiteColor;cross.lineWidth=1.5;[_crosshair addChild:cross];[_cropContent addChild:_crosshair];
    _frame=[SKShapeNode node];_frame.fillColor=SKColor.clearColor;_frame.strokeColor=[MapPaper() colorWithAlphaComponent:.35];_frame.lineWidth=2;
    _panel=MapPanel(CGRectZero,[MapPaper() colorWithAlphaComponent:.065]);
    _briefTitle=MapText(L10n(@"harbor.map.brief"),17,MapGold(),YES);
    _brief=MapText(@"",18,MapPaper(),NO);_brief.name=@"HarborMap:brief";_brief.numberOfLines=0;_brief.lineBreakMode=NSLineBreakByWordWrapping;
    _distance=MapText(@"",17,MapBlue(),YES);_distance.name=@"HarborMap:route-distance";
    _distance.numberOfLines=1;_distance.lineBreakMode=NSLineBreakByTruncatingTail;
    _destination=MapText(@"",14,[MapPaper() colorWithAlphaComponent:.83],NO);_destination.name=@"HarborMap:route-destination";
    _destination.numberOfLines=1;_destination.lineBreakMode=NSLineBreakByTruncatingTail;
    _north=MapText(L10n(@"harbor.hud.north"),14,MapInk(),YES);
    _scaleBar=MapText(@"",13,MapInk(),YES);
    _ruler=[SKShapeNode node];_ruler.strokeColor=MapInk();_ruler.lineWidth=2;
    _controls=MapText(L10n(@"harbor.map.controls"),13,[MapPaper() colorWithAlphaComponent:.8],NO);_controls.numberOfLines=3;_controls.lineBreakMode=NSLineBreakByWordWrapping;
    _clear=MapButton(L10n(@"harbor.map.clear"),NO,140);_clear.name=@"HarborMap:clear";
    _close=MapButton(L10n(@"harbor.map.resume"),YES,140);_close.name=@"HarborMap:resume";
    _restart=MapButton(L10n(@"harbor.map.restart"),NO,140);_restart.name=@"HarborMap:restart";_restart.hidden=YES;
    _plus=MapButton(@"+",NO,32);_minus=MapButton(@"−",NO,32);
    _plus.fillColor=_minus.fillColor=[MapInk() colorWithAlphaComponent:.83];
    NSMutableArray *legend=[NSMutableArray array];
    NSArray *keys=@[@"harbor.map.you",@"harbor.map.objective",@"harbor.map.alternative",@"harbor.map.last_car",@"harbor.map.waypoint"];
    for(int i=0;i<keys.count;i++) {
        SKNode *item=[SKNode node];SKShapeNode *symbol=HMapSymbolNode((HMapSymbol)i);symbol.position=CGPointMake(9,-9);[item addChild:symbol];
        SKLabelNode *label=MapText(L10n(keys[i]),15,MapPaper(),NO);label.position=CGPointMake(28,0);[item addChild:label];
        [legend addObject:item];[self addChild:item];item.zPosition=_flatClip?12:2;
    }
    _legend=legend;
    for(SKNode *n in @[_title,_subtitle,_frame,_panel,_briefTitle,_brief,_distance,_destination,_north,_scaleBar,_controls,_clear,_close,_restart,_plus,_minus,_ruler]){n.zPosition=(_flatClip?10:0)+(n==_panel?1:2);[self addChild:n];}
    return self;
}
- (CGRect)qaPhysicalClip{return _pane;} // Read-only QA receipt, not part of game API.
- (void)setDistricts:(NSArray<NSDictionary *> *)districts {
    for(SKLabelNode *label in _districtLabels)[label removeFromParent];
    _districts=[districts sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){
        NSArray *x=a[@"bounds"],*y=b[@"bounds"];
        double ax=([x[2] doubleValue]-[x[0] doubleValue])*([x[3] doubleValue]-[x[1] doubleValue]);
        double ay=([y[2] doubleValue]-[y[0] doubleValue])*([y[3] doubleValue]-[y[1] doubleValue]);
        return ax>ay?NSOrderedAscending:ax<ay?NSOrderedDescending:NSOrderedSame;
    }];
    NSMutableArray *labels=[NSMutableArray arrayWithCapacity:_districts.count];
    for(NSDictionary *district in _districts){
        SKLabelNode *label=MapText(district[@"name"],13,MapInk(),YES);
        label.horizontalAlignmentMode=SKLabelHorizontalAlignmentModeCenter;label.verticalAlignmentMode=SKLabelVerticalAlignmentModeCenter;
        label.name=@"HarborMap:district";label.zPosition=2;
        SKShapeNode *paper=MapPanel(CGRectInset(label.frame,-3,-1),[MapPaper() colorWithAlphaComponent:.83]);
        paper.zPosition=-1;[label addChild:paper];[_cropContent addChild:label];[labels addObject:label];
    }
    _districtLabels=[labels copy];
}
- (void)setRoadRoute:(HNavigationRoute *)route personal:(BOOL)personal requested:(BOOL)requested district:(NSString *)district {
    _route=route;_routePersonal=personal;_routeRequested=requested;_district=district;
    [_roadRoute setRoadRoute:route personal:personal];
}
- (NSValue *)waypoint {return _waypoint;}
- (CGFloat)mapScale {return _fit*_zoom;}
- (CGPoint)project:(CGPoint)world {
    CGFloat scale=[self mapScale];CGPoint delta=PointSub(world,_center);
    return PointAdd(RectCenter(_pane),CGPointMake(delta.x*scale,-delta.y*scale));
}
- (CGPoint)worldAt:(CGPoint)screen {
    CGFloat scale=fmax(.0001,[self mapScale]);CGPoint delta=PointSub(screen,RectCenter(_pane));
    return PointAdd(_center,CGPointMake(delta.x/scale,-delta.y/scale));
}
- (void)clampCenter {
    CGFloat scale=[self mapScale];if(scale<=0)return;
    CGPoint half=CGPointMake(_pane.size.width/(2*scale),_pane.size.height/(2*scale));
    _center=ClampPoint(_center,PointAdd(_low,half),PointSub(_high,half));
}
- (void)openAt:(CGPoint)player {
    _zoom=1;_center=PointScale(PointAdd(_low,_high),.5);_cursor=_waypoint?UnboxPoint(_waypoint):ClampPoint(player,_low,_high);_panActive=NO;
    if(!_restartDone){_restartArmed=_restartRequested=NO;[self setRestartLabel:@"harbor.map.restart"];}
}
- (void)layoutIn:(CGRect)safe {
    _safe=safe;_shade.size=self.scene.size;_shade.position=CGPointZero;
    const CGFloat pad=24,gap=18;
    CGFloat left=CGRectGetMinX(safe)+pad,right=CGRectGetMaxX(safe)-pad,top=CGRectGetMaxY(safe)-pad,bottom=CGRectGetMinY(safe)+pad;
    _title.position=CGPointMake(left,top);_subtitle.position=CGPointMake(left,top-37);
    _close.position=CGPointMake(right-70,top-17);
    CGFloat bodyTop=top-74,bodyHeight=bodyTop-bottom;
    BOOL wide=right-left>=780;
    CGFloat panelWidth=wide?fmin(362,(right-left)*.34):right-left;
    CGFloat panelHeight=wide?bodyHeight:fmin(208,bodyHeight*.42);
    CGRect panel=CGRectMake(right-panelWidth,bottom,panelWidth,panelHeight);
    CGRect available=wide?CGRectMake(left,bottom,panel.origin.x-left-gap,bodyHeight):CGRectMake(left,CGRectGetMaxY(panel)+gap,right-left,bodyHeight-panelHeight-gap);
    CGPoint span=PointSub(_high,_low);
    _fit=fmax(.0001,fmin(available.size.width/span.x,available.size.height/span.y));
    CGSize mapSize=CGSizeMake(span.x*_fit,span.y*_fit);
    CGPoint center=RectCenter(available);_pane=CGRectMake(center.x-mapSize.width/2,center.y-mapSize.height/2,mapSize.width,mapSize.height);
    if(wide){
        // Treat map and brief as one centered composition, rather than
        // leaving an empty strip between the square map and a distant panel.
        CGFloat groupLeft=CGRectGetMidX(safe)-(mapSize.width+gap+panelWidth)/2;
        _pane.origin.x=groupLeft;panel.origin.x=CGRectGetMaxX(_pane)+gap;
        _title.position=CGPointMake(groupLeft,top);_subtitle.position=CGPointMake(groupLeft,top-37);
        _close.position=CGPointMake(CGRectGetMaxX(panel)-70,top-17);
    }
    BOOL localPaths=_flatClip||getenv("HARBOR_HUD_QA_LOCAL_PATHS");
    CGPathRef path=CGPathCreateWithRect(localPaths?(CGRect){.size=_pane.size}:_pane,NULL);
    _frame.position=localPaths?_pane.origin:CGPointZero;_frame.path=path;
    if(_rectangularMask) {
        _crop.position=_pane.origin; _cropContent.position=CGPointMake(-_pane.origin.x,-_pane.origin.y);
        _rectangularMask.size=_pane.size;
    } else if(_mask){CGPathRef abs=CGPathCreateWithRect(_pane,NULL);_mask.path=abs;CGPathRelease(abs);}
    CGPathRelease(path);
    _panel.position=localPaths?panel.origin:CGPointZero;
    path=CGPathCreateWithRoundedRect(localPaths?(CGRect){.size=panel.size}:panel,6,6,NULL);_panel.path=path;CGPathRelease(path);
    if(_flatClip){
        CGSize size=self.scene.size;CGFloat x0=CGRectGetMinX(_pane),x1=CGRectGetMaxX(_pane),y0=CGRectGetMinY(_pane),y1=CGRectGetMaxY(_pane);
        CGRect outside[]={CGRectMake(0,0,x0,size.height),CGRectMake(x1,0,MAX(0,size.width-x1),size.height),
          CGRectMake(x0,0,_pane.size.width,y0),CGRectMake(x0,y1,_pane.size.width,MAX(0,size.height-y1))};
        for(int i=0;i<4;i++){_surround[i].size=outside[i].size;_surround[i].position=outside[i].origin;
            _surround[i].hidden=getenv("HARBOR_HUD_QA_REFERENCE_LAYERS")!=NULL;}
    }
    _north.position=CGPointMake(CGRectGetMinX(_pane)+10,CGRectGetMaxY(_pane)-10);
    _scaleBar.position=CGPointMake(CGRectGetMinX(_pane)+10,CGRectGetMinY(_pane)+24);
    _plus.position=CGPointMake(CGRectGetMaxX(_pane)-20,CGRectGetMaxY(_pane)-20);
    _minus.position=CGPointMake(CGRectGetMaxX(_pane)-20,CGRectGetMaxY(_pane)-56);
    CGFloat inset=18, textWidth=wide?panelWidth-2*inset:panelWidth*.58-2*inset;
    CGFloat textX=panel.origin.x+inset,panelTop=CGRectGetMaxY(panel);
    _briefTitle.position=CGPointMake(textX,panelTop-inset);
    _brief.position=CGPointMake(textX,panelTop-inset-27);
    // SpriteKit caches its text layout across changes of wrap width. Force a
    // new layout when a device resizes, even when the mission brief is static.
    NSString *brief=_brief.text;_brief.text=nil;_brief.preferredMaxLayoutWidth=textWidth;
    _brief.numberOfLines=wide?(_districts.count?11:12):(_districts.count?4:5);_brief.text=brief;
    _distance.position=CGPointMake(textX,wide?bottom+(_districts.count?254:228):bottom+(_districts.count?68:48));
    _destination.position=CGPointMake(textX,wide?bottom+231:bottom+47);
    NSString *distance=_distance.text,*destination=_destination.text;
    _distance.text=nil;_destination.text=nil;
    _distance.preferredMaxLayoutWidth=textWidth;_destination.preferredMaxLayoutWidth=textWidth;
    _distance.text=distance;_destination.text=destination;
    _controls.position=CGPointMake(textX,bottom+76);
    NSString *controls=_controls.text;_controls.text=nil;_controls.preferredMaxLayoutWidth=textWidth;_controls.text=controls;
    _controls.hidden=!wide;
    CGFloat buttonWidth=_restartAvailable?fmin(140,(panelWidth-2*inset-8)/2):140;
    BOOL showRestart=_restartAvailable&&buttonWidth>=60;
    if(!showRestart)buttonWidth=140;
    _restartWidth=buttonWidth;FitMapButton(_clear,buttonWidth);FitMapButton(_restart,buttonWidth);
    _clear.position=CGPointMake(textX+buttonWidth/2,bottom+23);
    _restart.position=CGPointMake(CGRectGetMaxX(panel)-inset-buttonWidth/2,bottom+23);
    _restart.hidden=!showRestart;
    for(NSUInteger i=0;i<_legend.count;i++) {
        CGFloat x=wide?textX:panel.origin.x+panelWidth*.62;
        CGFloat y=wide?bottom+196-24*i:panelTop-inset-27*i;
        _legend[i].position=CGPointMake(x,y);
    }
    _rulerScale=0;[self clampCenter];
}
- (void)redraw {
    if(_fit<=0)return;
    CGFloat scale=[self mapScale];CGPoint span=PointSub(_high,_low);
    _chart.size=CGSizeMake(span.x*scale,span.y*scale);_chart.position=[self project:PointScale(PointAdd(_low,_high),.5)];
    _roadRoute.position=[self project:CGPointZero];[_roadRoute setScale:scale];[_roadRoute setPointsPerMetre:scale];
    // Name authored districts at their map positions. Small coastal strips
    // and overlapping labels become readable when zoomed, not a text pile.
    NSMutableArray<NSValue *> *occupied=[NSMutableArray array];
    for(NSUInteger i=0;i<_districtLabels.count;i++){
        SKLabelNode *label=_districtLabels[i];NSArray *b=_districts[i][@"bounds"];
        CGFloat w=[b[2] doubleValue]-[b[0] doubleValue],h=[b[3] doubleValue]-[b[1] doubleValue];
        label.position=[self project:CGPointMake([b[0] doubleValue]+w*.5,[b[1] doubleValue]+h*.5)];
        CGRect r=CGRectInset(label.frame,-4,-2);
        BOOL fits=w*scale>=r.size.width&&h*scale>=r.size.height&&CGRectContainsRect(CGRectInset(_pane,7,7),r);
        if(fits)for(NSValue *old in occupied)if(CGRectIntersectsRect(UnboxRect(old),r)){fits=NO;break;}
        label.hidden=!fits;if(fits)[occupied addObject:BoxRect(r)];
    }
    _player.position=[self project:_last.position];_player.zRotation=-_last.yaw;
    _parked.hidden=!_last.hasParked;_parked.position=[self project:_last.parked];
    for(int i=0;i<3;i++){_targets[i].hidden=i>=_last.targetCount;if(i<_last.targetCount)_targets[i].position=[self project:_last.targets[i]];}
    _pin.hidden=!_waypoint;if(_waypoint)_pin.position=[self project:UnboxPoint(_waypoint)];
    _crosshair.position=[self project:_cursor];_clear.alpha=_waypoint?1:.4;
    if(_rulerScale!=scale){
        // A real scale bar in round world metres, never a fabricated route length.
        CGFloat metres=100/scale,power=pow(10,floor(log10(metres))),rounded=metres/power;
        metres=power*(rounded>=5?5:rounded>=2?2:1);
        CGPoint bar=CGPointMake(CGRectGetMinX(_pane)+10,CGRectGetMinY(_pane)+9);
        if(_flatClip||getenv("HARBOR_HUD_QA_LOCAL_PATHS")){_ruler.position=bar;bar=CGPointZero;}
        CGFloat spanPixels=metres*scale;
        CGMutablePathRef path=CGPathCreateMutable();
        CGPathMoveToPoint(path,NULL,bar.x,bar.y+4);CGPathAddLineToPoint(path,NULL,bar.x,bar.y);
        CGPathAddLineToPoint(path,NULL,bar.x+spanPixels,bar.y);CGPathAddLineToPoint(path,NULL,bar.x+spanPixels,bar.y+4);
        _ruler.path=path;CGPathRelease(path);_rulerScale=scale;
        _scaleBar.text=[NSString stringWithFormat:L10n(@"harbor.map.scale"),(int)lround(metres)];
    }
    NSString *distance=nil,*destination=nil;
    if(_route){
        int seconds=(int)lroundf(_route.seconds);
        distance=[NSString stringWithFormat:L10n(@"harbor.map.route_estimate"),HMapDistance(_route.metres),seconds/60,seconds%60];
        destination=_district.length&&_route.road.length?[NSString stringWithFormat:@"%@ · %@",_district,_route.road]:(_district?:_route.road);
        if(fabsf(_route.goalLevelDelta)>2.25f)destination=[NSString stringWithFormat:@"%@ · %@",_route.goalLevelDelta>0?L10n(@"harbor.map.upper_road"):L10n(@"harbor.map.lower_road"),destination?:@""];
        if(_route.goalAccess>9)destination=[NSString stringWithFormat:L10n(@"harbor.map.road_access"),HMapDistance(_route.goalAccess),destination?:@""];
    }else if(_routeRequested){distance=L10n(@"harbor.map.no_road_route");destination=_district;}
    else distance=_waypoint?[NSString stringWithFormat:L10n(@"harbor.map.distance"),(int)lround(PointDistance(_last.position,UnboxPoint(_waypoint)))]:L10n(@"harbor.map.no_waypoint");
    _distance.fontColor=_routePersonal||!_routeRequested?MapBlue():MapGold();
    if(![_distance.text isEqualToString:distance])_distance.text=distance;
    if(![_destination.text isEqualToString:destination])_destination.text=destination;
    _destination.hidden=!destination.length;
}
- (void)updateFrame:(HarborHUDFrame)frame safe:(CGRect)safe brief:(NSString *)brief {
    _last=frame;if(!CGRectEqualToRect(_safe,safe))[self layoutIn:safe];
    NSString *text=brief?:L10n(@"harbor.map.explore");if(![_brief.text isEqualToString:text])_brief.text=text;[self redraw];
}
- (void)moveCursor:(CGPoint)delta {
    CGFloat scale=[self mapScale];if(scale<=0)return;
    _cursor=ClampPoint(PointAdd(_cursor,CGPointMake(delta.x/scale,-delta.y/scale)),_low,_high);
    CGPoint cursor=[self project:_cursor];CGRect inner=CGRectInset(_pane,18,18);
    CGPoint clamped=ClampPoint(cursor,inner.origin,CGPointMake(CGRectGetMaxX(inner),CGRectGetMaxY(inner)));
    CGPoint excess=PointSub(cursor,clamped);
    _center=PointAdd(_center,CGPointMake(excess.x/scale,-excess.y/scale));[self clampCenter];[self redraw];
}
- (void)confirmWaypoint {_waypoint=BoxPoint(_cursor);[self redraw];}
- (void)clearWaypoint {_waypoint=nil;[self redraw];}
- (void)zoom:(CGFloat)logScale at:(CGPoint)screen {
    if(!isfinite(logScale)||_fit<=0)return;
    if(!CGRectContainsPoint(_pane,screen))screen=RectCenter(_pane);
    CGPoint world=[self worldAt:screen];_zoom=fmin(5,fmax(1,_zoom*exp(logScale)));
    CGFloat scale=[self mapScale];CGPoint delta=PointSub(screen,RectCenter(_pane));
    _center=PointAdd(world,CGPointMake(-delta.x/scale,delta.y/scale));[self clampCenter];[self redraw];
}
- (void)beginPan:(CGPoint)screen {_panActive=CGRectContainsPoint(_pane,screen);_panLast=screen;}
- (void)pan:(CGPoint)screen {
    if(!_panActive||_fit<=0)return;
    CGPoint delta=PointSub(screen,_panLast);_panLast=screen;
    CGFloat scale=[self mapScale];_center=PointAdd(_center,CGPointMake(-delta.x/scale,delta.y/scale));[self clampCenter];[self redraw];
}
- (void)endPan {_panActive=NO;}
- (void)setRestartLabel:(NSString *)key {
    SKLabelNode *label=(SKLabelNode *)_restart.children.firstObject;
    label.text=L10n(key);FitMapButton(_restart,_restartWidth>0?_restartWidth:140);
}
- (void)setCheckpointResetAvailable:(BOOL)available {
    _restartAvailable=available;_restart.hidden=!available;
    if(available)_controls.text=L10n(@"harbor.map.controls_save");
}
- (void)confirmCheckpointRestart {
    if(!_restartAvailable||_restartDone||_restartRequested)return;
    if(!_restartArmed){_restartArmed=YES;[self setRestartLabel:@"harbor.map.restart_confirm"];return;}
    _restartRequested=YES;_restartArmed=NO;
}
- (void)cancelCheckpointRestart {
    if(!_restartDone&&(_restartArmed||_restartRequested)){_restartArmed=_restartRequested=NO;[self setRestartLabel:@"harbor.map.restart"];}
}
- (BOOL)consumeCheckpointRestart {
    BOOL requested=_restartRequested;_restartRequested=NO;return requested;
}
- (void)checkpointResetFinished:(BOOL)success {
    _restartDone=success;
    [self setRestartLabel:success?@"harbor.map.restart_next":@"harbor.map.restart_failed"];
}
- (BOOL)click:(CGPoint)screen {
    if(!_restart.hidden&&[_restart containsPoint:screen]){[self confirmCheckpointRestart];return NO;}
    if(_restartArmed)[self cancelCheckpointRestart];
    if([_close containsPoint:screen])return YES;
    if([_clear containsPoint:screen]){[self clearWaypoint];return NO;}
    if([_plus containsPoint:screen]||[_minus containsPoint:screen]){[self zoom:[_plus containsPoint:screen]?.35:-.35 at:RectCenter(_pane)];return NO;}
    if(CGRectContainsPoint(_pane,screen)){_cursor=ClampPoint([self worldAt:screen],_low,_high);[self confirmWaypoint];}
    return NO;
}
@end
