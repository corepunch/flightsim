#import "UI.h"
#import "Shop.h"
#import "Audio.h"
#import <ImageIO/ImageIO.h>

static const CGFloat HangarGap = 8, HangarTabHeight = 38;

static NSString *Credits(NSInteger amount) {
    return [@"₵" stringByAppendingString:[NSNumberFormatter localizedStringFromNumber:@(amount)
                                                                         numberStyle:NSNumberFormatterDecimalStyle]];
}

static SKSpriteNode *HangarArtwork(int cell, CGRect frame) {
    if (cell < 0 || cell >= ShopArtColumns * ShopArtRows) return nil;
    NSURL *url = FSURL(@"UI/Hangar", @"catalog-atlas", @"png");
    if (!url) return nil;
    static NSCache<NSURL *, SKTexture *> *textures;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        textures = [NSCache new];
        textures.countLimit = 4;
    });
    SKTexture *texture = [textures objectForKey:url];
    if (!texture) {
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
        CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
        if (source) CFRelease(source);
        if (!image) return nil;
        texture = [SKTexture textureWithCGImage:image];
        CGImageRelease(image);
        [textures setObject:texture forKey:url];
    }
    CGFloat width = 1.0 / ShopArtColumns, height = 1.0 / ShopArtRows;
    // Atlas cells count down from the top left. SpriteKit samples from the bottom left.
    CGRect tile = CGRectMake((cell % ShopArtColumns) * width, (ShopArtRows - 1 - cell / ShopArtColumns) * height,
                              width, height);
    // Leave a sampling gutter around each thumbnail while removing blank atlas padding.
    tile = CGRectInset(tile, width / 32, height / 32);
    SKSpriteNode *sprite = [SKSpriteNode spriteNodeWithTexture:[SKTexture textureWithRect:tile inTexture:texture]];
    CGFloat scale = MIN(CGRectGetWidth(frame) / sprite.size.width, CGRectGetHeight(frame) / sprite.size.height);
    [sprite setScale:scale];
    sprite.position = RectCenter(frame);
    return sprite;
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

// The shelf owns the clipped card strip and keeps its offset across wallet updates.
@interface HangarShelf : SKNode
@property (nonatomic) CGFloat offset;
- (void)layoutIn:(CGRect)area viewportWidth:(CGFloat)viewportWidth
            cards:(NSArray<SKNode *> *)cards categories:(NSArray<NSString *> *)titles
       category:(NSUInteger)category cardWidth:(CGFloat)width cardHeight:(CGFloat)height;
- (NSUInteger)cardAt:(CGPoint)point;
- (NSUInteger)categoryAt:(CGPoint)point;
- (BOOL)containsCardsAt:(CGPoint)point;
- (void)revealCard:(NSUInteger)index;
- (void)beginDrag;
- (void)dragToOffset:(CGFloat)offset;
- (void)endDragWithMomentum:(BOOL)momentum;
- (void)advanceScrolling;
@end

@implementation HangarShelf {
    SKNode *_row;
    CGRect _viewport;
    NSArray<NSValue *> *_categoryFrames;
    CGFloat _step, _cardWidth, _limit, _leading;
    NSUInteger _count;
    HorizontalScrollMotion _motion;
    CFTimeInterval _dragSampleTime, _scrollTime;
    CGFloat _dragSampleOffset, _dragVelocity;
    BOOL _tracking;
}

