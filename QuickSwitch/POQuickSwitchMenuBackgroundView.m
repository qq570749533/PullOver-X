#import "POQuickSwitchMenuBackgroundView.h"

@implementation POQuickSwitchMenuBackgroundView

-(instancetype)initWithCornerRadius:(CGFloat)cornerRadius{
    self = [super initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
    if (self) {
        self.userInteractionEnabled = NO;
        self.layer.cornerRadius = cornerRadius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
    }
    return self;
}

-(void)presentInMenu:(UIView *)menu{
    menu.alpha = 0;
    [UIView animateWithDuration:0.12 animations:^{
        menu.alpha = 1;
    }];
}

-(void)clearGlassEffect{
    // 旧路径使用静态毛玻璃，无动态玻璃特效需要清除。
}

@end
