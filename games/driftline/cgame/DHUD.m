#import "Driftline.h"
#import "Common.h"

@implementation DHUD {
    DWorld *_world;
    SKLabelNode *_title, *_status, *_inspect, *_nav, *_prompt, *_toast, *_market;
}

- (instancetype)initWithWorld:(DWorld *)world {
    if (!(self = [super initWithSize:CGSizeMake(1280, 720)])) return nil;
    _world = world;
    self.scaleMode = SKSceneScaleModeResizeFill;
    self.backgroundColor = [SKColor clearColor];
    _title = [self label:22];
    _status = [self label:16];
    _inspect = [self label:15];
    _nav = [self label:15];
    _prompt = [self label:16];
    _toast = [self label:18];
    _market = [self label:14];
    _inspect.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _nav.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeRight;
    _market.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _market.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _market.numberOfLines = 20;
    for (SKLabelNode *label in @[_title, _status, _inspect, _nav, _prompt, _toast, _market])
        [self addChild:label];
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
    if ([key isEqualToString:@"driftline.error.overflow"]) return L10n(@"driftline.error.overflow");
    return L10n(key);
}

- (NSString *)economyName:(NSString *)economy {
    if ([economy isEqualToString:@"agricultural"]) return L10n(@"driftline.economy.agricultural");
    if ([economy isEqualToString:@"mining"]) return L10n(@"driftline.economy.mining");
    if ([economy isEqualToString:@"highTech"]) return L10n(@"driftline.economy.hightech");
    if ([economy isEqualToString:@"anarchy"]) return L10n(@"driftline.economy.anarchy");
    return L10n(@"driftline.economy.industrial");
}

- (void)refresh {
    CGSize size = self.size;
    _title.position = CGPointMake(size.width * 0.5, size.height - 36);
    _status.position = CGPointMake(size.width * 0.5, size.height - 60);
    _inspect.position = CGPointMake(28, size.height - 92);
    _nav.position = CGPointMake(size.width - 28, size.height - 92);
    _prompt.position = CGPointMake(size.width * 0.5, 36);
    _toast.position = CGPointMake(size.width * 0.5, 64);
    _market.position = CGPointMake(28, size.height - 118);
    DTrade *trade = _world.trade;
    DShipFit *fit = [trade fitNamed:trade.ledger.ship];
    NSString *stationId = _world.dockedStation ?: ((_world.activity == DOnFoot) ? @"drift" : nil);
    DStationDef *station = stationId ? [trade stationNamed:stationId] : nil;
    int load = [trade.ledger tonnageOnShip:trade.ledger.ship];
    _title.text = L10n(@"driftline.title");
    _status.text = [NSString stringWithFormat:@"%@  %d CR   %@  %d / %d t   %@  %@",
                    L10n(@"driftline.hud.credits"), trade.ledger.credits,
                    trade.ledger.ship, load, fit.cargo,
                    station ? L10nExpand(station.name) : L10n(@"driftline.hud.sector"),
                    station ? [self economyName:station.economy] : @""];
    _prompt.text = [self localized:_world.prompt];
    _toast.text = [self localized:_world.toast];

    DCraft *near = _world.activity == DOnFoot ? [_world nearestParkedShip] : nil;
    if (near) {
        DShipFit *nearFit = [trade fitNamed:near.identifier];
        const ShipDef *def = ShipDefNamed(near.identifier);
        NSString *name = def ? [NSString stringWithUTF8String:def->displayName] : near.identifier;
        _inspect.text = [NSString stringWithFormat:@"%@  %@\n%@ %.0f   %@ %.2f   %@ %d t   %@ %d t",
                         name, L10nExpand(nearFit.role),
                         L10n(@"driftline.inspect.speed"), def ? def->params.maxSpeed : 0,
                         L10n(@"driftline.inspect.turn"), def ? def->params.turnRate : 0,
                         L10n(@"driftline.inspect.hold"), nearFit.cargo,
                         L10n(@"driftline.inspect.aboard"), [trade.ledger tonnageOnShip:near.identifier]];
        _inspect.numberOfLines = 2;
        _inspect.hidden = NO;
    } else {
        _inspect.hidden = YES;
    }

    DBody *nav = [_world navTarget];
    if (nav && _world.activity != DOnFoot) {
        simd_float3 delta = nav.position - _world.cameraFocus;
        float dist = simd_length(delta);
        simd_float3 forward = QuatForward(_world.shipOrientation);
        simd_float3 right = simd_cross(forward, simd_make_float3(0, 1, 0));
        if (simd_length(right) > 0.01f) right = simd_normalize(right);
        float bearing = atan2f(simd_dot(delta, right), simd_dot(delta, forward)) * 180.0f / (float)M_PI;
        _nav.text = [NSString stringWithFormat:@"%@  %@\n%.0f m   %+.0f°\n%@",
                     L10n(@"driftline.nav.target"), L10nExpand(nav.name ?: nav.identifier),
                     dist, bearing, L10n(@"driftline.nav.cycle")];
        _nav.numberOfLines = 3;
        _nav.hidden = NO;
    } else {
        _nav.hidden = YES;
    }

    if (_world.marketOpen) {
        NSString *marketId = _world.dockedStation ?: @"drift";
        DStationDef *marketStation = [trade stationNamed:marketId];
        DMarket *market = [trade marketAt:marketId];
        NSMutableString *text = [NSMutableString stringWithFormat:@"%@  %@\n%@  %d CR   %@  %d / %d t\n",
                                 L10n(@"driftline.market.title"), [self economyName:marketStation.economy],
                                 L10n(@"driftline.hud.credits"), trade.ledger.credits,
                                 L10n(@"driftline.market.hold"), load, fit.cargo];
        [trade.commodities enumerateObjectsUsingBlock:^(DCommodity *good, NSUInteger i, BOOL *stop) {
            DQuote *quote = [market quoteFor:good.identifier];
            int held = [trade.ledger quantityOf:good.identifier onShip:trade.ledger.ship];
            int avg = [trade referencePrice:good.identifier];
            int delta = quote.price - avg;
            [text appendFormat:@"%@ %@  %d CR  %@ %d  %+d  %@ %d  %@ %d\n",
             i == (NSUInteger)_world.marketIndex ? @">" : @" ",
             L10nExpand(good.name), quote.price,
             L10n(@"driftline.market.avg"), avg, delta,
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
