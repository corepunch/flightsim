#import "UI.h"
#import "Shop.h"
#import "Audio.h"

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

@interface HangarScene () <UIScreenDelegate, HangarShelfDataSource, HangarShelfDelegate>
@end

@implementation HangarScene {
    UIScreenView *_screen;
    UIHover *_hover;
    HangarShelf *_shelf;
    ShowroomButton *_confirm, *_cancel;
    __weak ShowroomButton *_pressed;
    NSUInteger _selection;
    NSValue *_click, *_dragStart;
    CGFloat _dragOffset;
    BOOL _draggingCards;
    NSString *_message, *_continuation, *_packPrice, *_receivedPrice;
    NSString *_focusedAction;
    InputAction _command;
    NSInteger _purchaseResult, _shownBalance;
    BOOL _buying, _confirming, _confirmFocused;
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
    for (int i = 0; _catalog && i < _catalog->count; i++)
        if ([_catalog->items[i].slot isEqualToString:@"primary"]) { _selection = i; break; }
    _shelf = [HangarShelf node];
    _shelf.dataSource = self;
    _shelf.delegate = self;
    _click = _dragStart = nil;
    _command = 0;
    _message = nil;
    _confirming = NO;
    _focusedAction = @"offer";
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
    NSString *previous = _catalog->items[_selection].category;
    _selection = index;
    if (![previous isEqualToString:_catalog->items[index].category]) _shelf.offset = 0;
    _focusedAction = @"offer";
    _message = nil;
    [[GameAudio shared] play:@"ui-hover"];
    [self reload];
    [_shelf revealSelectedItem];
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
    if (_buying) return;
    if (offer.canActivate && !offer.owned && !_confirming) {
        _confirming = YES;
        _confirmFocused = YES;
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

- (HangarShelfModel *)modelForHangarShelf:(HangarShelf *)shelf {
    const ShipDef *ship = ShipDefNamed(CampaignHangarShip(_wallet.loadout.ship));
    return HangarShelfModelMake(_catalog, ship, _catalog->items[_selection].identifier, _message,
        ^HangarCardFacts(const ShopItem *item) {
            ShopOffer offer = ShopOfferForItem(self->_wallet, self->_catalog, item);
            return (HangarCardFacts){ .balance = offer.balance, .owned = offer.owned,
                                      .equipped = offer.equipped, .unlocked = offer.unlocked };
        });
}

- (void)hangarShelf:(HangarShelf *)shelf didSelectItem:(int)identifier {
    for (int i = 0; i < _catalog->count; i++) {
        if (_catalog->items[i].identifier != identifier) continue;
        [self selectOffer:i];
        _dragOffset = shelf.offset;
        return;
    }
}

- (void)hangarShelf:(HangarShelf *)shelf didSelectSection:(HangarShelfSection *)section {
    if (section.items.count) [self hangarShelf:shelf didSelectItem:section.items.firstObject.identifier];
}

- (void)layoutConfirmation:(CGRect)area item:(const ShopItem *)item {
    SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:[SKColor colorWithWhite:0 alpha:0.72] size:self.size];
    shade.position = RectCenter(RectWithSize(self.size));
    SKNode *modal = [SKNode node];
    modal.zPosition = 10;
    [self addChild:modal];
    [modal addChild:shade];
    CGFloat width = MIN(420, CGRectGetWidth(area) - 24);
    CGRect card = CGRectMake(CGRectGetMidX(area) - width / 2, CGRectGetMidY(area) - 86, width, 172);
    [modal addChild:UISkinCard(card, NO)];
    CGRect inset = CGRectInset(card, 18, 18);
    SKLabelNode *name = ShowroomLabel(L10nExpand(item->title), 23, SKColor.whiteColor, CGRectGetWidth(inset), YES);
    name.position = CGPointMake(CGRectGetMinX(inset), CGRectGetMaxY(inset) - 4);
    [modal addChild:name];
    NSInteger remaining = MAX(0, [_wallet balanceForCatalog:_catalog] - item->price);
    SKLabelNode *balance = ShowroomLabel(L10nFormat(@"hangar.remaining", HangarCredits(remaining)), 15,
        UIColorWithOpacity(UIInk, 1), CGRectGetWidth(inset), NO);
    balance.position = PointAdd(name.position, CGPointMake(0, -35));
    [modal addChild:balance];
    CGFloat gap = 10, buttonWidth = (CGRectGetWidth(inset) - gap) / 2;
    CGRect left = CGRectMake(CGRectGetMinX(inset), CGRectGetMinY(inset), buttonWidth, 48);
    CGRect right = CGRectOffset(left, buttonWidth + gap, 0);
    _cancel = [[ShowroomButton alloc] initWithTitle:L10n(@"browser.back") rect:left
                                               look:_confirmFocused ? UIButtonQuiet : UIButtonAccent enabled:YES];
    _confirm = [[ShowroomButton alloc] initWithTitle:[NSString stringWithFormat:@"%@  ·  %@", L10n(@"hangar.buy_equip"), HangarCredits(item->price)]
                                              rect:right look:_confirmFocused ? UIButtonFilled : UIButtonQuiet enabled:YES];
    [modal addChild:_cancel];
    [modal addChild:_confirm];
}

- (void)reload {
    if (!_catalog) return;
    [self removeAllChildren];
    [_hover reset];
    _confirm = _cancel = nil;
    const ShopItem *item = &_catalog->items[_selection];
    ShopOffer offer = ShopOfferForItem(_wallet, _catalog, item);
    HangarItemCopy *copy = HangarItemText(offer.owned, offer.equipped, offer.unlocked, item->choice != nil, item->unlock);
    NSString *pack = _packPrice ? [NSString stringWithFormat:@"%@  ·  %@", L10n(@"hangar.pack"), _packPrice] : L10n(@"hangar.pack");
    _shownBalance = offer.balance;
    _screen = [UIScreenView screenNamed:@"hangar" size:self.size insets:self.contentInsets values:@{
        @"credits": HangarCredits(_shownBalance), @"next": _continuation ?: @"", @"continues": @(_continuation != nil),
        @"offer": copy.action, @"canActivate": @(!_buying && offer.canActivate),
        @"pack": pack, @"hasPack": @(self.buyCredits != nil), @"canBuyPack": @(!_buying),
    } accent:UISelectionCyan delegate:self];
    if (_screen) [self addChild:_screen];
    [_screen registerHover:_hover];
    if (!_confirming) [_screen focusAction:_focusedAction];

    CGRect showroom = [_screen frameOf:@"showroom"];
    if (CGRectIsNull(showroom) || CGRectGetWidth(showroom) < 160 || CGRectGetHeight(showroom) < 100) return;
    [_shelf reloadIn:showroom viewportWidth:self.size.width];
    [self addChild:_shelf];
    if (_confirming) [self layoutConfirmation:showroom item:item];
}

- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {
    if ([action isEqualToString:@"back"]) { _command = InputActionBack; return; }
    if ([action isEqualToString:@"next"]) { _command = InputActionConfirm; return; }
    _focusedAction = action;
    if ([action isEqualToString:@"offer"]) [self activateOffer];
    else if ([action isEqualToString:@"wallet"]) [self buyPack];
}

- (void)moveActionFocus:(NSInteger)step {
    NSMutableArray<NSString *> *actions = [NSMutableArray array];
    for (NSString *action in @[@"wallet", @"next", @"offer"])
        if (!CGRectIsNull([_screen frameOf:action])) [actions addObject:action];
    if (!actions.count) return;
    NSUInteger found = [actions indexOfObject:_focusedAction];
    NSInteger current = found == NSNotFound ? (NSInteger)actions.count - 1 : (NSInteger)found;
    _focusedAction = actions[(current + step + (NSInteger)actions.count) % (NSInteger)actions.count];
    [_screen focusAction:_focusedAction];
}

- (ShowroomButton *)buttonAt:(CGPoint)point {
    if (_confirming) {
        if (CGRectContainsPoint(_confirm.hitRect, point)) return _confirm;
        if (CGRectContainsPoint(_cancel.hitRect, point)) return _cancel;
        return nil;
    }
    return nil;
}

- (void)pointerHover:(CGPoint)point { [_hover queuePointAtFraction:point]; }
- (void)pointerDown:(CGPoint)point {
    CGPoint local = PointMultiply(point, self.size);
    _pressed = [self buttonAt:local];
    _pressed.alpha = 0.8;
    if (_confirming) return;
    [_screen beginAt:local];
    _dragStart = [_shelf containsCardsAt:local] ? BoxPoint(local) : nil;
    _draggingCards = NO;
    if (_dragStart) [_shelf beginDrag];
    _dragOffset = _shelf.offset;
}
- (void)pointerDrag:(CGPoint)point {
    if (!_dragStart || _buying || _confirming) return;
    CGPoint delta = PointSub(PointMultiply(point, self.size), UnboxPoint(_dragStart));
    if (!_draggingCards) _draggingCards = fabs(delta.x) > 6 && fabs(delta.x) > fabs(delta.y);
    if (_draggingCards) [_shelf dragToOffset:_dragOffset - delta.x];
}
- (void)pointerUp:(CGPoint)point {
    [_screen endPress];
    _pressed.alpha = _pressed.enabled ? 1 : ScreenSkinDisabledOpacity;
    _pressed = nil;
    if (_dragStart) [_shelf endDragWithMomentum:_draggingCards];
    _dragStart = nil;
    _draggingCards = NO;
}
- (void)pointerCancel {
    [_shelf endDragWithMomentum:NO];
    [self pointerUp:CGPointZero];
}
- (void)pointerClick:(CGPoint)point { _click = BoxPoint(point); }

- (void)pointerScrollHorizontally:(CGFloat)delta at:(CGPoint)point {
    if (!_dragStart && !_confirming && !_buying && [_shelf containsCardsAt:PointMultiply(point, self.size)])
        _shelf.offset += delta;
}

- (void)pointerScroll:(CGFloat)delta at:(CGPoint)point {
    [self pointerScrollHorizontally:delta at:point];
}

- (void)clickAt:(CGPoint)point {
    ShowroomButton *button = [self buttonAt:point];
    if (_confirming) {
        if (button && button == _confirm) [self activateOffer];
        else if (button && button == _cancel) { _confirming = NO; [self reload]; }
        return;
    }
    if ([_screen activateAt:point] || _buying) return;
    [_shelf selectAt:point];
}

- (InputAction)handle:(InputAction)actions {
    if (!_catalog) return InputActionBack;
    [_shelf advanceScrolling];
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

    NSValue *click = _click;
    _click = nil;
    if (click) [self clickAt:PointMultiply(UnboxPoint(click), self.size)];
    else if (_confirming) {
        if (actions & InputActionBack) { _confirming = NO; [self reload]; }
        else if (actions & InputActionLeft) { _confirmFocused = NO; [self reload]; }
        else if (actions & InputActionRight) { _confirmFocused = YES; [self reload]; }
        else if (actions & InputActionConfirm) {
            if (_confirmFocused) [self activateOffer];
            else { _confirming = NO; [self reload]; }
        }
    } else if (actions & InputActionBack) _command = InputActionBack;
    else if (!_buying) {
        if (actions & InputActionLeft) [self page:-1];
        else if (actions & InputActionRight) [self page:1];
        if (actions & InputActionUp) [self moveActionFocus:-1];
        else if (actions & InputActionDown) [self moveActionFocus:1];
        if (actions & InputActionConfirm) [_screen activateAction:_focusedAction];
    }
    InputAction command = _command;
    _command = 0;
    return command;
}

@end
