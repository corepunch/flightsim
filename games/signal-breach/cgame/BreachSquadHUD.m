#import "BreachTacticsBadge.h"
#import "Common.h"
#import "Shared.h"
#import <ImageIO/ImageIO.h>

// MARK: - Squad portraits

static SKColor *Ink(uint32_t rgb,CGFloat alpha) {
    return [SKColor colorWithRed:(rgb>>16)/255.f green:((rgb>>8)&255)/255.f blue:(rgb&255)/255.f alpha:alpha];
}

static SKShapeNode *Plate(CGSize size,CGFloat radius,SKColor *color) {
    SKShapeNode *node=[SKShapeNode shapeNodeWithRectOfSize:size cornerRadius:radius];
    node.fillColor=color;
    node.lineWidth=0;
    return node;
}

static SKTexture *Portrait(CGImageRef atlas,NSUInteger index) {
    const CGFloat w=CGImageGetWidth(atlas)/4., h=CGImageGetHeight(atlas)/4.;
    CGRect tile=CGRectMake(index%4*w,index/4*h,w,h);
    CGImageRef image=CGImageCreateWithImageInRect(atlas,CGRectInset(tile,2,2));
    if (!image) return nil;
    const size_t n=128;
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,n,n,8,0,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) { CGImageRelease(image); return nil; }
    CGRect rect=CGRectMake(0,0,n,n);
    CGPathRef mask=CGPathCreateWithRoundedRect(rect,n*.21,n*.21,NULL);
    CGContextAddPath(ctx,mask);
    CGPathRelease(mask);
    CGContextClip(ctx);
    CGContextSetRGBFillColor(ctx,.075,.15,.19,1);
    CGContextFillRect(ctx,rect);
    CGContextDrawImage(ctx,rect,image);
    CGImageRelease(image);
    CGImageRef badge=CGBitmapContextCreateImage(ctx);
    SKTexture *texture=[SKTexture textureWithCGImage:badge];
    CGImageRelease(badge);
    CGContextRelease(ctx);
    return texture;
}

static SKNode *SquadPortrait(SKTexture *texture,int number,BOOL alive,int ap,BOOL selected) {
    SKNode *unit=[SKNode node];
    SKColor *gold=Ink(0xffcd61,1), *dark=Ink(0x071218,.96);
    SKShapeNode *rim=Plate(CGSizeMake(45,45),10,dark);
    rim.strokeColor=selected ? gold : Ink(0x95b9c1,.87);
    rim.lineWidth=selected ? 2.5 : 1;
    [unit addChild:rim];
    if (texture) {
        SKSpriteNode *portrait=[SKSpriteNode spriteNodeWithTexture:texture size:CGSizeMake(41,41)];
        portrait.zPosition=1;
        [unit addChild:portrait];
    } else [unit addChild:UIButtonLabel(@(number).stringValue,16,CGPointZero)];

    const CGFloat step=42.f/BreachTacticsMaxAP, side=step-2;
    SKShapeNode *points=Plate(CGSizeMake(45,side+5),3,dark);
    points.position=CGPointMake(0,-29);
    [unit addChild:points];
    for (int i=0;i<BreachTacticsMaxAP;i++) {
        SKColor *color=alive && i<ap ? gold : Ink(0x415159,1);
        SKSpriteNode *pip=[SKSpriteNode spriteNodeWithColor:color size:CGSizeMake(side,side)];
        pip.position=CGPointMake((i-(BreachTacticsMaxAP-1)*.5)*step,0);
        pip.zPosition=1;
        [points addChild:pip];
    }
    unit.alpha=!alive ? .42 : !ap && !selected ? .72 : 1;
    return unit;
}

// MARK: - Input and layout

@implementation BreachSquadHUD {
    SKTexture *_portraits[BreachTacticsMaxUnits];
    ScreenTree *_tree;
    CGRect _targets[BreachTacticsMaxUnits+3];
    SKNode *_items[BreachTacticsMaxUnits+3], *_pressed;
    int _count;
}