- (void)layoutIn:(CGRect)area viewportWidth:(CGFloat)viewportWidth
            cards:(NSArray<SKNode *> *)cards categories:(NSArray<NSString *> *)titles
       category:(NSUInteger)category cardWidth:(CGFloat)width cardHeight:(CGFloat)height {
    [self removeAllChildren];
    const CGFloat gap = HangarGap, tabHeight = HangarTabHeight;
    CGFloat tabBottom = CGRectGetMinY(area);
    _viewport = CGRectMake(0, tabBottom + tabHeight + gap, viewportWidth, height);
    _row = [SKNode node];
    SKCropNode *crop = [SKCropNode node];
    SKSpriteNode *mask = [SKSpriteNode spriteNodeWithColor:SKColor.whiteColor size:_viewport.size];
    mask.position = RectCenter(_viewport);
    crop.maskNode = mask;
    [crop addChild:_row];
    [self addChild:crop];
    _cardWidth = width;
    _step = width + gap;
    _count = cards.count;
    CGFloat contentWidth = _step * _count - gap;
    // The safe area supplies the resting gutters; the clip and touch area span the display.
    _limit = MAX(0, contentWidth - CGRectGetWidth(area));
    _leading = MAX(CGRectGetMinX(area), CGRectGetMidX(area) - contentWidth / 2);
    for (NSUInteger i = 0; i < _count; i++) {
        cards[i].position = CGPointMake(i * _step, 0);
        [_row addChild:cards[i]];
    }
    [self positionCards];

    CGFloat tabsWidth = MIN(CGRectGetWidth(area), 960);
    CGFloat tabStep = tabsWidth / titles.count;
    CGFloat left = CGRectGetMidX(area) - tabsWidth / 2;
    NSMutableArray *frames = [NSMutableArray arrayWithCapacity:titles.count];
    for (NSUInteger i = 0; i < titles.count; i++) {
        CGRect tab = CGRectMake(left + i * tabStep + 2, tabBottom,
                                tabStep - 4, tabHeight);
        CGFloat fontSize = tabStep < 85 ? 11 : 14;
        NSString *title = titles[i].localizedUppercaseString;
        if (i == category) {
            [self addChild:UISkinSurfaceWithAccent(tab, UIButtonFilled, UISelectionCyan)];
            SKLabelNode *label = UIButtonLabel(title, fontSize, RectCenter(tab));
            label.fontColor = UISkinOnAccent();
            UIFitControlLabel(label, CGRectGetWidth(tab) - 12);
            [self addChild:label];
        } else [self addChild:UISkinButton(tab, title, UIButtonQuiet, fontSize, 1)];
        [frames addObject:BoxRect(tab)];
    }
    _categoryFrames = frames;
}

- (void)positionCards {
    _row.position = PointAdd(_viewport.origin, CGPointMake(_leading - _motion.offset, 0));
}

- (CGFloat)offset { return _motion.offset; }

- (void)setOffset:(CGFloat)offset {
    _motion = (HorizontalScrollMotion){ .offset = MAX(0, MIN(_limit, offset)) };
    [self positionCards];
}

- (void)beginDrag {
    _tracking = YES;
    _motion.velocity = _dragVelocity = 0;
    _dragSampleTime = CACurrentMediaTime();
    _dragSampleOffset = _motion.offset;
}

- (void)dragToOffset:(CGFloat)offset {
    if (!_tracking || _limit <= 0) return;
    CFTimeInterval now = CACurrentMediaTime();
    _motion.offset = HorizontalScrollRubberBand(offset, _limit, CGRectGetWidth(_viewport));
    if (now - _dragSampleTime >= 1.0 / 120) {
        CGFloat sample = (_motion.offset - _dragSampleOffset) / (now - _dragSampleTime);
        _dragVelocity = 0.72 * sample + 0.28 * _dragVelocity;
        _dragSampleTime = now;
        _dragSampleOffset = _motion.offset;
    }
    [self positionCards];
}

- (void)endDragWithMomentum:(BOOL)momentum {
    if (!_tracking) return;
    _tracking = NO;
    _scrollTime = CACurrentMediaTime();
    if (momentum && _scrollTime - _dragSampleTime < 0.09)
        _motion.velocity = MAX(-2500, MIN(2500, _dragVelocity));
}

- (void)advanceScrolling {
    CFTimeInterval now = CACurrentMediaTime();
    NSTimeInterval elapsed = _scrollTime ? MIN(0.05, now - _scrollTime) : 0;
    _scrollTime = now;
    if (_tracking) return;
    _motion = HorizontalScrollStep(_motion, _limit, elapsed);
    [self positionCards];
}

- (void)revealCard:(NSUInteger)index {
    CGFloat start = index * _step, end = start + _cardWidth;
    CGFloat visibleWidth = CGRectGetWidth(_viewport) - 2 * _leading;
    if (start < self.offset) self.offset = start;
    else if (end > self.offset + visibleWidth) self.offset = end - visibleWidth;
}

- (BOOL)containsCardsAt:(CGPoint)point { return CGRectContainsPoint(_viewport, point); }

