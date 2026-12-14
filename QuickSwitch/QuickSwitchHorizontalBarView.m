//
//  QuickSwitchHorizontalBarView.m
//  PullOverX
//

#import "QuickSwitchHorizontalBarView.h"
#import "QuickSwitchTableView.h"
#import "POApplicationHelper.h"
#import "POQuickSwitchMetrics.h"
#import "POQuickSwitchMenuBackgroundView.h"
#import <objc/runtime.h>

#define QS_HORIZONTAL_EDGE_MARGIN 10.0
#define QS_HORIZONTAL_CARD_GAP 5.0
#define QS_HORIZONTAL_DRAG_EXIT_THRESHOLD 10.0
#define QS_HOVER_ANIMATION_DURATION 0.16

@interface QuickSwitchHorizontalItemView : UIView
@property (nonatomic, strong) UIVisualEffectView *tileView;
@property (nonatomic, strong) UIImageView *imgView;
@property (nonatomic, strong) POQuickSwitchEntry *entry;
@end

@implementation QuickSwitchHorizontalItemView
@end

@interface QuickSwitchHorizontalBarView () {
    POQuickSwitchMenuMetrics menuMetrics;
    NSArray<POQuickSwitchEntry *> *slotEntries;
    NSMutableArray *itemViews;
    POQuickSwitchMenuBackgroundView *menuBackground;
    UIView *itemsContainerView;
    BOOL isPresenting;
    BOOL extendsRight;
    BOOL leftHanded;
    NSInteger lastHoveredIndex;
    NSDictionary *settings;
    UIImpactFeedbackGenerator *impactGenerator;
    POQuickSwitchSelectionFeedback *selectionFeedback;
    SBApplication *draggingApp;
    CGPoint lastGesturePoint;
    BOOL hasLastGesturePoint;
    CGFloat presentationAnchorX;
    CGFloat presentationOriginY;
}
@end

@implementation QuickSwitchHorizontalBarView

+ (CGFloat)preferredBarHeight {
    return POQuickSwitchMetricsForDevice().menuThickness;
}

-(instancetype)init{
    if (self = [super initWithFrame:CGRectZero]) {
        menuMetrics = POQuickSwitchMetricsForDevice();
        self.alpha = 0;
        self.hidden = YES;
        self.clipsToBounds = NO;
        self.backgroundColor = [UIColor clearColor];
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.30;
        self.layer.shadowRadius = 3.5;
        self.layer.shadowOffset = CGSizeZero;

        menuBackground = [[POQuickSwitchMenuBackgroundView alloc] initWithCornerRadius:menuMetrics.menuCornerRadius];
        [self addSubview:menuBackground];

        itemViews = [NSMutableArray array];
        slotEntries = @[];
        lastHoveredIndex = -1;
        impactGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        selectionFeedback = [[POQuickSwitchSelectionFeedback alloc] init];
    }
    return self;
}

-(CGAffineTransform)iconLayoutTransform{
    return leftHanded ? CGAffineTransformMakeScale(-1.0, 1.0) : CGAffineTransformIdentity;
}

-(void)refreshLayoutDirection{
    leftHanded = [[POApplicationHelper settings][@"leftHanded"] boolValue];
    CGAffineTransform transform = [self iconLayoutTransform];
    for (id value in itemViews) {
        if ([value isKindOfClass:[QuickSwitchHorizontalItemView class]]) {
            ((QuickSwitchHorizontalItemView *)value).imgView.transform = transform;
        }
    }
}

-(UIImage *)imageForEntry:(POQuickSwitchEntry *)entry{
    if (entry.kind == POQuickSwitchEntryKindApplication) {
        return [POApplicationHelper imageForBundleId:entry.bundleIdentifier];
    }
    return nil;
}

-(NSArray *)slotEntriesForPage:(NSArray<POQuickSwitchEntry *> *)page{
    NSMutableArray<POQuickSwitchEntry *> *applications = [NSMutableArray array];
    for (POQuickSwitchEntry *entry in page) {
        if (entry.kind == POQuickSwitchEntryKindApplication) {
            [applications addObject:entry];
        }
    }
    return leftHanded ? [[applications reverseObjectEnumerator] allObjects] : applications;
}

-(CGRect)barFrame{
    CGFloat width = menuMetrics.slotStride * slotEntries.count +
        menuMetrics.edgePadding * 2.0;
    CGFloat originX = extendsRight ? presentationAnchorX : presentationAnchorX - width;
    return CGRectMake(round(originX), round(presentationOriginY), width, menuMetrics.menuThickness);
}

