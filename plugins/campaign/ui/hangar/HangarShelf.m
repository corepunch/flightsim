#import "ui/CampaignScreens.h"
#import <ImageIO/ImageIO.h>

static const CGFloat HangarGap = 8, HangarTabHeight = 38;

static SKSpriteNode *HangarArtwork(HangarCardItem *item, CGRect frame) {
    int cell = item.artCell;
    BOOL standalone = item.art.length > 0;
    if (!standalone && (cell < 0 || cell >= ShopArtColumns * ShopArtRows)) return nil;
    NSURL *url = FSURL(@"ui/hangar", standalone ? item.art : @"catalog-atlas", @"png");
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
    if (!standalone) {
        CGFloat width = 1.0 / ShopArtColumns, height = 1.0 / ShopArtRows;
        // Atlas cells count from the top left, and SpriteKit samples from the bottom left.
        CGRect tile = CGRectMake((cell % ShopArtColumns) * width, (ShopArtRows - 1 - cell / ShopArtColumns) * height,
                                 width, height);
        texture = [SKTexture textureWithRect:CGRectInset(tile, width / 32, height / 32) inTexture:texture];
    }
    SKSpriteNode *sprite = [SKSpriteNode spriteNodeWithTexture:texture];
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

static SKNode *HangarReadout(NSString *name, NSString *value, CGFloat width, BOOL compact) {
    SKNode *row = [SKNode node];
    CGFloat height = compact ? 16 : 21, inset = 3;
    SKSpriteNode *line = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIInk, 0.19) size:CGSizeMake(width, 0.5)];
    line.position = CGPointMake(width / 2, -height);
    [row addChild:line];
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

static NSArray<SKNode *> *HangarCardRows(HangarCardItem *item, CGFloat width, BOOL compact) {
    CGFloat textWidth = width - 2 * (compact ? 10 : 13);
    NSMutableArray<SKNode *> *rows = [NSMutableArray arrayWithObject:
        ShowroomLabel(item.title.localizedUppercaseString, compact ? 16 : 19, SKColor.whiteColor, textWidth, YES)];
    for (HangarCardReadout *readout in item.readouts)
        [rows addObject:HangarReadout(readout.label, readout.value, textWidth, compact)];
    for (NSString *stat in item.stats)
        [rows addObject:ShowroomLabel(stat, compact ? 11 : 13, UIColorWithOpacity(UIInk, 1), textWidth, YES)];
    if (item.detail.length)
        [rows addObject:ShowroomLabel(item.detail, compact ? 11 : 13, UIColorWithOpacity(UIWhite, 0.82), textWidth, NO)];
    if (item.note.length)
        [rows addObject:ShowroomLabel(item.note, item.warning ? 11 : compact ? 9 : 10,
            UIColorWithOpacity(item.warning ? UIAmber : UIWhite, item.warning ? 1 : 0.57), textWidth, NO)];
    return rows;
}

static CGFloat HangarCardTextHeight(NSArray<SKNode *> *rows, BOOL compact) {
    CGFloat spacing = compact ? 2 : 3, height = compact ? 10 : 13;
    for (SKNode *row in rows) height += CGRectGetHeight([row calculateAccumulatedFrame]) + spacing;
    return height;
}

static SKNode *HangarThumbnailBadge(HangarCardItem *item, CGRect thumbnail, BOOL compact) {
    CGFloat height = compact ? 22 : 26;
    CGFloat right = CGRectGetMaxX(thumbnail) - 7;
    CGFloat y = CGRectGetMinY(thumbnail) + height / 2 + 5;
    if (item.equipped) {
        SKShapeNode *disc = [SKShapeNode shapeNodeWithCircleOfRadius:height / 2];
        disc.fillColor = UIColorWithOpacity(UIFriendly, 1);
        disc.strokeColor = SKColor.clearColor;
        disc.position = CGPointMake(right - height / 2, y);
        CGMutablePathRef path = CGPathCreateMutable();
        CGPathMoveToPoint(path, NULL, -height * 0.20, 0);
        CGPathAddLineToPoint(path, NULL, -height * 0.06, -height * 0.13);
        CGPathAddLineToPoint(path, NULL, height * 0.22, height * 0.15);
        SKShapeNode *check = [SKShapeNode shapeNodeWithPath:path];
        CGPathRelease(path);
        check.strokeColor = UIColorWithOpacity(UIBackground, 1);
        check.lineWidth = 2;
        check.lineCap = kCGLineCapRound;
        check.lineJoin = kCGLineJoinRound;
        [disc addChild:check];
        return disc;
    }
    if (!item.badgeText.length) return nil;
    UIRGB textColor = item.insufficientFunds ? UIRed : UIWhite;
    SKNode *badge = UISkinPillWithColors(item.badgeText, height, UISelectionCyan, textColor);
    CGFloat width = UISkinPillWidth(item.badgeText, height);
    badge.position = CGPointMake(right - width / 2, y);
    return badge;
}