- (NSUInteger)cardAt:(CGPoint)point {
    if (![self containsCardsAt:point]) return NSNotFound;
    CGFloat x = PointSub(point, _row.position).x;
    if (x < 0 || _step <= 0) return NSNotFound;
    NSUInteger index = (NSUInteger)(x / _step);
    return index < _count && x - index * _step < _cardWidth ? index : NSNotFound;
}

- (NSUInteger)categoryAt:(CGPoint)point {
    for (NSUInteger i = 0; i < _categoryFrames.count; i++)
        if (CGRectContainsPoint(UnboxRect(_categoryFrames[i]), point)) return i;
    return NSNotFound;
}
@end

static SKNode *HangarReadout(NSString *name, NSString *value, CGFloat width, BOOL price, BOOL compact) {
    SKNode *row = [SKNode node];
    CGFloat height = price ? (compact ? 21 : 25) : (compact ? 16 : 21);
    CGRect bounds = CGRectMake(0, -height, width, height);
    if (price) {
        SKShapeNode *plate = UISkinCard(bounds, NO);
        plate.fillColor = UIColorWithOpacity(UIInk, 0.13);
        plate.strokeColor = SKColor.clearColor;
        [row addChild:plate];
    } else {
        SKSpriteNode *line = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIInk, 0.19) size:CGSizeMake(width, 0.5)];
        line.position = CGPointMake(width / 2, -height);
        [row addChild:line];
    }
    CGFloat inset = price ? 7 : 3;
    SKLabelNode *label = ShowroomLabel(name.localizedUppercaseString, compact ? 9 : 11,
        UIColorWithOpacity(UIWhite, 0.65), width * 0.55 - inset, YES);
    SKLabelNode *amount = ShowroomLabel(value, compact ? 11 : 13, SKColor.whiteColor, width * 0.45 - inset, YES);
    label.verticalAlignmentMode = amount.verticalAlignmentMode = SKLabelVerticalAlignmentModeCenter;
    amount.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeRight;
    label.position = CGPointMake(inset, -height / 2);
    amount.position = CGPointMake(width - inset, -height / 2);
    [row addChild:label];
    [row addChild:amount];
    return row;
}

static NSArray<SKNode *> *HangarCardRows(const ShopItem *item, const ShipDef *equippedShip, ShopOffer offer,
                                        CGFloat width, BOOL compact, NSString *message) {
    CGFloat textWidth = width - 2 * (compact ? 10 : 13);
    HangarItemCopy *copy = HangarItemText(offer.owned, offer.equipped, offer.unlocked, item->choice != nil, item->unlock);
    NSMutableArray<SKNode *> *rows = [NSMutableArray array];
    [rows addObject:ShowroomLabel(L10nExpand(item->title).localizedUppercaseString, compact ? 16 : 19,
                                   SKColor.whiteColor, textWidth, YES)];
    [rows addObject:HangarReadout(offer.owned ? copy.status : L10n(@"hangar.price"),
                                    offer.owned ? @"" : Credits(item->price), textWidth, YES, compact)];

    HangarGunReadout gun = HangarGunStats(item, equippedShip);
    if (gun.fireRate > 0) {
        NSString *rate = [NSString localizedStringWithFormat:@"%.1f", gun.fireRate];
        NSString *energy = [NSString localizedStringWithFormat:@"%.0f", gun.energyPerSecond];
        [rows addObject:HangarReadout(L10n(@"hangar.damage_buff"), [NSString localizedStringWithFormat:@"%+.0f%%", gun.damageBonus], textWidth, NO, compact)];
        [rows addObject:HangarReadout(L10n(@"hangar.fire_rate"), L10nFormat(@"hangar.rounds_per_second", rate), textWidth, NO, compact)];
        [rows addObject:HangarReadout(L10n(@"hangar.energy_use"), L10nFormat(@"hangar.energy_per_second", energy), textWidth, NO, compact)];
        [rows addObject:HangarReadout(L10n(@"hangar.range"), L10nFormat(@"units.m_short", (int)lroundf(gun.range)), textWidth, NO, compact)];
    } else {
        const ShipDef *ship = item->choice ? ShipDefNamed(item->choice) : NULL;
        for (NSString *stat in HangarShipStats(ship, NULL))
            [rows addObject:ShowroomLabel(stat, compact ? 11 : 13, UIColorWithOpacity(UIInk, 1), textWidth, YES)];
        [rows addObject:ShowroomLabel(HangarEquipmentDetail(item), compact ? 11 : 13,
                                       UIColorWithOpacity(UIWhite, 0.82), textWidth, NO)];
    }
    if (message.length)
        [rows addObject:ShowroomLabel(message, 11, UIColorWithOpacity(UIAmber, 1), textWidth, NO)];
    else if (!offer.unlocked)
        [rows addObject:ShowroomLabel(copy.status, compact ? 9 : 10, UIColorWithOpacity(UIWhite, 0.57), textWidth, NO)];
    else if (!offer.owned && item->price > offer.balance)
        [rows addObject:ShowroomLabel(L10nFormat(@"hangar.insufficient", Credits(item->price - offer.balance)),
                                       compact ? 9 : 10, UIColorWithOpacity(UIWhite, 0.57), textWidth, NO)];
    return rows;
}

