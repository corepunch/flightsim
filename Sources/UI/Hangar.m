#import "UI.h"
#import "Shop.h"
#import "ShopCore/ShopCore.h"
#import "Audio.h"

static const UIRGB ShowroomInk = {0.03, 0.04, 0.08};
static const UIRGB ShowroomCard = {0.075, 0.09, 0.14};
static const UIRGB ShowroomCyan = {0.10, 0.90, 1.00};
static const UIRGB ShowroomAmber = {1.00, 0.72, 0.15};
static const UIRGB ShowroomGreen = {0.30, 0.92, 0.55};

static NSString *Credits(NSInteger amount) {
    return [@"₵" stringByAppendingString:[NSNumberFormatter localizedStringFromNumber:@(amount)
                                                                         numberStyle:NSNumberFormatterDecimalStyle]];
}

static SKShapeNode *RoundedPanel(CGRect rect, CGFloat radius, SKColor *fill, SKColor *stroke) {
    SKShapeNode *node = [SKShapeNode shapeNodeWithRect:rect cornerRadius:radius];
    node.fillColor = fill;
    node.strokeColor = stroke;
    return node;
}

static SKLabelNode *ShowroomLabel(NSString *text, CGFloat fontSize, SKColor *color, CGFloat width, BOOL heading) {
    SKLabelNode *label = UIInterfaceLabel(fontSize, color, SKLabelHorizontalAlignmentModeLeft, SKLabelVerticalAlignmentModeTop);
    label.text = text;
    label.fontName = heading ? UIInterfaceBoldFont : UIBodyMediumFont;
    label.numberOfLines = heading ? 1 : 0;
    label.preferredMaxLayoutWidth = MAX(1, width);
    if (heading) UIFitControlLabel(label, width);
    return label;
}

// The dealer's filled and outlined buttons share their bounds with pointer input.
@interface ShowroomButton : SKShapeNode
@property (nonatomic) CGRect hitRect;
@property (nonatomic) BOOL enabled;
- (instancetype)initWithTitle:(NSString *)title rect:(CGRect)rect color:(UIRGB)color filled:(BOOL)filled enabled:(BOOL)enabled;
@end

@implementation ShowroomButton
- (instancetype)initWithTitle:(NSString *)title rect:(CGRect)rect color:(UIRGB)color filled:(BOOL)filled enabled:(BOOL)enabled {
    if ((self = [super init])) {
        _enabled = enabled;
        _hitRect = rect;
        CGPathRef path = CGPathCreateWithRoundedRect(rect, 10, 10, NULL);
        self.path = path;
        CGPathRelease(path);
        self.fillColor = UIColorWithOpacity(color, filled ? 1 : 0.10);
        self.strokeColor = filled ? SKColor.clearColor : UIColorWithOpacity(color, 0.8);
        self.lineWidth = 1.5;
        SKLabelNode *label = ShowroomLabel(title, filled ? 17 : 14, UIColorWithOpacity(filled ? ShowroomInk : color, 1),
                                           CGRectGetWidth(rect) - 16, YES);
        label.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeCenter;
        label.position = RectCenter(rect);
        UICenterLabelVertically(label, CGRectGetMidY(rect));
        [self addChild:label];
        self.alpha = enabled ? 1.0 : 0.35;
    }
    return self;
}
@end

@implementation HangarScene {
    TitleBar *_bar;
    UIHover *_hover;
    SKTexture *_atlas;
    TextViewport *_details;
    SKNode *_detailContent;
    ShowroomButton *_buy, *_credits, *_previous, *_next, *_confirm, *_cancel;
    __weak ShowroomButton *_pressed;
    NSArray<NSValue *> *_dotRects;
    CGRect _preview;
    CGRect _buyRect, _creditsRect;
    CGFloat _detailOffset;
    NSUInteger _selection;
    NSValue *_click, *_swipeStart;
    CGPoint _swipeEnd;
    NSString *_message, *_continuation, *_packPrice, *_receivedPrice;
    InputAction _command;
    NSInteger _purchaseResult, _shownBalance;
    BOOL _buying, _confirming;
    const ShopCatalog *_catalog;
    ShopWallet *_wallet;
}

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super initWithSize:size])) {
        _hover = [UIHover new];
        self.scaleMode = SKSceneScaleModeResizeFill;
        self.backgroundColor = UIColorWithOpacity(ShowroomInk, 1);
    }
    return self;
}