static SKNode *HangarCard(HangarCardItem *item, NSArray<SKNode *> *rows, CGSize size,
                          CGFloat textHeight, BOOL selected) {
    SKNode *card = [SKNode node];
    CGRect bounds = CGRectInset(RectWithSize(size), 0.5, 0.5);
    [card addChild:UISkinCardWithAccent(bounds, selected, UISelectionCyan)];
    BOOL compact = size.height < 300;
    CGFloat inset = compact ? 10 : 13, spacing = compact ? 2 : 3;
    // Keep an illustration visible even when the smallest viewport clips secondary notes.
    CGFloat divider = MIN(size.height * 0.72, textHeight);
    CGRect illustration = RectInsetEdges(bounds, 5, 5, 5, divider + spacing);
    SKSpriteNode *art = HangarArtwork(item, illustration);
    if (art) [card addChild:art];
    SKNode *badge = HangarThumbnailBadge(item, illustration, compact);
    if (badge) [card addChild:badge];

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

@implementation HangarShelf {
    SKNode *_row;
    HangarShelfModel *_model;
    NSArray<HangarCardItem *> *_items;
    CGRect _viewport;
    NSArray<NSValue *> *_categoryFrames;
    CGFloat _step, _cardWidth, _limit, _leading;
    NSUInteger _count;
    HorizontalScrollMotion _motion;
    CFTimeInterval _dragSampleTime, _scrollTime;
    CGFloat _dragSampleOffset, _dragVelocity;
    BOOL _tracking;
}

- (void)reloadIn:(CGRect)area viewportWidth:(CGFloat)viewportWidth {
    [self removeAllChildren];
    _items = nil;
    _categoryFrames = nil;
    _viewport = CGRectNull;
    _model = [self.dataSource modelForHangarShelf:self];
    if (!_model.sections.count) return;
    NSUInteger category = _model.selectedSection;
    _items = _model.sections[category].items;
    CGFloat available = CGRectGetWidth(area);
    CGFloat visibleWidth = viewportWidth - CGRectGetMinX(area);
    // Keep a partial card visible at the trailing edge when more items can scroll.
    CGFloat width = MIN(available, MAX(160, (visibleWidth - 3 * HangarGap) / 3.5));
    CGFloat height = CGRectGetHeight(area) - HangarTabHeight - HangarGap;
    BOOL compact = height < 300;
    if (height < 90 || width < 100) return;

    NSMutableArray<NSArray<SKNode *> *> *rows = [NSMutableArray arrayWithCapacity:_items.count];
    CGFloat textHeight = 0;
    for (HangarCardItem *item in _items) {
        NSArray<SKNode *> *cardRows = HangarCardRows(item, width, compact);
        textHeight = MAX(textHeight, HangarCardTextHeight(cardRows, compact));
        [rows addObject:cardRows];
    }
    NSMutableArray<SKNode *> *cards = [NSMutableArray arrayWithCapacity:_items.count];
    for (NSUInteger i = 0; i < _items.count; i++) {
        HangarCardItem *item = _items[i];
        [cards addObject:HangarCard(item, rows[i], CGSizeMake(width, height),
                                   textHeight, item.identifier == _model.selectedIdentifier)];
    }
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithCapacity:_model.sections.count];
    for (HangarShelfSection *section in _model.sections) [titles addObject:section.title];
    [self layoutIn:area viewportWidth:viewportWidth cards:cards categories:titles
          category:category cardWidth:width cardHeight:height];
}

- (void)layoutIn:(CGRect)area viewportWidth:(CGFloat)viewportWidth
            cards:(NSArray<SKNode *> *)cards categories:(NSArray<NSString *> *)titles
       category:(NSUInteger)category cardWidth:(CGFloat)width cardHeight:(CGFloat)height {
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
- (void)selectAt:(CGPoint)point {
    NSUInteger card = [self cardAt:point];
    if (card < _items.count) {
        [self.delegate hangarShelf:self didSelectItem:_items[card].identifier];
        return;
    }
    NSUInteger category = [self categoryAt:point];
    if (category < _model.sections.count && category != _model.selectedSection)
        [self.delegate hangarShelf:self didSelectSection:_model.sections[category]];
}

- (void)revealSelectedItem {
    NSInteger identifier = _model.selectedIdentifier;
    for (NSUInteger i = 0; i < _items.count; i++) {
        if (_items[i].identifier == identifier) {
            [self revealCard:i];
            return;
        }
    }
}
@end

