//
//  QuickSwitchTableViewCell.m
//  PullOverX
//
//  Created by Will Smillie on 4/8/19.
//

#import "QuickSwitchTableViewCell.h"
#import "POQuickSwitchMetrics.h"
#import "POApplicationHelper.h"

@implementation QuickSwitchTableViewCell

-(instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier{
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        POQuickSwitchMenuMetrics metrics = POQuickSwitchMetricsForDevice();
        CGFloat iconSize = MAX(16.0, [POApplicationHelper cgFloatSetting:@"iconSize" fallback:metrics.iconSize]);
        UIBlurEffect *tileBlur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
        UIVisualEffectView *tile = [[UIVisualEffectView alloc] initWithEffect:tileBlur];
        tile.translatesAutoresizingMaskIntoConstraints = NO;
        tile.layer.cornerRadius = metrics.selectionTileCornerRadius;
        tile.layer.cornerCurve = kCACornerCurveContinuous;
        tile.clipsToBounds = YES;
        tile.userInteractionEnabled = NO;
        tile.alpha = 0;
        self.tileView = tile;
        [self.contentView addSubview:self.tileView];

        self.imgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        self.imgView.translatesAutoresizingMaskIntoConstraints = NO;
        self.imgView.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:self.imgView];

        self.dividerLineView = [[UIView alloc] initWithFrame:CGRectZero];
        self.dividerLineView.translatesAutoresizingMaskIntoConstraints = NO;
        self.dividerLineView.backgroundColor = [UIColor systemRedColor];
        self.dividerLineView.layer.cornerRadius = 0.75;
        self.dividerLineView.hidden = YES;
        [self.contentView addSubview:self.dividerLineView];

        [NSLayoutConstraint activateConstraints:@[
            [tile.widthAnchor constraintEqualToConstant:metrics.selectionTileSize],
            [tile.heightAnchor constraintEqualToConstant:metrics.selectionTileSize],
            [tile.centerXAnchor constraintEqualToAnchor:self.contentView.centerXAnchor],
            [tile.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [self.imgView.widthAnchor constraintEqualToConstant:iconSize],
            [self.imgView.heightAnchor constraintEqualToConstant:iconSize],
            [self.imgView.centerXAnchor constraintEqualToAnchor:tile.centerXAnchor],
            [self.imgView.centerYAnchor constraintEqualToAnchor:tile.centerYAnchor],
            [self.dividerLineView.heightAnchor constraintEqualToConstant:1.5],
            [self.dividerLineView.centerXAnchor constraintEqualToAnchor:self.contentView.centerXAnchor],
            [self.dividerLineView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [self.dividerLineView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:8.0],
            [self.dividerLineView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-8.0],
        ]];

        self.backgroundColor = [UIColor clearColor];
        self.layoutMargins = UIEdgeInsetsZero;
        self.preservesSuperviewLayoutMargins = NO;
        self.contentView.layoutMargins = UIEdgeInsetsZero;
        self.contentView.preservesSuperviewLayoutMargins = NO;
        self.contentView.insetsLayoutMarginsFromSafeArea = NO;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.clipsToBounds = NO;
        self.contentView.clipsToBounds = NO;

    }
    return self;
}

-(void)layoutSubviews{
    [super layoutSubviews];
    self.contentView.frame = self.bounds;
    [self.contentView layoutIfNeeded];
}

@end
