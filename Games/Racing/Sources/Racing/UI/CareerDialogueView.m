#import "UI.h"

@implementation CareerDialogueView
- (instancetype)initWithLine:(CareerLine *)line compact:(BOOL)compact {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    NSURL *url = [NSBundle.mainBundle URLForResource:line.speaker.portrait
                                     withExtension:nil
                                      subdirectory:@"Story"];
    UIImage *image = url ? [UIImage imageWithContentsOfFile:url.path] : nil;
    UIImageView *portrait = [[UIImageView alloc] initWithImage:image];
    portrait.contentMode = UIViewContentModeScaleAspectFit;
    portrait.accessibilityElementsHidden = YES;
    portrait.hidden = image == nil;
    [portrait setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [portrait setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                             forAxis:UILayoutConstraintAxisHorizontal];
    if (image)
        [NSLayoutConstraint activateConstraints:@[
            [portrait.widthAnchor constraintEqualToConstant:compact ? 62 : 108],
            [portrait.heightAnchor constraintEqualToConstant:compact ? 78 : 130]
        ]];

    UILabel *name = [UI caps:line.speaker.name size:compact ? 11 : 13 color:UI.cyan];
    name.numberOfLines = 0;
    UILabel *role = [UI caps:line.speaker.role size:10 color:UI.faint];
    role.numberOfLines = 0;
    UILabel *quote = [UI body:line.text size:compact ? 13 : 15 color:UIColor.whiteColor];
    UIStackView *words = [UI stack:compact ? @[name, quote] : @[name, role, quote]
                              axis:UILayoutConstraintAxisVertical
                           spacing:5
                         alignment:UIStackViewAlignmentFill];
    UIStackView *row = [UI stack:@[portrait, words]
                            axis:UILayoutConstraintAxisHorizontal
                         spacing:compact ? 8 : 13
                       alignment:UIStackViewAlignmentCenter];
    CardView *card = [[CardView alloc] initWithRaised:NO];
    [card fillWith:row inset:compact ? 6 : 10];
    [self addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [card.topAnchor constraintEqualToAnchor:self.topAnchor],
        [card.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]
    ]];
    return self;
}
@end
