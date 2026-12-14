//
//  QuickSwitchTableView.m
//  PullOverX
//

#import "QuickSwitchTableView.h"
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "POXWindow.h"
#import "POQuickSwitchMetrics.h"
#import "POQuickSwitchMenuBackgroundView.h"

#define QS_VERTICAL_SCREEN_EDGE_MARGIN 10.0
#define QS_HORIZONTAL_SCREEN_EDGE_MARGIN 5.0
#define QS_HOVER_ANIMATION_DURATION 0.18
#define QS_DIVIDER_ROW_HEIGHT 8.0

@interface POQuickSwitchEntry ()
@property (nonatomic, readwrite) POQuickSwitchEntryKind kind;
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, strong) UIImage *menuImage;
@end

@implementation POQuickSwitchEntry

+ (instancetype)entryWithKind:(POQuickSwitchEntryKind)kind bundleIdentifier:(NSString *)bundleIdentifier{
    POQuickSwitchEntry *entry = [[self alloc] init];
    entry.kind = kind;
    entry.bundleIdentifier = bundleIdentifier;
    return entry;
}

+ (instancetype)applicationEntryWithBundleIdentifier:(NSString *)bundleIdentifier{
    return [self entryWithKind:POQuickSwitchEntryKindApplication bundleIdentifier:bundleIdentifier];
}

+ (instancetype)dividerEntry{
    return [self entryWithKind:POQuickSwitchEntryKindDivider bundleIdentifier:nil];
}

@end

@interface UIFeedbackGenerator (POPrivateConfiguration)
-(instancetype)initWithConfiguration:(id)configuration;
@end

@interface POQuickSwitchSelectionFeedback () {
    UISelectionFeedbackGenerator *generator;
    BOOL configured;
    BOOL hapticsEnabled;
    BOOL soundEnabled;
}
@end

@implementation POQuickSwitchSelectionFeedback

-(void)configureWithHapticsEnabled:(BOOL)newHapticsEnabled soundEnabled:(BOOL)newSoundEnabled{
    if (configured && hapticsEnabled == newHapticsEnabled && soundEnabled == newSoundEnabled) {
        return;
    }

    configured = YES;
    hapticsEnabled = newHapticsEnabled;
    soundEnabled = newSoundEnabled;
    generator = nil;
    if (!hapticsEnabled && !soundEnabled) {
        return;
    }

    if (!soundEnabled) {
        generator = [[UISelectionFeedbackGenerator alloc] init];
        return;
    }

    Class configurationClass = NSClassFromString(@"_UISelectionFeedbackGeneratorConfiguration");
    SEL pickerConfigurationSelector = NSSelectorFromString(@"pickerConfiguration");
    SEL configurationInitializer = NSSelectorFromString(@"initWithConfiguration:");
    SEL fastHapticVolumeSelector = NSSelectorFromString(@"setFastHapticVolume:");
    SEL slowHapticVolumeSelector = NSSelectorFromString(@"setSlowHapticVolume:");
    if (![configurationClass respondsToSelector:pickerConfigurationSelector] ||
        ![UISelectionFeedbackGenerator instancesRespondToSelector:configurationInitializer]) {
        return;
    }

    id configuration = ((id (*)(id, SEL))objc_msgSend)(configurationClass,
                                                        pickerConfigurationSelector);
    if (!configuration ||
        (!hapticsEnabled && (![configuration respondsToSelector:fastHapticVolumeSelector] ||
                             ![configuration respondsToSelector:slowHapticVolumeSelector]))) {
        return;
    }
    configuration = [configuration copy];
    if (!hapticsEnabled) {
        ((void (*)(id, SEL, double))objc_msgSend)(configuration,
                                                  fastHapticVolumeSelector,
                                                  0);
        ((void (*)(id, SEL, double))objc_msgSend)(configuration,
                                                  slowHapticVolumeSelector,
                                                  0);
    }

    generator = [[UISelectionFeedbackGenerator alloc] initWithConfiguration:configuration];
#if !__has_feature(objc_arc)
    [configuration release];
#endif
}

-(void)prepare{
    [generator prepare];
}

-(void)selectionChanged{
    [generator selectionChanged];
}

@end