// Each suit has a pool of faces in row-major order. Assign them once so
// marines wearing the same armor keep distinct portraits through casualties.
- (void)loadPortraits:(NSString *__strong const *)armor count:(int)count {
    NSURL *url=FSURL(@"environment/portraits",@"squad",@"png");
    CGImageSourceRef src=url ? CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL) : NULL;
    if (!src) return;
    CGImageRef atlas=CGImageSourceCreateImageAtIndex(src,0,NULL);
    CFRelease(src);
    if (!atlas) return;
    NSArray *suits=@[@"corporal",@"Mantis",@"Mantis",@"Bulwark",
                     @"Relay",@"Riptide",@"Warden",@"corporal",
                     @"Mantis",@"Bulwark",@"Relay",@"Riptide",
                     @"Warden",@"corporal",@"Mantis",@"Bulwark"];
    NSMutableIndexSet *used=[NSMutableIndexSet indexSet];
    for (int i=0;i<count;i++) {
        if (!armor[i]) continue;
        NSUInteger tile=[suits indexOfObject:armor[i]];
        if (tile==NSNotFound) continue;
        for (NSUInteger j=tile;j<suits.count;j++) {
            if (![used containsIndex:j] && [suits[j] isEqual:armor[i]]) { tile=j; break; }
        }
        [used addIndex:tile];
        _portraits[i]=Portrait(atlas,tile);
    }
    CGImageRelease(atlas);
}