- (void)showWithContinuation:(NSString *)continuation {
    _catalog = ShopCatalogCurrent();
    _wallet = _catalog ? ShopWallet.current : nil;
    _continuation = [continuation stringByReplacingOccurrencesOfString:@"↵  " withString:@""];
    _selection = 0;
    int ship = _wallet ? _wallet.loadout.ship : 0;
    for (int i = 0; _catalog && i < _catalog->count; i++)
        if (_catalog->items[i].choice && _catalog->items[i].identifier == ship) { _selection = i; break; }
    _click = nil;
    _swipeStart = nil;
    _command = 0;
    _detailOffset = 0;
    _message = nil;
    _confirming = NO;
    if (!_atlas) {
        NSString *path = [NSBundle.mainBundle pathForResource:@"HangarItems" ofType:@"png" inDirectory:@"UI"];
#if TARGET_OS_IOS
        UIImage *image = path ? [UIImage imageWithContentsOfFile:path] : nil;
#else
        NSImage *image = path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
#endif
        if (image) _atlas = [SKTexture textureWithImage:image];
    }
    [self reload];
}

- (void)didMoveToView:(SKView *)view { [self reload]; }
- (void)didChangeSize:(CGSize)oldSize { [self reload]; }
- (void)setContentInsets:(ScreenInsets)insets { _contentInsets = insets; [self reload]; }

- (void)creditPackPriceReceived:(NSString *)price {
    @synchronized (self) { _receivedPrice = [price copy]; }
}

- (void)selectOffer:(NSUInteger)index {
    if (index == _selection) return;
    _selection = index;
    _detailOffset = 0;
    _message = nil;
    [[GameAudio shared] play:@"ui-hover"];
    [self reload];
}

- (void)page:(NSInteger)step {
    NSUInteger count = _catalog->count;
    [self selectOffer:((NSInteger)_selection + step + count) % count];
}

- (void)buyPack {
    if (_buying || !self.buyCredits) return;
    _message = nil;
    _buying = YES;
    [self reload];
    __weak HangarScene *owner = self;
    self.buyCredits(^(NSInteger status) {
        HangarScene *scene = owner;
        if (scene) @synchronized (scene) { scene->_purchaseResult = status + 1; }
    });
}

- (void)activateOffer {
    const ShopItem *item = &_catalog->items[_selection];
    ShopOffer offer = ShopOfferForItem(_wallet, _catalog, item);
    if (!_buying && offer.canActivate && !offer.owned && !_confirming) {
        _confirming = YES;
    } else {
        _confirming = NO;
        if (!ShopActivateItem(_wallet, _catalog, item)) {
            _message = L10n(@"hangar.unavailable");
            [[GameAudio shared] play:@"ui-alert"];
        } else {
            _message = nil;
            [[GameAudio shared] play:@"ui-confirm"];
        }
    }
    [self reload];
}