@interface QuickSwitchTableView () {
    POQuickSwitchMenuMetrics menuMetrics;
    POQuickSwitchMenuBackgroundView *menuBackground;
    NSDictionary *settings;
    NSArray<POQuickSwitchEntry *> *items;

    NSIndexPath *lastHoveredIndexPath;
    UITableViewCell *lastCellToAnimate;
    UITableViewCell *thisCellToAnimate;
    SBApplication *draggingApp;
    BOOL isPresenting;
    CGFloat presentingHandleHeight;
    CGPoint lastGesturePoint;
    BOOL hasLastGesturePoint;
    __weak UIView *presentationViewport;
    CGRect presentingHandleFrame;

    UIImpactFeedbackGenerator *impactGenerator;
    POQuickSwitchSelectionFeedback *selectionFeedback;
}

@end

@implementation QuickSwitchTableView

-(instancetype)init{
    if (self = [super init]) {
        menuMetrics = POQuickSwitchMetricsForDevice();
        [self registerClass:[QuickSwitchTableViewCell class] forCellReuseIdentifier:@"QuickSwitchCell"];
        self.alpha = 0;
        self.clipsToBounds = NO;
        self.scrollEnabled = YES;
        self.bounces = NO;
        self.alwaysBounceVertical = NO;
        self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        self.contentInset = UIEdgeInsetsZero;
        self.scrollIndicatorInsets = UIEdgeInsetsZero;
        self.rowHeight = menuMetrics.slotStride;
        self.estimatedRowHeight = menuMetrics.slotStride;
        self.sectionHeaderHeight = 0;
        self.sectionFooterHeight = 0;
        self.estimatedSectionHeaderHeight = 0;
        self.estimatedSectionFooterHeight = 0;
        self.separatorStyle = UITableViewCellSeparatorStyleNone;
        self.layer.cornerRadius = menuMetrics.menuCornerRadius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.30;
        self.layer.shadowRadius = 3.5;
        self.layer.shadowOffset = CGSizeZero;
        self.separatorColor = [UIColor clearColor];

        self.delegate = self;
        self.dataSource = self;

        menuBackground = [[POQuickSwitchMenuBackgroundView alloc] initWithCornerRadius:menuMetrics.menuCornerRadius];
        self.backgroundView = menuBackground;
        self.backgroundColor = [UIColor clearColor];

        UIView *tableHeader = [[UIView alloc] initWithFrame:CGRectMake(0,
                                                                          0,
                                                                          menuMetrics.menuThickness,
                                                                          menuMetrics.edgePadding)];
        tableHeader.backgroundColor = UIColor.clearColor;
        self.tableHeaderView = tableHeader;
        UIView *tableFooter = [[UIView alloc] initWithFrame:CGRectMake(0,
                                                                          0,
                                                                          menuMetrics.menuThickness,
                                                                          menuMetrics.edgePadding)];
        tableFooter.backgroundColor = UIColor.clearColor;
        self.tableFooterView = tableFooter;

        impactGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        selectionFeedback = [[POQuickSwitchSelectionFeedback alloc] init];
        items = @[];

    }
    return self;
}

-(CGAffineTransform)iconLayoutTransform{
    return [[POApplicationHelper settings][@"leftHanded"] boolValue]
        ? CGAffineTransformMakeScale(-1.0, 1.0)
        : CGAffineTransformIdentity;
}

-(void)refreshLayoutDirection{
    CGAffineTransform iconTransform = [self iconLayoutTransform];
    for (UITableViewCell *cell in self.visibleCells) {
        if ([cell isKindOfClass:[QuickSwitchTableViewCell class]]) {
            ((QuickSwitchTableViewCell *)cell).imgView.transform = iconTransform;
        }
    }
}

-(POQuickSwitchEntry *)entryAtIndexPath:(NSIndexPath *)indexPath{
    if (!indexPath || indexPath.row < 0 || indexPath.row >= (NSInteger)items.count) {
        return nil;
    }
    return items[(NSUInteger)indexPath.row];
}

-(UIImage *)imageForEntry:(POQuickSwitchEntry *)entry{
    UIImage *image = entry.menuImage;
    if (image) {
        return image;
    }
    if (entry.kind == POQuickSwitchEntryKindApplication) {
        image = [POApplicationHelper imageForBundleId:entry.bundleIdentifier];
    }
    entry.menuImage = image;
    return image;
}