static CGFloat HangarCardTextHeight(NSArray<SKNode *> *rows, BOOL compact) {
    CGFloat spacing = compact ? 2 : 3, height = compact ? 10 : 13;
    for (SKNode *row in rows) height += CGRectGetHeight([row calculateAccumulatedFrame]) + spacing;
    return height;
}

static SKNode *HangarCard(const ShopItem *item, NSArray<SKNode *> *rows, CGSize size,
                          CGFloat textHeight, BOOL selected) {
    SKNode *card = [SKNode node];
    CGRect bounds = CGRectInset(RectWithSize(size), 0.5, 0.5);
    [card addChild:UISkinCardWithAccent(bounds, selected, UISelectionCyan)];
    BOOL compact = size.height < 300;
    CGFloat inset = compact ? 10 : 13, spacing = compact ? 2 : 3;
    // Keep an illustration visible even when the smallest viewport clips secondary notes.
    CGFloat divider = MIN(size.height * 0.72, textHeight);
    CGRect illustration = RectInsetEdges(bounds, 5, 5, 5, divider + spacing);
    SKSpriteNode *art = HangarArtwork(item->artCell, illustration);
    if (art) [card addChild:art];

    CGFloat y = divider - spacing;
    for (SKNode *row in rows) {
        CGFloat height = CGRectGetHeight([row calculateAccumulatedFrame]);
        if (y - height < 3) break;
        row.position = CGPointMake(inset, y);
        [card addChild:row];
        y -= height + spacing;
    }
    return card;
}

@interface HangarScene () <UIScreenDelegate>
@end