- (void)addItem:(SKNode *)node frame:(CGRect)frame action:(NSString *)action {
    node.position=RectCenter(frame);
    node.name=action;
    _targets[_count]=frame;
    _items[_count++]=node;
    [self addChild:node];
}
- (int)indexAt:(CGPoint)point {
    if (!self.hidden) for (int i=_count-1;i>=0;i--)
        if (CGRectContainsPoint(_targets[i],point)) return i;
    return -1;
}
- (NSString *)actionAt:(CGPoint)point {
    int index=[self indexAt:point];
    return index<0 ? nil : _items[index].name;
}
- (void)pressAt:(CGPoint)point {
    int index=[self indexAt:point];
    if (index>=0 && _items[index].name.length) {
        _pressed=_items[index];
        _pressed.alpha*=.65;
    }
}
- (void)endPress {
    _pressed.alpha/=.65;
    _pressed=nil;
}
- (void)campaignMenu:(NSDictionary *)values size:(CGSize)size insets:(ScreenInsets)insets {
    NSArray *names=values[@"missions"];
    NSUInteger current=[values[@"mission"] unsignedIntegerValue];
    NSUInteger completed=[values[@"completed"] unsignedIntegerValue];
    CGFloat width=MIN(540,size.width-insets.left-insets.right-24);
    CGFloat height=size.height-insets.top-insets.bottom;
    CGFloat pitch=MIN(66,(height-96)/5);
    CGFloat left=insets.left+(size.width-insets.left-insets.right-width)*.5;
    CGFloat top=insets.bottom+(height+pitch*5)*.5;
    SKSpriteNode *shade=[SKSpriteNode spriteNodeWithColor:Ink(0x050e18,.96) size:size];
    [self addItem:shade frame:(CGRect){CGPointZero,size} action:@"missions"];
    SKLabelNode *heading=UIButtonLabel(L10n(@"tactics.missions"),19,CGPointMake(left+width*.5,top+24));
    heading.fontColor=Ink(0x87f9d9,1);
    [self addChild:heading];
    for (NSUInteger i=0;i<names.count;i++) {
        const BOOL active=i+1==current, done=(completed&(1u<<i))!=0;
        CGRect frame=CGRectMake(left+i%2*(width+8)*.5,top-(i/2+1)*pitch+3,(width-8)*.5,pitch-6);
        SKShapeNode *tile=Plate(frame.size,10,Ink(active?0x204951:0x142734,1));
        tile.strokeColor=Ink(active?0x84f7dc:0x304855,1); tile.lineWidth=active?2:1;
        SKLabelNode *number=UIButtonLabel([NSString stringWithFormat:@"%02lu  %@",(unsigned long)i+1,
            done ? L10n(@"tactics.cleared") : @""],10,CGPointMake(0,9));
        number.fontColor=Ink(done?0x84f7dc:0xffcb69,1);
        [tile addChild:number];
        SKLabelNode *name=UIButtonLabel(names[i],14,CGPointMake(0,-8));
        UIFitControlLabel(name,frame.size.width-14);
        [tile addChild:name];
        [self addItem:tile frame:frame action:[NSString stringWithFormat:@"mission-%lu",(unsigned long)i+1]];
    }
    SKLabelNode *resume=UIButtonLabel(L10n(@"tactics.resume"),15,CGPointZero);
    [self addItem:resume frame:CGRectMake(left,top-pitch*5-46,width,44) action:@"missions"];
}
- (void)layout:(CGSize)size insets:(ScreenInsets)insets values:(NSDictionary *)values
          game:(const BreachTactics *)game health:(const int *)health selected:(int)selected
         armor:(NSString *__strong const *)armor {
    [self endPress];
    [self removeAllChildren];
    while (_count>0) _items[--_count]=nil;
    if (!_tree) {
        _tree=[ScreenTree named:@"breach-tactics"];
        [self loadPortraits:armor count:game->unitCount];
    }
    if ([values[@"choosing"] boolValue]) {
        [self campaignMenu:values size:size insets:insets];
        return;
    }
    ScreenEdges safe={insets.top,insets.left,insets.bottom,insets.right};
    ScreenTreeLayout *layout=[[ScreenTreeLayout alloc] initWithTree:_tree values:values size:size safe:safe measure:nil];
    const CGFloat bottom=insets.bottom+12,left=insets.left+12,right=size.width-insets.right-12;
    const CGFloat width=right-left;
    const BOOL playing=[values[@"playing"] boolValue], ready=[values[@"ready"] boolValue];
    NSUInteger current=[values[@"mission"] unsignedIntegerValue];
    NSArray *names=values[@"missions"];
    BOOL campaign=current && current<=names.count;
    BOOL briefing=campaign && playing && game->turn==1 && size.height>600;
    if (campaign) {
        CGFloat w=MIN(310,width-4);
        CGRect frame=CGRectMake(left+(width-w)*.5,size.height-insets.top-52,w,44);
        SKShapeNode *pill=Plate(frame.size,12,Ink(0x07121b,.95));
        pill.lineWidth=1; pill.strokeColor=Ink(0x547381,.82);
        NSString *text=[NSString stringWithFormat:@"☰   %02lu / %02lu    %@",(unsigned long)current,
                        (unsigned long)names.count,names[current-1]];
        SKLabelNode *name=UIButtonLabel(text,15,CGPointZero);
        name.fontColor=Ink(0x8bf6dd,1);
        UIFitControlLabel(name,w-20);
        [pill addChild:name];
        [self addItem:pill frame:frame action:ready?@"missions":@""];
        if (briefing) {
            SKShapeNode *strip=Plate(CGSizeMake(w,42),10,Ink(0x07121b,.90));
            strip.position=CGPointMake(CGRectGetMidX(frame),frame.origin.y-24);
            SKLabelNode *hint=UIButtonLabel(values[@"briefing"],12,CGPointZero);
            hint.numberOfLines=0;
            hint.preferredMaxLayoutWidth=w-16;
            hint.lineBreakMode=NSLineBreakByWordWrapping;
            if (hint.frame.size.height>36) [hint setScale:36/hint.frame.size.height];
            [strip addChild:hint];
            [self addChild:strip];
        }
    }
    int team=0;
    if (playing) for (int i=0;i<game->unitCount;i++) if (!game->units[i].enemy) ++team;
    // Keep portrait taps off the action buttons, even on a short landscape view.
    const CGFloat low=bottom+([values[@"showOrder"] boolValue]?104:54);
    const CGFloat high=size.height-insets.top-(briefing?106:campaign?60:6);
    const CGFloat scale=1.25;
    const CGFloat pitch=MIN(65*scale,(high-low)/MAX(1,team));
    const CGFloat portraitScale=MIN(scale,pitch/60);
    const CGFloat tapWidth=MAX(44,54*portraitScale);
    const CGFloat mid=clampf((size.height+insets.bottom-insets.top)*.5,low+pitch*team*.5,high-pitch*team*.5);
    int slot=0;
    for (int i=0;team && i<game->unitCount;i++) {
        if (game->units[i].enemy) continue;
        SKNode *unit=SquadPortrait(_portraits[i],i+1,health[i]>0,game->units[i].ap,i==selected);
        [unit setScale:portraitScale];
        CGFloat y=mid+((team-1)*.5-slot++)*pitch;
        NSString *action=ready && health[i]>0 ? [NSString stringWithFormat:@"unit-%d",i] : @"";
        [self addItem:unit frame:CGRectMake(left-4,y-pitch*.5,tapWidth,pitch) action:action];
        unit.position=CGPointMake(unit.position.x,round(y+5*unit.yScale));
    }

    CGFloat buttonWidth=MIN(136,width*.4);
    SKColor *dark=Ink(0x071218,.94), *amber=Ink(0xffcc63,1), *mint=Ink(0x71fadd,1);
    for (NSUInteger i=0;i<_tree.nodes.count;i++) {
        ScreenTreeNode *item=_tree.nodes[i];
        if (item.kind!=ScreenNodeButton || [layout hiddenAt:i]) continue;
        BOOL fire=[item.action isEqualToString:@"execute"], end=[item.action isEqualToString:@"end"];
        BOOL advance=[item.action isEqualToString:@"next"];
        CGFloat w=fire ? MIN(width,250) : buttonWidth;
        CGRect frame=CGRectMake(right-w,bottom+((fire||advance)?54:0),w,46);
        SKShapeNode *button=Plate(frame.size,13,end ? amber : mint);
        button.lineWidth=1;
        button.strokeColor=Ink(0xfff1c6,.7);
        SKLabelNode *title=UIButtonLabel([layout titleAt:i],16,CGPointMake(end?-9:0,0));
        title.fontColor=dark;
        UIFitControlLabel(title,w-(end?36:20));
        [button addChild:title];
        if (end) for (int j=0;j<2;j++) {
            CGFloat x=w*.5-25+6*j;
            CGPoint chevron[]={{x-2,5},{x+2,0},{x-2,-5}};
            SKShapeNode *arrow=[SKShapeNode shapeNodeWithPoints:chevron count:3];
            arrow.strokeColor=dark; arrow.lineWidth=2;
            [button addChild:arrow];
        }
        BOOL enabled=[layout enabledAt:i];
        button.alpha=enabled ? 1 : .6;
        [self addItem:button frame:frame action:enabled ? item.action : @""];
    }
    CGFloat statusWidth=MIN(width-buttonWidth-8,238);
    SKShapeNode *plate=Plate(CGSizeMake(statusWidth,46),12,dark);
    NSString *turn=values[@"turn"];
    SKLabelNode *caption=UIButtonLabel(turn,11,CGPointMake(0,10));
    caption.fontColor=mint;
    [plate addChild:caption];
    SKLabelNode *status=UIButtonLabel(values[@"status"],14,CGPointMake(0,turn.length?-8:0));
    status.fontColor=SKColor.whiteColor;
    [status setScale:MIN(1,(statusWidth-14)/MAX(1,status.frame.size.width))];
    [plate addChild:status];
    [self addItem:plate frame:CGRectMake(left,bottom,statusWidth,46) action:@""];
}
@end