- (void)layoutPreview:(CGRect)area item:(const ShopItem *)item {
    _preview = CGRectInset(area, 0, 4);
    CGRect podium = RectInsetEdges(_preview, 0, 0, 0, 32);
    [self addChild:RoundedPanel(podium, 16, UIColorWithOpacity(ShowroomCard, 1),
                               UIColorWithOpacity(UIWhite, 0.09))];

    CGFloat edge = MIN(CGRectGetWidth(podium) - 40, CGRectGetHeight(podium) - 12);
    NSNumber *previewValue = item->previewParameter ? item->parameters[item->previewParameter] : nil;
    if (_atlas && item->art >= 0 && item->art < 9 && edge > 0) {
        int index = item->art;
        CGFloat cell = 1.0 / 3.0;
        CGRect tile = CGRectInset(CGRectMake((index % 3) * cell, (2 - index / 3) * cell, cell, cell), 0.001, 0.001);
        SKSpriteNode *art = [SKSpriteNode spriteNodeWithTexture:[SKTexture textureWithRect:tile inTexture:_atlas]];
        art.size = CGSizeMake(edge, edge);
        art.position = RectCenter(podium);
        [self addChild:art];
    } else if (previewValue) {
        NSString *value = [NSNumberFormatter localizedStringFromNumber:previewValue numberStyle:NSNumberFormatterDecimalStyle];
        NSString *statText = previewValue.doubleValue > 0 ? [@"+" stringByAppendingString:value] : value;
        SKLabelNode *stat = ShowroomLabel(statText, 48, UIColorWithOpacity(ShowroomCyan, 1), edge, YES);
        stat.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeCenter;
        stat.position = RectCenter(podium);
        UICenterLabelVertically(stat, CGRectGetMidY(podium));
        [self addChild:stat];
    }

    CGFloat y = CGRectGetMinY(_preview), width = CGRectGetWidth(_preview);
    CGFloat dot = MIN(ShopPageDotSize, (width - 16) / (2 * _catalog->count + 2));
    CGFloat selected = dot * ShopPageDotSelectedWidth / ShopPageDotSize;
    CGFloat total = 2 * dot * (_catalog->count - 1) + selected;
    CGFloat left = CGRectGetMidX(_preview) - total / 2;
    NSMutableArray *dots = [NSMutableArray arrayWithCapacity:_catalog->count];
    for (int i = 0; i < _catalog->count; i++) {
        BOOL current = i == _selection;
        CGFloat w = current ? selected : dot;
        CGRect rect = CGRectMake(left, y + 12, w, dot);
        [self addChild:RoundedPanel(rect, dot / 2, current ? UIColorWithOpacity(ShowroomCyan, 1) :
                                   UIColorWithOpacity(UIWhite, 0.22), SKColor.clearColor)];
        [dots addObject:BoxRect(CGRectInset(rect, -dot / 2, -10))];
        left += w + dot;
    }
    _dotRects = dots;
    CGFloat side = MIN(40, CGRectGetWidth(podium) * 0.2);
    _previous = [[ShowroomButton alloc] initWithTitle:@"‹"
        rect:CGRectMake(CGRectGetMinX(podium) + 10, CGRectGetMidY(podium) - side / 2, side, side)
        color:ShowroomCyan filled:NO enabled:_catalog->count > 1];
    _next = [[ShowroomButton alloc] initWithTitle:@"›"
        rect:CGRectMake(CGRectGetMaxX(podium) - side - 10, CGRectGetMidY(podium) - side / 2, side, side)
        color:ShowroomCyan filled:NO enabled:_catalog->count > 1];
    [self addChild:_previous];
    [self addChild:_next];
}