-(CGRect)menuFrame{
    CGRect allowedFrame = CGRectInset(presentationViewport.bounds,
                                     QS_HORIZONTAL_SCREEN_EDGE_MARGIN,
                                     QS_VERTICAL_SCREEN_EDGE_MARGIN);
    CGFloat height = menuMetrics.slotStride * items.count + menuMetrics.edgePadding * 2.0;
    CGFloat x = CGRectGetMaxX(presentingHandleFrame) - menuMetrics.menuThickness;
    CGFloat y = CGRectGetMidY(presentingHandleFrame) - height / 2.0;
    x = MAX(CGRectGetMinX(allowedFrame), MIN(x, CGRectGetMaxX(allowedFrame) - menuMetrics.menuThickness));
    y = MAX(CGRectGetMinY(allowedFrame), MIN(y, CGRectGetMaxY(allowedFrame) - height));
    CGRect menuFrame = CGRectMake(x, y, menuMetrics.menuThickness, height);
    return [self.superview convertRect:menuFrame fromView:presentationViewport];
}

-(void)layoutMenuFrame{
    self.frame = [self menuFrame];
    [self layoutIfNeeded];
    self.backgroundView.frame = self.bounds;
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds
                                                       cornerRadius:menuMetrics.menuCornerRadius].CGPath;
}

-(void)resetCellImmediately:(UITableViewCell *)cell{
    if (!cell) {
        return;
    }
    [cell.layer removeAllAnimations];
    cell.layer.zPosition = 0;
    cell.transform = CGAffineTransformIdentity;
    cell.alpha = 1;
    if ([cell isKindOfClass:[QuickSwitchTableViewCell class]]) {
        ((QuickSwitchTableViewCell *)cell).tileView.alpha = 0;
    }
}

-(void)setHoveredIndexPath:(NSIndexPath *)indexPath animated:(BOOL)animated{
    if ((!indexPath && !lastHoveredIndexPath) || [indexPath isEqual:lastHoveredIndexPath]) {
        return;
    }
    UITableViewCell *oldCell = [self cellForRowAtIndexPath:lastHoveredIndexPath];
    UITableViewCell *newCell = [self cellForRowAtIndexPath:indexPath];
    if (animated) {
        [self animateZoomforCellremove:oldCell];
        [self animateZoomforCell:newCell];
    } else {
        [self resetCellImmediately:oldCell];
        if (newCell) {
            newCell.layer.zPosition = 3;
            QuickSwitchTableViewCell *quickCell = (QuickSwitchTableViewCell *)newCell;
            quickCell.tileView.alpha = 1;
        }
    }
    lastCellToAnimate = oldCell;
    thisCellToAnimate = newCell;
    lastHoveredIndexPath = indexPath;
}

-(void)clearHoverAnimated:(BOOL)animated notifyDelegate:(BOOL)notifyDelegate{
    [self setHoveredIndexPath:nil animated:animated];
    lastCellToAnimate = nil;
    thisCellToAnimate = nil;
    if (notifyDelegate) {
        [self.selectionDelegate quickSwitchTableViewDidClearHover:self];
    }
}


