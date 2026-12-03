#import "UI.h"
#import "Shop.h"
#import "ShopCore/ShopCore.h"
#import "Audio.h"
#import "Render.h"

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

// A skin button that shares its bounds with pointer input.
@interface ShowroomButton : SKNode
@property (nonatomic) CGRect hitRect;
@property (nonatomic) BOOL enabled;
- (instancetype)initWithTitle:(NSString *)title rect:(CGRect)rect look:(UIButtonLook)look enabled:(BOOL)enabled;
@end

@implementation ShowroomButton
- (instancetype)initWithTitle:(NSString *)title rect:(CGRect)rect look:(UIButtonLook)look enabled:(BOOL)enabled {
    if ((self = [super init])) {
        _enabled = enabled;
        _hitRect = rect;
        [self addChild:UISkinButton(rect, title, look, look == UIButtonFilled ? 17 : 14, 1)];
        self.alpha = enabled ? 1.0 : ScreenSkinDisabledOpacity;
    }
    return self;
}
@end

@interface HangarScene () <UIScreenDelegate>
@end

@implementation HangarScene {
    UIScreenView *_screen;
    UIHover *_hover;
    ShopShowroom *_showroom;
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
        self.backgroundColor = UIColorWithOpacity(UIBackground, 1);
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
    [self addChild:UISkinCard(podium, NO)];
    if (!_showroom) _showroom = [[ShopShowroom alloc] initWithViewportSize:podium.size];
    [_showroom removeFromParent];
    [_showroom layoutIn:podium];
    [_showroom showShip:item->choice equipment:item->previewModel];
    [self addChild:_showroom];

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
        [self addChild:RoundedPanel(rect, dot / 2, current ? UIColorWithOpacity(UIAccent, 1) :
                                   UIColorWithOpacity(UIWhite, 0.22), SKColor.clearColor)];
        [dots addObject:BoxRect(CGRectInset(rect, -dot / 2, -10))];
        left += w + dot;
    }
    _dotRects = dots;
    CGFloat side = MIN(40, CGRectGetWidth(podium) * 0.2);
    _previous = [[ShowroomButton alloc] initWithTitle:@"‹"
        rect:CGRectMake(CGRectGetMinX(podium) + 10, CGRectGetMidY(podium) - side / 2, side, side)
        look:UIButtonQuiet enabled:_catalog->count > 1];
    _next = [[ShowroomButton alloc] initWithTitle:@"›"
        rect:CGRectMake(CGRectGetMaxX(podium) - side - 10, CGRectGetMidY(podium) - side / 2, side, side)
        look:UIButtonQuiet enabled:_catalog->count > 1];
    [self addChild:_previous];
    [self addChild:_next];
}

- (void)layoutDetails:(CGRect)area item:(const ShopItem *)item offer:(ShopOffer)offer compact:(BOOL)compact {
    CGFloat width = CGRectGetWidth(area), top = -6;
    SKNode *content = [SKNode node];
    HangarItemCopy *copy = HangarItemText(offer.owned, offer.equipped, offer.unlocked, item->choice != nil, item->unlock);
    NSArray *lines = @[
        ShowroomLabel(copy.status ?: @"", 13, UIColorWithOpacity(offer.equipped ? UIFriendly : UIInk, 1), width, YES),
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
    _buy = [[ShowroomButton alloc] initWithTitle:title rect:_buyRect look:offer.owned ? UIButtonQuiet : UIButtonFilled
                                        enabled:!_buying && offer.canActivate];
    [content addChild:_buy];
    top = CGRectGetMinY(_buyRect) - 8;
    _credits = nil;
    _creditsRect = CGRectNull;
    if (self.buyCredits) {
        NSString *pack = _packPrice ? [NSString stringWithFormat:@"%@  ·  %@", L10n(@"hangar.pack"), _packPrice] : L10n(@"hangar.pack");
        _creditsRect = CGRectMake(0, top - ShopCreditButtonHeight, width, ShopCreditButtonHeight);
        _credits = [[ShowroomButton alloc] initWithTitle:pack rect:_creditsRect look:UIButtonAccent enabled:!_buying];
        [content addChild:_credits];
        top = CGRectGetMinY(_creditsRect) - 8;
    }
    NSString *feedback = _message ?: (offer.unlocked && !offer.owned && offer.balance < item->price ? L10n(@"hangar.insufficient") : nil);
    if (feedback) {
        SKLabelNode *label = ShowroomLabel(feedback, 13, UIColorWithOpacity(UIAccent, 1), width, NO);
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
    [modal addChild:UISkinCard(card, NO)];
    CGRect inset = CGRectInset(card, 18, 18);
    SKLabelNode *name = ShowroomLabel(L10nExpand(item->title), 23, SKColor.whiteColor, CGRectGetWidth(inset), YES);
    name.position = CGPointMake(CGRectGetMinX(inset), CGRectGetMaxY(inset) - 4);
    [modal addChild:name];
    CGFloat gap = 10, buttonWidth = (CGRectGetWidth(inset) - gap) / 2;
    CGRect left = CGRectMake(CGRectGetMinX(inset), CGRectGetMinY(inset), buttonWidth, 48);
    CGRect right = CGRectOffset(left, buttonWidth + gap, 0);
    _cancel = [[ShowroomButton alloc] initWithTitle:L10n(@"browser.back") rect:left look:UIButtonQuiet enabled:YES];
    _confirm = [[ShowroomButton alloc] initWithTitle:[NSString stringWithFormat:@"%@  ·  %@", L10n(@"hangar.buy"), Credits(item->price)]
                                              rect:right look:UIButtonFilled enabled:YES];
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
    const ShopItem *item = &_catalog->items[_selection];
    ShopOffer offer = ShopOfferForItem(_wallet, _catalog, item);
    _shownBalance = offer.balance;
    _screen = [UIScreenView screenNamed:@"hangar" size:self.size insets:self.contentInsets values:@{
        @"credits": Credits(_shownBalance), @"next": _continuation ?: @"", @"continues": @(_continuation != nil),
    } delegate:self];
    if (_screen) [self addChild:_screen];
    [_screen registerHover:_hover];

    CGRect showroom = [_screen frameOf:@"showroom"];
    if (CGRectIsNull(showroom) || CGRectGetWidth(showroom) < 160 || CGRectGetHeight(showroom) < 100) return;
    [self layoutPreview:[_screen frameOf:@"preview"] item:item];
    [self layoutDetails:[_screen frameOf:@"details"] item:item offer:offer compact:_screen.compact];
    if (_confirming) [self layoutConfirmation:showroom item:item];
}

- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {
    _command = [action isEqualToString:@"back"] ? InputActionBack : InputActionConfirm;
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
    [_screen beginAt:local];
    _swipeStart = CGRectContainsPoint(_preview, local) ? BoxPoint(local) : nil;
    _swipeEnd = local;
}
- (void)pointerDrag:(CGPoint)point { _swipeEnd = PointMultiply(point, self.size); }
- (void)pointerUp:(CGPoint)point {
    [_screen endPress];
    _pressed.alpha = _pressed.enabled ? 1 : ScreenSkinDisabledOpacity;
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
    if ([_screen activateAt:point] || _buying) return;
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
    [_showroom rotateAtTime:UIMotionReduced() ? 0 : CACurrentMediaTime()];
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