- (void)layoutDetails:(CGRect)area item:(const ShopItem *)item offer:(ShopOffer)offer compact:(BOOL)compact {
    CGFloat width = CGRectGetWidth(area), top = -6;
    SKNode *content = [SKNode node];
    HangarItemCopy *copy = HangarItemText(offer.owned, offer.equipped, offer.unlocked, item->choice != nil, item->unlock);
    NSArray *lines = @[
        ShowroomLabel(copy.status ?: @"", 13, UIColorWithOpacity(offer.equipped ? ShowroomGreen : ShowroomCyan, 1), width, YES),
        ShowroomLabel(L10nExpand(item->title), compact ? 24 : 32, SKColor.whiteColor, width, YES),
        ShowroomLabel(L10nExpand(item->detail), compact ? 14 : 16, UIColorWithOpacity(UIWhite, 0.65), width, NO),
    ];
    for (SKLabelNode *label in lines) {
        if (!label.text.length) continue;
        label.position = CGPointMake(0, top);
        [content addChild:label];
        top -= CGRectGetHeight(label.frame) + 10;
    }
    top -= 8;
    NSString *title = offer.owned ? copy.action : [NSString stringWithFormat:@"%@  ·  %@", copy.action, Credits(item->price)];
    CGFloat buyHeight = compact ? 48 : ShopBuyButtonHeight;
    _buyRect = CGRectMake(0, top - buyHeight, width, buyHeight);
    _buy = [[ShowroomButton alloc] initWithTitle:title rect:_buyRect color:offer.owned ? ShowroomCyan : ShowroomAmber
                                         filled:!offer.owned enabled:!_buying && offer.canActivate];
    [content addChild:_buy];
    top = CGRectGetMinY(_buyRect) - 8;
    _credits = nil;
    _creditsRect = CGRectNull;
    if (self.buyCredits) {
        NSString *pack = _packPrice ? [NSString stringWithFormat:@"%@  ·  %@", L10n(@"hangar.pack"), _packPrice] : L10n(@"hangar.pack");
        _creditsRect = CGRectMake(0, top - ShopCreditButtonHeight, width, ShopCreditButtonHeight);
        _credits = [[ShowroomButton alloc] initWithTitle:pack rect:_creditsRect color:ShowroomAmber filled:NO enabled:!_buying];
        [content addChild:_credits];
        top = CGRectGetMinY(_creditsRect) - 8;
    }
    NSString *feedback = _message ?: (offer.unlocked && !offer.owned && offer.balance < item->price ? L10n(@"hangar.insufficient") : nil);
    if (feedback) {
        SKLabelNode *label = ShowroomLabel(feedback, 13, UIColorWithOpacity(ShowroomAmber, 1), width, NO);
        label.position = CGPointMake(0, top);
        [content addChild:label];
        top -= CGRectGetHeight(label.frame) + 8;
    }
    CGFloat height = CGRectGetHeight(area);
    CGFloat contentTop = CGRectGetMaxY(area) - MAX(0, (height + top) / 2);
    content.position = CGPointMake(CGRectGetMinX(area), contentTop);
    SKNode *scrollContent = [SKNode node];
    [scrollContent addChild:content];
    _detailContent = content;
    _details = [[TextViewport alloc] initWithRect:area content:scrollContent];
    _detailOffset = MIN(_detailOffset, _details.limit);
    [_details showOffset:_detailOffset];
    [self addChild:_details];
}

- (void)layoutConfirmation:(CGRect)area item:(const ShopItem *)item {
    SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:[SKColor colorWithWhite:0 alpha:0.72] size:self.size];
    shade.position = RectCenter(RectWithSize(self.size));
    SKNode *modal = [SKNode node];
    modal.zPosition = 10;
    [self addChild:modal];
    [modal addChild:shade];
    CGFloat width = MIN(420, CGRectGetWidth(area) - 24);
    CGRect card = CGRectMake(CGRectGetMidX(area) - width / 2, CGRectGetMidY(area) - 78, width, 156);
    [modal addChild:RoundedPanel(card, 16, UIColorWithOpacity(ShowroomCard, 1), UIColorWithOpacity(UIWhite, 0.15))];
    CGRect inset = CGRectInset(card, 18, 18);
    SKLabelNode *name = ShowroomLabel(L10nExpand(item->title), 23, SKColor.whiteColor, CGRectGetWidth(inset), YES);
    name.position = CGPointMake(CGRectGetMinX(inset), CGRectGetMaxY(inset) - 4);
    [modal addChild:name];
    CGFloat gap = 10, buttonWidth = (CGRectGetWidth(inset) - gap) / 2;
    CGRect left = CGRectMake(CGRectGetMinX(inset), CGRectGetMinY(inset), buttonWidth, 48);
    CGRect right = CGRectOffset(left, buttonWidth + gap, 0);
    _cancel = [[ShowroomButton alloc] initWithTitle:L10n(@"browser.back") rect:left color:ShowroomCyan filled:NO enabled:YES];
    _confirm = [[ShowroomButton alloc] initWithTitle:[NSString stringWithFormat:@"%@  ·  %@", L10n(@"hangar.buy"), Credits(item->price)]
                                              rect:right color:ShowroomAmber filled:YES enabled:YES];
    [modal addChild:_cancel];
    [modal addChild:_confirm];
}

