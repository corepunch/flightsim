#import "Driftline.h"
#import "Common.h"

@implementation DHUD {
    DWorld *_world;
    SKLabelNode *_title, *_status, *_prompt, *_toast, *_market;
}

- (instancetype)initWithWorld:(DWorld *)world {
    if (!(self = [super initWithSize:CGSizeMake(1280, 720)])) return nil;
    _world = world;
    self.scaleMode = SKSceneScaleModeResizeFill;
    self.backgroundColor = [SKColor clearColor];
    _title = [self label:22];
    _status = [self label:16];
    _prompt = [self label:16];
    _toast = [self label:18];
    _market = [self label:15];
    _market.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _market.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _market.numberOfLines = 18;
    [self addChild:_title];
    [self addChild:_status];
    [self addChild:_prompt];
    [self addChild:_toast];
    [self addChild:_market];
    return self;
}

- (SKLabelNode *)label:(CGFloat)size {
    SKLabelNode *label = [SKLabelNode labelNodeWithFontNamed:@"Menlo-Bold"];
    label.fontSize = size;
    label.fontColor = [SKColor colorWithWhite:0.92 alpha:1];
    label.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeCenter;
    return label;
}

- (void)didChangeSize:(CGSize)oldSize {
    [self refresh];
}

- (NSString *)localized:(NSString *)key {
    if (!key.length) return @"";
    if ([key isEqualToString:@"driftline.error.lot"]) return L10n(@"driftline.error.lot");
    if ([key isEqualToString:@"driftline.error.short"]) return L10n(@"driftline.error.short");
    if ([key isEqualToString:@"driftline.error.full"]) return L10n(@"driftline.error.full");
    if ([key isEqualToString:@"driftline.error.credits"]) return L10n(@"driftline.error.credits");
    if ([key isEqualToString:@"driftline.error.hold"]) return L10n(@"driftline.error.hold");
    if ([key isEqualToString:@"driftline.error.ship"]) return L10n(@"driftline.error.ship");
    return L10n(key);
}

- (void)refresh {
    CGSize size = self.size;
    _title.position = CGPointMake(size.width * 0.5, size.height - 36);
    _status.position = CGPointMake(size.width * 0.5, size.height - 60);
    _prompt.position = CGPointMake(size.width * 0.5, 36);
    _toast.position = CGPointMake(size.width * 0.5, 64);
    _market.position = CGPointMake(28, size.height - 90);
    DTrade *trade = _world.trade;
    DShipFit *fit = [trade fitNamed:trade.ledger.ship];
    DStationDef *station = [trade stationNamed:_world.dockedStation ?: @"drift"];
    _title.text = L10n(@"driftline.title");
    _status.text = [NSString stringWithFormat:@"%@  %d CR   %@  %d/%d t   %@",
                    L10n(@"driftline.hud.credits"), trade.ledger.credits,
                    trade.ledger.ship, [trade.ledger tonnageOnShip:trade.ledger.ship], fit.cargo,
                    L10nExpand(station.name ?: @"")];
    _prompt.text = [self localized:_world.prompt];
    _toast.text = [self localized:_world.toast];
    if (_world.marketOpen) {
        NSMutableString *text = [NSMutableString stringWithFormat:@"%@\n", L10n(@"driftline.market.title")];
        NSString *marketId = _world.dockedStation ?: @"drift";
        DMarket *market = [trade marketAt:marketId];
        [trade.commodities enumerateObjectsUsingBlock:^(DCommodity *good, NSUInteger i, BOOL *stop) {
            DQuote *quote = [market quoteFor:good.identifier];
            int held = [trade.ledger quantityOf:good.identifier onShip:trade.ledger.ship];
            [text appendFormat:@"%@ %@  %d CR  %@ %d  %@ %d\n",
             i == (NSUInteger)_world.marketIndex ? @">" : @" ",
             L10nExpand(good.name), quote.price,
             L10n(@"driftline.market.stock"), quote.stock,
             L10n(@"driftline.market.hold"), held];
        }];
        [text appendString:L10n(@"driftline.market.help")];
        _market.text = text;
        _market.hidden = NO;
    } else {
        _market.hidden = YES;
    }
}

@end