-(void)updatePageVisualGeometry{
    menuBackground.frame = self.bounds;
    self.layer.cornerRadius = menuMetrics.menuCornerRadius;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds
                                                       cornerRadius:menuMetrics.menuCornerRadius].CGPath;
    itemsContainerView.frame = CGRectMake(menuMetrics.edgePadding,
                                           0,
                                           MAX(0, CGRectGetWidth(self.bounds) - menuMetrics.edgePadding * 2.0),
                                           CGRectGetHeight(self.bounds));
}

-(void)applyGeometry{
    [UIView performWithoutAnimation:^{
        self.frame = [self barFrame];
        [self updatePageVisualGeometry];
    }];
}

-(UIView *)buildItemsContainer{
    slotEntries = [self slotEntriesForPage:slotEntries];
    itemViews = [NSMutableArray arrayWithCapacity:slotEntries.count];
    POQuickSwitchMenuMetrics metrics = menuMetrics;

    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(metrics.edgePadding,
                                                                  0,
                                                                  metrics.slotStride * slotEntries.count,
                                                                  metrics.menuThickness)];
    container.clipsToBounds = NO;
    CGAffineTransform iconTransform = [self iconLayoutTransform];

    [slotEntries enumerateObjectsUsingBlock:^(POQuickSwitchEntry *entry, NSUInteger index, BOOL *stop) {
        QuickSwitchHorizontalItemView *itemView =
            [[QuickSwitchHorizontalItemView alloc] initWithFrame:CGRectMake(index * metrics.slotStride,
                                                                            0,
                                                                            metrics.slotStride,
                                                                            metrics.menuThickness)];
        itemView.entry = entry;
        itemView.clipsToBounds = NO;

        UIVisualEffectView *tileView = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
        tileView.translatesAutoresizingMaskIntoConstraints = NO;
        tileView.layer.cornerRadius = metrics.selectionTileCornerRadius;
        tileView.layer.cornerCurve = kCACornerCurveContinuous;
        tileView.layer.masksToBounds = YES;
        tileView.alpha = 0;
        tileView.userInteractionEnabled = NO;
        itemView.tileView = tileView;
        [itemView addSubview:tileView];

        UIImageView *imageView = [[UIImageView alloc] initWithImage:[self imageForEntry:entry]];
        imageView.translatesAutoresizingMaskIntoConstraints = NO;
        imageView.contentMode = UIViewContentModeScaleAspectFit;
        imageView.transform = iconTransform;
        imageView.userInteractionEnabled = NO;
        itemView.imgView = imageView;
        [itemView addSubview:imageView];

        [NSLayoutConstraint activateConstraints:@[
            [tileView.widthAnchor constraintEqualToConstant:metrics.selectionTileSize],
            [tileView.heightAnchor constraintEqualToConstant:metrics.selectionTileSize],
            [tileView.centerXAnchor constraintEqualToAnchor:itemView.centerXAnchor],
            [tileView.centerYAnchor constraintEqualToAnchor:itemView.centerYAnchor],
            [imageView.widthAnchor constraintEqualToConstant:metrics.iconSize],
            [imageView.heightAnchor constraintEqualToConstant:metrics.iconSize],
            [imageView.centerXAnchor constraintEqualToAnchor:tileView.centerXAnchor],
            [imageView.centerYAnchor constraintEqualToAnchor:tileView.centerYAnchor],
        ]];

        [container addSubview:itemView];
        [self->itemViews addObject:itemView];
    }];
    return container;
}

-(QuickSwitchHorizontalItemView *)itemViewAtIndex:(NSInteger)index{
    if (index < 0 || index >= (NSInteger)itemViews.count) {
        return nil;
    }
    return itemViews[(NSUInteger)index];
}

-(POQuickSwitchEntry *)entryAtIndex:(NSInteger)index{
    if (index < 0 || index >= (NSInteger)slotEntries.count) {
        return nil;
    }
    return slotEntries[(NSUInteger)index];
}