- (void)reload {
    if (!_catalog) return;
    [self removeAllChildren];
    [_hover reset];
    _buy = _credits = _next = _previous = _confirm = _cancel = nil;
    _details = nil;
    _detailContent = nil;
    _dotRects = nil;
    _preview = CGRectNull;
    ScreenRegions regions = ScreenRegionsMake(self.size, self.contentInsets);
    const ShopItem *item = &_catalog->items[_selection];
    ShopOffer offer = ShopOfferForItem(_wallet, _catalog, item);
    _shownBalance = offer.balance;

    __weak HangarScene *owner = self;
    UIBarAction *back = [UIBarAction title:L10n(@"browser.back") icon:UICommandBack accent:ShowroomCyan handler:^{
        HangarScene *scene = owner;
        if (scene) scene->_command = InputActionBack;
    }];
    UIBarAction *next = _continuation ? [UIBarAction title:_continuation icon:UICommandNext accent:ShowroomCyan handler:^{
        HangarScene *scene = owner;
        if (scene) scene->_command = InputActionConfirm;
    }] : nil;
    _bar = [[TitleBar alloc] initWithHeader:regions.header compact:regions.compact back:back title:L10n(@"hangar.title")
                                   kicker:Credits(_shownBalance) actions:next ? @[next] : @[] rounded:YES];
    [_bar registerHover:_hover];
    [self addChild:_bar];

    CGRect body = regions.body;
    if (CGRectGetWidth(body) < 160 || CGRectGetHeight(body) < 100) return;
    CGFloat columnWidth = (CGRectGetWidth(body) - ShopColumnGutter) / 2;
    CGRect left = CGRectMake(CGRectGetMinX(body), CGRectGetMinY(body), columnWidth, CGRectGetHeight(body));
    CGRect right = CGRectOffset(left, columnWidth + ShopColumnGutter, 0);
    [self layoutPreview:left item:item];
    [self layoutDetails:right item:item offer:offer compact:regions.compact];
    if (_confirming) [self layoutConfirmation:body item:item];
}

- (ShowroomButton *)buttonAt:(CGPoint)point {
    if (_confirming) {
        if (CGRectContainsPoint(_confirm.hitRect, point)) return _confirm;
        if (CGRectContainsPoint(_cancel.hitRect, point)) return _cancel;
        return nil;
    }
    if (_previous.enabled && CGRectContainsPoint(_previous.hitRect, point)) return _previous;
    if (_next.enabled && CGRectContainsPoint(_next.hitRect, point)) return _next;
    if (!CGRectContainsPoint(_details.rect, point)) return nil;
    CGPoint local = [_detailContent convertPoint:point fromNode:self];
    if (_buy.enabled && CGRectContainsPoint(_buyRect, local)) return _buy;
    if (_credits.enabled && CGRectContainsPoint(_creditsRect, local)) return _credits;
    return nil;
}