-(void)updateInteractionForPoint:(CGPoint)point{
    lastGesturePoint = point;
    hasLastGesturePoint = YES;

    NSIndexPath *indexPath = [self indexPathForRowAtPoint:point];
    POQuickSwitchEntry *entry = [self entryAtIndexPath:indexPath];

    CGRect dragExitBounds = CGRectInset(self.bounds, -10.0, -10.0);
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

    if (lastHoveredIndexPath && !CGRectContainsPoint(dragExitBounds, point)) {
        POQuickSwitchEntry *hoveredEntry = [self entryAtIndexPath:lastHoveredIndexPath];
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
        if (lastHoveredIndexPath) {
            [self clearHoverAnimated:YES notifyDelegate:YES];
        }
        return;
    }

    if (!entry) {
        if (lastHoveredIndexPath) {
            [self clearHoverAnimated:YES notifyDelegate:YES];
        }
        return;
    }
    if ([indexPath isEqual:lastHoveredIndexPath]) {
        return;
    }

    [self.selectionDelegate draggingDidEnterBoundsOfQuickSwitchTableView:self];
    [self setHoveredIndexPath:indexPath animated:YES];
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
        [self.layer removeAllAnimations];
        settings = [POApplicationHelper settings];
        [selectionFeedback configureWithHapticsEnabled:[settings[@"hapticFeedback"] boolValue]
                                          soundEnabled:[settings[@"soundFeedback"] boolValue]];
        NSArray<NSString *> *favorites = [POApplicationHelper favoriteBundleIdentifiers];
        NSArray<NSString *> *recent = [POApplicationHelper recentBundleIdentifiers];
        NSMutableArray<POQuickSwitchEntry *> *orderedEntries = [NSMutableArray array];
        for (NSString *bundleId in favorites) {
            [orderedEntries addObject:[POQuickSwitchEntry applicationEntryWithBundleIdentifier:bundleId]];
        }
        if (favorites.count > 0 && recent.count > 0) {
            [orderedEntries addObject:[POQuickSwitchEntry dividerEntry]];
        }
        for (NSString *bundleId in recent) {
            [orderedEntries addObject:[POQuickSwitchEntry applicationEntryWithBundleIdentifier:bundleId]];
        }
        items = @[];
        UIView *viewport = self.window.rootViewController.viewIfLoaded;
        presentingHandleHeight = MAX(0, CGRectGetHeight(handle.bounds));
        if (!viewport || orderedEntries.count == 0) {
            isPresenting = NO;
            return NO;
        }

        lastHoveredIndexPath = nil;
        draggingApp = nil;

        presentationViewport = viewport;
        presentingHandleFrame = [handle convertRect:handle.bounds toView:viewport];
        items = [orderedEntries copy];
        [self reloadData];
        if ([settings[@"hapticFeedback"] boolValue]) {
            [impactGenerator prepare];
            [impactGenerator impactOccurred];
        }
        [selectionFeedback prepare];
        [self setContentOffset:CGPointZero animated:NO];
        [UIView performWithoutAnimation:^{
            [self layoutMenuFrame];
        }];
        self.contentInset = UIEdgeInsetsZero;
        self.contentOffset = CGPointZero;
        isPresenting = YES;
        [self present];
        [self.selectionDelegate quickSwitchTableViewWillAppear:self];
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
    } else if (recognizer.state == UIGestureRecognizerStateEnded) {
        NSIndexPath *indexPath = [self indexPathForRowAtPoint:point];
        POQuickSwitchEntry *entry = [self entryAtIndexPath:indexPath];
        if (draggingApp) {
            [self.selectionDelegate quickSwitchTableView:self didDropApp:draggingApp atPoint:point];
        } else if (entry.kind == POQuickSwitchEntryKindApplication &&
                   [indexPath isEqual:lastHoveredIndexPath] && CGRectContainsPoint(self.bounds, point)) {
            if ([settings[@"hapticFeedback"] boolValue]) {
                [impactGenerator impactOccurred];
            }
            [self.selectionDelegate quickSwitchTableView:self didSelectBundleId:entry.bundleIdentifier];
        }
        [self dismissImmediately];
    } else {
        [self.selectionDelegate draggingDidEnterBoundsOfQuickSwitchTableView:self];
        [self dismissImmediately];
    }
    return YES;
}

#pragma mark - TableView

-(NSInteger)numberOfSectionsInTableView:(UITableView *)tableView{
    return 1;
}