-(void)setHoveredIndex:(NSInteger)index animated:(BOOL)animated{
    if (index == lastHoveredIndex) {
        return;
    }

    QuickSwitchHorizontalItemView *oldItem = [self itemViewAtIndex:lastHoveredIndex];
    QuickSwitchHorizontalItemView *newItem = [self itemViewAtIndex:index];
    void (^changes)(void) = ^{
        if (oldItem) {
            oldItem.layer.zPosition = 0;
            oldItem.transform = CGAffineTransformIdentity;
            oldItem.tileView.alpha = 0;
        }
        if (newItem) {
            newItem.layer.zPosition = 3;
            newItem.transform = CGAffineTransformMakeTranslation(0, -self->menuMetrics.horizontalSelectionLift);
            newItem.tileView.alpha = 1;
        }
    };
    if (animated) {
        [UIView animateWithDuration:QS_HOVER_ANIMATION_DURATION
                              delay:0
                            options:(UIViewAnimationOptionCurveEaseOut |
                                     UIViewAnimationOptionBeginFromCurrentState |
                                     UIViewAnimationOptionAllowUserInteraction)
                         animations:changes
                         completion:nil];
    } else {
        changes();
    }
    lastHoveredIndex = index;
}

-(void)clearHoverAnimated:(BOOL)animated notifyDelegate:(BOOL)notifyDelegate{
    [self setHoveredIndex:-1 animated:animated];
    if (notifyDelegate) {
        [self.selectionDelegate quickSwitchTableViewDidClearHover:self];
    }
}

-(NSInteger)hoveredIndexForPoint:(CGPoint)point{
    if (point.x < menuMetrics.edgePadding ||
        point.x >= CGRectGetWidth(self.bounds) - menuMetrics.edgePadding ||
        point.y < 0 || point.y > CGRectGetHeight(self.bounds) + menuMetrics.horizontalSelectionLift) {
        return -1;
    }
    NSInteger index = (NSInteger)floor((point.x - menuMetrics.edgePadding) /
                                        menuMetrics.slotStride);
    return [self entryAtIndex:index] ? index : -1;
}

-(void)updateInteractionForPoint:(CGPoint)point{
    lastGesturePoint = point;
    hasLastGesturePoint = YES;

    NSInteger index = [self hoveredIndexForPoint:point];

    CGRect dragExitBounds = CGRectInset(self.bounds,
                                        -QS_HORIZONTAL_DRAG_EXIT_THRESHOLD,
                                        -QS_HORIZONTAL_DRAG_EXIT_THRESHOLD);
    if (draggingApp) {
        if (!CGRectContainsPoint(self.bounds, point)) {
            [self.selectionDelegate quickSwitchTableView:self
                     draggingDidChangeForQuickSwitchItem:draggingApp
                                              withPoint:point];
            return;
        }

        draggingApp = nil;
        [self.selectionDelegate draggingDidEnterBoundsOfQuickSwitchTableView:self];
    }

    if (lastHoveredIndex >= 0 && !CGRectContainsPoint(dragExitBounds, point)) {
        POQuickSwitchEntry *hoveredEntry = [self entryAtIndex:lastHoveredIndex];
        [self clearHoverAnimated:YES notifyDelegate:YES];
        if (hoveredEntry && hoveredEntry.kind == POQuickSwitchEntryKindApplication) {
            draggingApp = [[objc_getClass("SBApplicationController") sharedInstance]
                applicationWithBundleIdentifier:hoveredEntry.bundleIdentifier];
        }
        if (draggingApp) {
            [self.selectionDelegate quickSwitchTableView:self
                     draggingDidChangeForQuickSwitchItem:draggingApp
                                              withPoint:point];
        }
        return;
    }

    if (!CGRectContainsPoint(self.bounds, point)) {
        if (lastHoveredIndex >= 0) {
            [self clearHoverAnimated:YES notifyDelegate:YES];
        }
        return;
    }

    POQuickSwitchEntry *entry = [self entryAtIndex:index];
    if (!entry) {
        if (lastHoveredIndex >= 0) {
            [self clearHoverAnimated:YES notifyDelegate:YES];
        }
        return;
    }
    if (index == lastHoveredIndex) {
        return;
    }

    [self setHoveredIndex:index animated:YES];
    draggingApp = nil;
    if (entry.kind == POQuickSwitchEntryKindApplication) {
        [selectionFeedback selectionChanged];
        [selectionFeedback prepare];
        [self.selectionDelegate quickSwitchTableView:self didHoverBundleId:entry.bundleIdentifier];
    } else {
        [self.selectionDelegate quickSwitchTableViewDidClearHover:self];
    }
}