@implementation HangarScene {
    UIScreenView *_screen;
    UIHover *_hover;
    HangarShelf *_shelf;
    NSArray<NSString *> *_categories;
    NSArray<NSNumber *> *_cardIndexes;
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
    NSMutableOrderedSet<NSString *> *categories = [NSMutableOrderedSet orderedSet];
    for (int i = 0; _catalog && i < _catalog->count; i++)
        [categories addObject:_catalog->items[i].category ?: @""];
    _categories = categories.array;
    _shelf = [HangarShelf node];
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
    NSUInteger card = [_cardIndexes indexOfObject:@(_selection)];
    if (card != NSNotFound) [_shelf revealCard:card];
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

- (void)layoutShelf:(CGRect)area {
    NSString *category = _catalog->items[_selection].category ?: @"";
    CGFloat available = CGRectGetWidth(area);
    // A half card at the trailing edge makes the horizontal scroll affordance visible.
    CGFloat visibleWidth = self.size.width - CGRectGetMinX(area);
    CGFloat width = MIN(available, MAX(160, (visibleWidth - 3 * HangarGap) / 3.5));
    CGFloat height = CGRectGetHeight(area) - HangarTabHeight - HangarGap;
    if (height < 90 || width < 100 || !_categories.count) return;
    NSMutableArray *cards = [NSMutableArray array], *indices = [NSMutableArray array];
    NSMutableArray<NSArray<SKNode *> *> *rows = [NSMutableArray array];
    const ShipDef *equippedShip = ShipDefNamed(CampaignHangarShip(_wallet.loadout.ship));
    CGFloat textHeight = 0;
    for (int i = 0; i < _catalog->count; i++) {
        const ShopItem *item = &_catalog->items[i];
        if (![(item->category ?: @"") isEqualToString:category]) continue;
        ShopOffer offer = ShopOfferForItem(_wallet, _catalog, item);
        NSArray *labels = HangarCardRows(item, equippedShip, offer, width, height < 300, i == _selection ? _message : nil);
        textHeight = MAX(textHeight, HangarCardTextHeight(labels, height < 300));
        [rows addObject:labels];
        [indices addObject:@(i)];
    }
    for (NSUInteger i = 0; i < indices.count; i++) {
        NSUInteger index = [indices[i] unsignedIntegerValue];
        [cards addObject:HangarCard(&_catalog->items[index], rows[i], CGSizeMake(width, height),
                                   textHeight, index == _selection)];
    }
    _cardIndexes = indices;
    NSMutableArray *titles = [NSMutableArray arrayWithCapacity:_categories.count];
    for (NSString *title in _categories) [titles addObject:L10nExpand(title)];
    [_shelf layoutIn:area viewportWidth:self.size.width cards:cards categories:titles category:[_categories indexOfObject:category]
            cardWidth:width cardHeight:height];
    [self addChild:_shelf];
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
    SKLabelNode *balance = ShowroomLabel(L10nFormat(@"hangar.remaining", Credits(remaining)), 15,
        UIColorWithOpacity(UIInk, 1), CGRectGetWidth(inset), NO);
    balance.position = PointAdd(name.position, CGPointMake(0, -35));
    [modal addChild:balance];
    CGFloat gap = 10, buttonWidth = (CGRectGetWidth(inset) - gap) / 2;
    CGRect left = CGRectMake(CGRectGetMinX(inset), CGRectGetMinY(inset), buttonWidth, 48);
    CGRect right = CGRectOffset(left, buttonWidth + gap, 0);
    _cancel = [[ShowroomButton alloc] initWithTitle:L10n(@"browser.back") rect:left
                                               look:_confirmFocused ? UIButtonQuiet : UIButtonAccent enabled:YES];
    _confirm = [[ShowroomButton alloc] initWithTitle:[NSString stringWithFormat:@"%@  ·  %@", L10n(@"hangar.buy_equip"), Credits(item->price)]
                                              rect:right look:_confirmFocused ? UIButtonFilled : UIButtonQuiet enabled:YES];
    [modal addChild:_cancel];
    [modal addChild:_confirm];
}

- (void)reload {
    if (!_catalog) return;
    [self removeAllChildren];
    [_hover reset];
    _confirm = _cancel = nil;
    _cardIndexes = nil;
    const ShopItem *item = &_catalog->items[_selection];
    ShopOffer offer = ShopOfferForItem(_wallet, _catalog, item);
    HangarItemCopy *copy = HangarItemText(offer.owned, offer.equipped, offer.unlocked, item->choice != nil, item->unlock);
    NSString *pack = _packPrice ? [NSString stringWithFormat:@"%@  ·  %@", L10n(@"hangar.pack"), _packPrice] : L10n(@"hangar.pack");
    _shownBalance = offer.balance;
    _screen = [UIScreenView screenNamed:@"hangar" size:self.size insets:self.contentInsets values:@{
        @"credits": Credits(_shownBalance), @"next": _continuation ?: @"", @"continues": @(_continuation != nil),
        @"offer": copy.action, @"canActivate": @(!_buying && offer.canActivate),
        @"pack": pack, @"hasPack": @(self.buyCredits != nil), @"canBuyPack": @(!_buying),
    } accent:UISelectionCyan delegate:self];
    if (_screen) [self addChild:_screen];
    [_screen registerHover:_hover];
    if (!_confirming) [_screen focusAction:_focusedAction];

    CGRect showroom = [_screen frameOf:@"showroom"];
    if (CGRectIsNull(showroom) || CGRectGetWidth(showroom) < 160 || CGRectGetHeight(showroom) < 100) return;
    [self layoutShelf:showroom];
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
    NSUInteger card = [_shelf cardAt:point];
    if (card < _cardIndexes.count) {
        [self selectOffer:_cardIndexes[card].unsignedIntegerValue];
        _dragOffset = _shelf.offset;
        return;
    }
    NSUInteger category = [_shelf categoryAt:point];
    if (category == NSNotFound || [_categories[category] isEqualToString:_catalog->items[_selection].category ?: @""]) return;
    for (int i = 0; i < _catalog->count; i++) {
        if ([(_catalog->items[i].category ?: @"") isEqualToString:_categories[category]]) {
            [self selectOffer:i];
            return;
        }
    }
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