- (void)pointerHover:(CGPoint)point { [_hover queuePointAtFraction:point]; }
- (void)pointerDown:(CGPoint)point {
    CGPoint local = PointMultiply(point, self.size);
    _pressed = [self buttonAt:local];
    _pressed.alpha = 0.8;
    if (_confirming) return;
    [_bar beginAt:local];
    _swipeStart = CGRectContainsPoint(_preview, local) ? BoxPoint(local) : nil;
    _swipeEnd = local;
}
- (void)pointerDrag:(CGPoint)point { _swipeEnd = PointMultiply(point, self.size); }
- (void)pointerUp:(CGPoint)point {
    [_bar endPress];
    _pressed.alpha = _pressed.enabled ? 1 : 0.35;
    _pressed = nil;
}
- (void)pointerCancel {
    [self pointerUp:CGPointZero];
    _swipeStart = nil;
}
- (void)pointerClick:(CGPoint)point { _click = BoxPoint(point); _swipeStart = nil; }

- (void)scrollDetails:(CGFloat)delta {
    _detailOffset = MAX(0, MIN(_details.limit, _detailOffset + delta));
    [_details showOffset:_detailOffset];
}

- (void)pointerScroll:(CGFloat)delta at:(CGPoint)point {
    if (!_confirming && CGRectContainsPoint(_details.rect, PointMultiply(point, self.size))) [self scrollDetails:delta];
}

- (void)clickAt:(CGPoint)point {
    ShowroomButton *button = [self buttonAt:point];
    if (_confirming) {
        if (button && button == _confirm) [self activateOffer];
        else if (button && button == _cancel) { _confirming = NO; [self reload]; }
        return;
    }
    if ([_bar activateAt:point] || _buying) return;
    if (button) {
        if (button == _previous) [self page:-1];
        else if (button == _next) [self page:1];
        else if (button == _buy) [self activateOffer];
        else if (button == _credits) [self buyPack];
        return;
    }
    for (NSUInteger i = 0; i < _dotRects.count; i++) {
        if (CGRectContainsPoint(UnboxRect(_dotRects[i]), point)) { [self selectOffer:i]; return; }
    }
}

- (InputAction)handle:(InputAction)actions {
    if (!_catalog) return InputActionBack;
    [_hover updateInScene:self];
    NSInteger result;
    NSString *price;
    @synchronized (self) {
        result = _purchaseResult;
        _purchaseResult = 0;
        price = _receivedPrice;
    }
    BOOL priceChanged = price && ![price isEqualToString:_packPrice];
    if (priceChanged) _packPrice = price;
    if (result) {
        _buying = NO;
        if (result == 2) _message = L10n(@"store.pending");
        if (result == 3) _message = L10n(@"store.unavailable");
    }
    if (result || priceChanged || _shownBalance != [_wallet balanceForCatalog:_catalog]) [self reload];
    if (_swipeStart && !_buying) {
        CGPoint delta = PointSub(_swipeEnd, UnboxPoint(_swipeStart));
        if (fabs(delta.x) >= 48 && fabs(delta.x) > fabs(delta.y) * 1.4) {
            _swipeStart = nil;
            [self page:delta.x < 0 ? 1 : -1];
        }
    }

    NSValue *click = _click;
    _click = nil;
    if (click) [self clickAt:PointMultiply(UnboxPoint(click), self.size)];
    else if (_confirming) {
        if (actions & InputActionBack) { _confirming = NO; [self reload]; }
        else if (actions & InputActionConfirm) [self activateOffer];
    } else if (actions & InputActionBack) _command = InputActionBack;
    else if (!_buying) {
        if (actions & InputActionLeft) [self page:-1];
        else if (actions & InputActionRight) [self page:1];
        if (actions & InputActionUp) [self scrollDetails:-45];
        if (actions & InputActionDown) [self scrollDetails:45];
        if (actions & InputActionConfirm) {
            if (_buy.enabled) [self activateOffer];
            else if (_continuation && _catalog->items[_selection].choice) _command = InputActionConfirm;
        }
        if (_continuation && (actions & InputActionSecondary)) _command = InputActionConfirm;
    }
    InputAction command = _command;
    _command = 0;
    return command;
}

@end