-(BOOL)presentFromHandle:(UIView *)handle withRecognizer:(UILongPressGestureRecognizer *)recognizer{
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        settings = [POApplicationHelper settings];
        [selectionFeedback configureWithHapticsEnabled:[settings[@"hapticFeedback"] boolValue]
                                          soundEnabled:[settings[@"soundFeedback"] boolValue]];
        leftHanded = [settings[@"leftHanded"] boolValue];
        draggingApp = nil;
        [self setHoveredIndex:-1 animated:NO];

        UIView *coordinateView = self.superview;
        CGRect anchorFrame = CGRectIsEmpty(self.presentationAnchorFrame)
            ? UIEdgeInsetsInsetRect(coordinateView.bounds,
                                    UIEdgeInsetsMake(0, QS_HORIZONTAL_EDGE_MARGIN, 0, QS_HORIZONTAL_EDGE_MARGIN))
            : self.presentationAnchorFrame;
        CGRect handleFrame = [handle convertRect:handle.bounds toView:coordinateView];
        extendsRight = CGRectGetMidX(handleFrame) <= CGRectGetMidX(anchorFrame);
        NSArray<NSString *> *allItems = [POApplicationHelper quickSwitchBundleIdentifiers];
        NSMutableArray<POQuickSwitchEntry *> *allEntries = [NSMutableArray array];
        for (NSString *bundleId in allItems) {
            [allEntries addObject:[POQuickSwitchEntry applicationEntryWithBundleIdentifier:bundleId]];
        }
        if (allEntries.count == 0) {
            isPresenting = NO;
            return NO;
        }

        slotEntries = allEntries;
        presentationAnchorX = extendsRight ? CGRectGetMinX(handleFrame) : CGRectGetMaxX(handleFrame);
        presentationOriginY = CGRectGetMaxY(anchorFrame) + QS_HORIZONTAL_CARD_GAP;
        self.layer.anchorPoint = CGPointMake(extendsRight ? 0.0 : 1.0, 0.5);

        [itemsContainerView removeFromSuperview];
        itemsContainerView = [self buildItemsContainer];
        [self addSubview:itemsContainerView];
        [self applyGeometry];
        CGFloat width = CGRectGetWidth(self.frame);

        if ([settings[@"hapticFeedback"] boolValue]) {
            [impactGenerator prepare];
            [impactGenerator impactOccurred];
        }
        [selectionFeedback prepare];
        self.hidden = NO;
        CGFloat handleWidth = MIN(CGRectGetWidth(handleFrame), width);
        CGFloat startScaleX = width > 0 ? MAX(0.01, handleWidth / width) : 1.0;
        self.transform = CGAffineTransformMakeScale(startScaleX, 1.12);
        isPresenting = YES;
        [self.selectionDelegate quickSwitchTableViewWillAppear:self];
        [menuBackground presentInMenu:self];
        [UIView animateWithDuration:0.62
                              delay:0
             usingSpringWithDamping:0.58
              initialSpringVelocity:0.9
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.transform = CGAffineTransformIdentity;
        } completion:nil];
        return YES;
    }

    if (!isPresenting) {
        return NO;
    }

    CGPoint point = [recognizer locationInView:self];
    lastGesturePoint = point;
    hasLastGesturePoint = YES;
    if (recognizer.state == UIGestureRecognizerStateChanged) {
        [self updateInteractionForPoint:point];
        return YES;
    }

    if (recognizer.state == UIGestureRecognizerStateEnded) {
        NSInteger index = [self hoveredIndexForPoint:point];
        POQuickSwitchEntry *entry = [self entryAtIndex:index];
        if (draggingApp) {
            [self.selectionDelegate quickSwitchTableView:self didDropApp:draggingApp atPoint:point];
        } else if (index >= 0 && index == lastHoveredIndex &&
                   entry.kind == POQuickSwitchEntryKindApplication) {
            if ([settings[@"hapticFeedback"] boolValue]) {
                [impactGenerator impactOccurred];
            }
            [self.selectionDelegate quickSwitchTableView:self didSelectBundleId:entry.bundleIdentifier];
        }
        [self dismissImmediately];
        return YES;
    }

    if (recognizer.state == UIGestureRecognizerStateCancelled ||
        recognizer.state == UIGestureRecognizerStateFailed) {
        [self dismissImmediately];
    }
    return YES;
}

-(void)dismissImmediately{
    if (!isPresenting && self.hidden) {
        return;
    }
    [self.layer removeAllAnimations];
    [self clearHoverAnimated:NO notifyDelegate:NO];
    hasLastGesturePoint = NO;
    draggingApp = nil;
    [menuBackground clearGlassEffect];
    self.alpha = 0;
    self.transform = CGAffineTransformIdentity;
    self.hidden = YES;
    isPresenting = NO;
    [self.selectionDelegate quickSwitchTableViewDidDisappear:self];
}

@end