-(NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{
    return (NSInteger)items.count;
}

-(CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath{
    POQuickSwitchEntry *entry = [self entryAtIndexPath:indexPath];
    if (entry.kind == POQuickSwitchEntryKindDivider) {
        return QS_DIVIDER_ROW_HEIGHT;
    }
    return menuMetrics.slotStride;
}

-(UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{
    static NSString *CellIdentifier = @"QuickSwitchCell";
    QuickSwitchTableViewCell *cell = [self dequeueReusableCellWithIdentifier:CellIdentifier];
    if (!cell) {
        cell = [[QuickSwitchTableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                               reuseIdentifier:CellIdentifier];
    }

    [self configureCell:cell forEntry:[self entryAtIndexPath:indexPath]];
    return cell;
}

-(void)configureCell:(QuickSwitchTableViewCell *)cell forEntry:(POQuickSwitchEntry *)entry{
    BOOL isDivider = entry && entry.kind == POQuickSwitchEntryKindDivider;
    cell.dividerLineView.hidden = !isDivider;
    cell.imgView.hidden = isDivider;
    cell.imgView.image = entry ? [self imageForEntry:entry] : nil;
    cell.imgView.tintColor = entry && entry.kind == POQuickSwitchEntryKindApplication ? nil : UIColor.labelColor;
    cell.imgView.transform = [self iconLayoutTransform];
    cell.isAccessibilityElement = entry && entry.kind != POQuickSwitchEntryKindApplication;
    cell.accessibilityLabel = nil;
    [self resetCellImmediately:cell];
}

#pragma mark - Animations

-(void)present{
    CGFloat fullHeight = self.bounds.size.height;
    CGFloat handleHeight = MIN(presentingHandleHeight, fullHeight);
    CGFloat startScaleY = fullHeight > handleHeight ? handleHeight / fullHeight : 1.0;

    self.transform = CGAffineTransformMakeScale(1.12, startScaleY);
    [menuBackground presentInMenu:self];
    [UIView animateWithDuration:0.62
                          delay:0
         usingSpringWithDamping:0.58
          initialSpringVelocity:0.9
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}

-(void)dismissImmediately{
    BOOL wasVisible = isPresenting || self.alpha > 0.01 || self.layer.animationKeys.count > 0;
    if (!wasVisible) {
        return;
    }

    [self.layer removeAllAnimations];
    [self clearHoverAnimated:NO notifyDelegate:NO];
    hasLastGesturePoint = NO;
    [menuBackground clearGlassEffect];
    self.alpha = 0;
    self.transform = CGAffineTransformIdentity;
    isPresenting = NO;
    draggingApp = nil;
    [self.selectionDelegate quickSwitchTableViewDidDisappear:self];
}

-(void)animateZoomforCell:(UITableViewCell *)zoomCell{
    if (!zoomCell) {
        return;
    }
    zoomCell.layer.zPosition = 3;

    CGFloat tileSize = menuMetrics.selectionTileSize;
    CGFloat desiredOffset = menuMetrics.menuThickness / 2.0 + tileSize / 2.0 + 5.0;
    UIView *viewport = presentationViewport;
    CGRect cellInViewport = [zoomCell convertRect:zoomCell.bounds toView:viewport];
    CGFloat midX = CGRectGetMidX(cellInViewport);
    CGFloat minCenterX = CGRectGetMinX(viewport.bounds) + tileSize / 2.0 + 1.0;
    CGFloat maxCenterX = CGRectGetMaxX(viewport.bounds) - tileSize / 2.0 - 1.0;
    CGFloat availableLeft = MAX(0, midX - minCenterX);
    CGFloat availableRight = MAX(0, maxCenterX - midX);

    CGFloat translationX = -MIN(desiredOffset, availableLeft);
    if (availableLeft < desiredOffset * 0.55 && availableRight > availableLeft) {
        translationX = MIN(desiredOffset, availableRight);
    }
    CGAffineTransform transform = fabs(translationX) > 0.5
        ? CGAffineTransformMakeTranslation(translationX, 0)
        : CGAffineTransformIdentity;

    QuickSwitchTableViewCell *cell = (QuickSwitchTableViewCell *)zoomCell;
    [UIView animateWithDuration:QS_HOVER_ANIMATION_DURATION
                          delay:0
                        options:(UIViewAnimationOptionCurveEaseOut |
                                 UIViewAnimationOptionBeginFromCurrentState |
                                 UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
        zoomCell.transform = transform;
        cell.tileView.alpha = 1;
    } completion:nil];
}

-(void)animateZoomforCellremove:(UITableViewCell *)zoomCell{
    if (!zoomCell) {
        return;
    }
    zoomCell.layer.zPosition = 2;
    QuickSwitchTableViewCell *cell = (QuickSwitchTableViewCell *)zoomCell;
    [UIView animateWithDuration:QS_HOVER_ANIMATION_DURATION
                          delay:0
                        options:(UIViewAnimationOptionCurveEaseOut |
                                 UIViewAnimationOptionBeginFromCurrentState |
                                 UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
        zoomCell.transform = CGAffineTransformIdentity;
        cell.tileView.alpha = 0;
    } completion:nil];
}

@end
