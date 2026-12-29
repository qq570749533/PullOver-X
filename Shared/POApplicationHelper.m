//
//  POApplicationHelper.m
//  PullOverX
//
//  Created by Will Smillie on 4/8/19.
//

#import "POApplicationHelper.h"
#import <BaseBoard/BSPlatform.h>
#import <objc/message.h>
#import <objc/runtime.h>

@interface UIImage (POApplicationIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleID
                                               format:(int)format
                                                scale:(CGFloat)scale;
@end

static NSString * const POEnabledPendingRespringKey = @"enabled-respring-pending";
static NSDictionary *POCachedSettings;
static NSTimeInterval POCachedSettingsUptime;
static NSSet<NSString *> *POExternalURLRoutingWhitelist;
static NSMutableDictionary<NSString *, NSString *> *PODisplayNameCache;
static NSTimeInterval PODisplayNameCacheUptime;
static NSArray<NSString *> *PORecentAppsCache;
static int PORecentAppsCacheCount;
static NSTimeInterval PORecentAppsCacheUptime;
static BOOL PORuntimeEnabled;
static BOOL PORuntimeEnabledInitialized;

static UIImage *POIconServicesImageForIdentifier(NSString *identifier) {
    if (identifier.length == 0 ||
        ![UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        return nil;
    }

    @try {
        return [UIImage _applicationIconImageForBundleIdentifier:identifier
                                                          format:0
                                                           scale:UIScreen.mainScreen.scale];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id POValueForKeySafely(id object, NSString *key) {
    if (!object || key.length == 0) {
        return nil;
    }
    @try {
        return [object valueForKey:key];
    } @catch (NSException *exception) {
        return nil;
    }
}

static BOOL POApplicationHasHiddenTag(id application) {
    SEL infoSelector = NSSelectorFromString(@"info");
    if (!application || ![application respondsToSelector:infoSelector]) {
        return NO;
    }

    @try {
        id info = ((id (*)(id, SEL))objc_msgSend)(application, infoSelector);
        SEL hiddenSelector = NSSelectorFromString(@"hasHiddenTag");
        return [info respondsToSelector:hiddenSelector]
            ? ((BOOL (*)(id, SEL))objc_msgSend)(info, hiddenSelector)
            : NO;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static NSDictionary *POInfoDictionaryForBundleIdentifier(NSString *bundleId) {
    if (bundleId.length == 0) {
        return nil;
    }
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL proxySelector = NSSelectorFromString(@"bundleProxyForIdentifier:");
    if (!proxyClass || ![proxyClass respondsToSelector:proxySelector]) {
        return nil;
    }
    id proxy = ((id (*)(id, SEL, id))objc_msgSend)(proxyClass, proxySelector, bundleId);
    NSURL *bundleURL = POValueForKeySafely(proxy, @"bundleURL");
    if (![bundleURL isKindOfClass:[NSURL class]]) {
        return nil;
    }
    return [NSBundle bundleWithURL:bundleURL].infoDictionary;
}

static UIInterfaceOrientationMask POOrientationMaskFromStrings(NSArray *orientations) {
    UIInterfaceOrientationMask mask = 0;
    for (id value in orientations) {
        if (![value isKindOfClass:[NSString class]]) {
            continue;
        }
        if ([value isEqualToString:@"UIInterfaceOrientationPortrait"]) {
            mask |= UIInterfaceOrientationMaskPortrait;
        } else if ([value isEqualToString:@"UIInterfaceOrientationPortraitUpsideDown"]) {
            mask |= UIInterfaceOrientationMaskPortraitUpsideDown;
        } else if ([value isEqualToString:@"UIInterfaceOrientationLandscapeLeft"]) {
            mask |= UIInterfaceOrientationMaskLandscapeLeft;
        } else if ([value isEqualToString:@"UIInterfaceOrientationLandscapeRight"]) {
            mask |= UIInterfaceOrientationMaskLandscapeRight;
        }
    }
    return mask;
}

// 最近任务的字段随系统变化，避免用 KVC 异常枚举不存在的字段。
static id PORecentValue(id object, NSString *key) {
    if (![object respondsToSelector:NSSelectorFromString(key)] &&
        !class_getInstanceVariable(object_getClass(object), key.UTF8String) &&
        !class_getInstanceVariable(object_getClass(object), [@"_" stringByAppendingString:key].UTF8String)) {
        return nil;
    }
    return POValueForKeySafely(object, key);
}

static BOOL POVisitRecentApps(id object, NSUInteger depth, BOOL (^visit)(NSString *)) {
    if (!object || depth > 4) return NO;
    if ([object isKindOfClass:NSString.class]) return [object containsString:@"."] && visit(object);
    if ([object isKindOfClass:NSDictionary.class]) object = [object allValues];
    if ([object isKindOfClass:NSArray.class] || [object isKindOfClass:NSSet.class] ||
        [object isKindOfClass:NSOrderedSet.class]) {
        for (id value in object) {
            if (POVisitRecentApps(value, depth + 1, visit)) return YES;
        }
        return NO;
    }
    for (NSString *key in @[@"bundleIdentifier", @"displayIdentifier", @"applicationBundleIdentifier",
                            @"applicationIdentifier", @"identifier", @"allItems", @"items",
                            @"displayItems", @"application", @"app"]) {
        id value = PORecentValue(object, key);
        if (value && value != object && POVisitRecentApps(value, depth + 1, visit)) return YES;
    }
    return NO;
}

static id POSharedObjectForClass(Class cls) {
    if (!cls) return nil;
    for (NSString *selectorName in @[@"sharedInstance", @"sharedController", @"sharedModel", @"defaultInstance", @"defaultManager"]) {
        SEL selector = NSSelectorFromString(selectorName);
        if ([cls respondsToSelector:selector]) {
            @try {
                return ((id (*)(id, SEL))objc_msgSend)(cls, selector);
            } @catch (__unused NSException *exception) {
                return nil;
            }
        }
    }
    return nil;
}

@implementation POApplicationHelper

+ (void)updateExternalURLRoutingCacheWithSettings:(NSDictionary *)settings {
    id rawWhitelist = settings[@"externalURLRoutingWhitelist"];
    NSMutableSet<NSString *> *whitelist = [NSMutableSet set];
    if ([rawWhitelist isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)rawWhitelist) {
            if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
                [whitelist addObject:value];
            }
        }
    }
    POExternalURLRoutingWhitelist = [whitelist copy];
}

// 最近应用要遍历 6 个类 × 6 个键的 KVC 探测并递归访问布局树，成本随切换器模型规模上升；
// 面板手势抖动/重复触发会在极短时间内多次走到这里。用 0.6s TTL 复用上一次结果，
// 超过窗口照旧重新探测，行为与原来等价（最近列表本身就不是逐帧数据）。
+ (NSArray<NSString *> *)recentAppsWithCount:(int)count {
    if (count <= 0) return @[];
    static const NSTimeInterval kPORecentAppsCacheTTL = 0.6;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    @synchronized (self) {
        if (PORecentAppsCache && PORecentAppsCacheCount == count &&
            now - PORecentAppsCacheUptime < kPORecentAppsCacheTTL) {
            return PORecentAppsCache;
        }
    }
    NSString *front = [self frontMostBundleId];
    NSMutableOrderedSet *apps = [NSMutableOrderedSet orderedSet];
    BOOL (^visit)(NSString *) = ^BOOL(NSString *bundleId) {
        if (![front isEqualToString:bundleId] && ![apps containsObject:bundleId] &&
            [self isUserFacingApplicationBundleId:bundleId]) {
            [apps addObject:bundleId];
        }
        return apps.count >= (NSUInteger)count;
    };
    NSArray *keys = @[@"recentAppLayouts", @"appLayouts", @"recentLayouts", @"layouts", @"displayItems", @"items"];
    NSArray *classes = @[@"SBMainSwitcherViewController", @"SBMainSwitcherControllerCoordinator",
                         @"SBRecentDisplayManager", @"SBFluidSwitcherViewController",
                         @"SBAppSwitcherModel", @"SBRecentAppsController"];
    for (NSString *name in classes) {
        id source = POSharedObjectForClass(NSClassFromString(name));
        if (!source) continue;
        NSUInteger before = apps.count;
        for (NSString *key in keys) {
            if (POVisitRecentApps(PORecentValue(source, key), 0, visit)) {
                NSArray<NSString *> *resolved = apps.array;
                @synchronized (self) {
                    PORecentAppsCache = resolved;
                    PORecentAppsCacheCount = count;
                    PORecentAppsCacheUptime = now;
                }
                return resolved;
            }
        }
        if (apps.count == before && POVisitRecentApps(source, 0, visit)) break;
    }
    NSArray<NSString *> *resolved = apps.array;
    @synchronized (self) {
        PORecentAppsCache = resolved;
        PORecentAppsCacheCount = count;
        PORecentAppsCacheUptime = now;
    }
    return resolved;
}

+(NSArray<NSString *> *)filteredUserFacingBundleIds:(NSArray *)raw{
    if (![raw isKindOfClass:[NSArray class]]) return @[];
    NSString *frontMostBundleId = [self frontMostBundleId];
    NSMutableOrderedSet<NSString *> *bundleIds = [NSMutableOrderedSet orderedSet];
    for (id value in raw) {
        if (![value isKindOfClass:NSString.class]) continue;
        NSString *bundleId = (NSString *)value;
        if ([self isUserFacingApplicationBundleId:bundleId] &&
            ![bundleId isEqualToString:frontMostBundleId]) {
            [bundleIds addObject:bundleId];
        }
    }
    return bundleIds.array;
}

+(NSArray<NSString *> *)favoriteBundleIdentifiers{
    NSDictionary *settings = [self settings];
    NSArray *favorites = [settings[@"favorites"] isKindOfClass:NSArray.class] ? settings[@"favorites"] : @[];
    NSArray *filtered = [self filteredUserFacingBundleIds:favorites];
    NSInteger slotLimit = [settings[@"quickSwitchAppSlots"] integerValue];
    if (slotLimit > 0 && filtered.count > (NSUInteger)slotLimit) {
        filtered = [filtered subarrayWithRange:NSMakeRange(0, (NSUInteger)slotLimit)];
    }
    return filtered;
}

+(NSArray<NSString *> *)recentBundleIdentifiers{
    NSDictionary *settings = [self settings];
    NSInteger recentCount = [settings[@"recentAppsCount"] integerValue];
    if (recentCount <= 0) return @[];
    return [self filteredUserFacingBundleIds:[self recentAppsWithCount:(int)recentCount]];
}

+ (NSArray<NSString *> *)quickSwitchBundleIdentifiers {
    // 收藏与最近同时显示：收藏在前、最近在后，去重。
    NSMutableOrderedSet<NSString *> *bundleIds = [NSMutableOrderedSet orderedSet];
    [bundleIds addObjectsFromArray:[self favoriteBundleIdentifiers]];
    [bundleIds addObjectsFromArray:[self recentBundleIdentifiers]];
    return bundleIds.array;
}

+ (NSArray<SBApplication *> *)allUserApplications {
    SBApplicationController *controller = [NSClassFromString(@"SBApplicationController") sharedInstance];
    if (!controller) { return @[]; }
    NSArray<NSString *> *selectorNames = @[@"applications", @"allApplications", @"_applications"];
    for (NSString *name in selectorNames) {
        SEL sel = NSSelectorFromString(name);
        if ([controller respondsToSelector:sel]) {
            id list = ((id (*)(id, SEL))objc_msgSend)(controller, sel);
            if ([list isKindOfClass:[NSArray class]]) {
                return list;
            }
        }
    }
    return @[];
}

+(NSArray<NSString *> *)allUserApplicationBundleIds{
    NSString *frontMost = [self frontMostBundleId];
    NSMutableOrderedSet<NSString *> *bundleIds = [NSMutableOrderedSet orderedSet];
    for (SBApplication *app in [self allUserApplications]) {
        NSString *bundleId = nil;
        if ([app respondsToSelector:@selector(bundleIdentifier)]) {
            bundleId = [app bundleIdentifier];
        }
        if (bundleId.length == 0 && [app respondsToSelector:@selector(displayIdentifier)]) {
            bundleId = [app displayIdentifier];
        }
        if (bundleId.length == 0 || [bundleId isEqualToString:frontMost]) { continue; }
        if (![self isUserFacingApplicationBundleId:bundleId]) { continue; }
        [bundleIds addObject:bundleId];
    }
    return bundleIds.array;
}

// 显示名按 bundleId 进程内缓存：单次查询要走 NSClassFromString + sharedInstance +
// -applicationWithBundleIdentifier: + -displayName，而搜索面板输入/排序会按 O(n)/O(n log n)
// 次数调用它。除 invalidateDisplayNameCache 外，另设 60s TTL 与条数上限兜底，
// 保证装/卸载后即便没有收到通知也不会长期显示旧名。
+(NSString *)displayNameForBundleId:(NSString *)bundleId{
    if (bundleId.length == 0) { return @""; }
    static const NSTimeInterval kPODisplayNameCacheTTL = 60;
    static const NSUInteger kPODisplayNameCacheLimit = 512;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    @synchronized (self) {
        if (PODisplayNameCache && now - PODisplayNameCacheUptime >= kPODisplayNameCacheTTL) {
            PODisplayNameCache = nil;
        }
        NSString *cached = PODisplayNameCache[bundleId];
        if (cached.length > 0) { return cached; }
    }
    SBApplicationController *controller = [NSClassFromString(@"SBApplicationController") sharedInstance];
    SBApplication *app = controller ? [controller applicationWithBundleIdentifier:bundleId] : nil;
    NSString *name = nil;
    if ([app respondsToSelector:@selector(displayName)]) { name = [app displayName]; }
    if (name.length == 0) { name = POValueForKeySafely(app, @"displayName"); }
    if (name.length == 0) { name = bundleId; }
    @synchronized (self) {
        if (PODisplayNameCache.count >= kPODisplayNameCacheLimit) {
            PODisplayNameCache = nil;
        }
        if (!PODisplayNameCache) {
            PODisplayNameCache = [NSMutableDictionary dictionary];
            PODisplayNameCacheUptime = now;
        }
        PODisplayNameCache[bundleId] = name;
    }
    return name;
}

+ (void)invalidateDisplayNameCache {
    @synchronized (self) {
        PODisplayNameCache = nil;
        PODisplayNameCacheUptime = 0;
    }
}

+(UIImage *)imageForBundleId:(NSString *)bundleId{
    return [self iconImageForIdentifier:bundleId];
}

+ (BOOL)isHomeScreenActive {
    Class workspaceClass = NSClassFromString(@"SBMainWorkspace");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    if (![workspaceClass respondsToSelector:shared]) return NO;
    id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, shared);
    SEL active = NSSelectorFromString(@"isSpringBoardActive");
    return [workspace respondsToSelector:active] && ((BOOL (*)(id, SEL))objc_msgSend)(workspace, active);
}

+(NSString *)frontMostBundleId{
    id app = ((SpringBoard *)[UIApplication sharedApplication])._accessibilityFrontMostApplication;
    if ([app respondsToSelector:@selector(bundleIdentifier)]) {
        return [app bundleIdentifier];
    }
    if ([app respondsToSelector:@selector(displayIdentifier)]) {
        return [app displayIdentifier];
    }
    return nil;
}

+ (BOOL)isUserFacingApplicationBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) {
        return NO;
    }

    SBApplicationController *controller = [NSClassFromString(@"SBApplicationController") sharedInstance];
    SBApplication *application = [controller applicationWithBundleIdentifier:bundleId];
    if (!application) {
        return NO;
    }

    return !POApplicationHasHiddenTag(application);
}

+ (UIInterfaceOrientationMask)supportedInterfaceOrientationsForBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) {
        return UIInterfaceOrientationMaskPortrait;
    }
    NSDictionary *info = POInfoDictionaryForBundleIdentifier(bundleId);
    if (!info) {
        return UIInterfaceOrientationMaskPortrait;
    }
    NSString *idiomKey = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad
        ? @"UISupportedInterfaceOrientations~ipad"
        : @"UISupportedInterfaceOrientations~iphone";
    NSArray *orientations = [info[idiomKey] isKindOfClass:[NSArray class]] ? info[idiomKey] : nil;
    if (orientations.count == 0) {
        orientations = [info[@"UISupportedInterfaceOrientations"] isKindOfClass:[NSArray class]]
            ? info[@"UISupportedInterfaceOrientations"]
            : nil;
    }
    UIInterfaceOrientationMask mask = POOrientationMaskFromStrings(orientations);
    if (mask == 0) {
        mask = UIInterfaceOrientationMaskPortrait;
    }
    return mask;
}

+ (BOOL)supportsLandscapeWindowRatio {
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) return YES;
    BSPlatform *platform = [NSClassFromString(@"BSPlatform") sharedInstance];
    return platform.homeButtonType == BSHomeButtonTypeBorderless;
}

// 固化默认配置：既用于 registerDefaults 兜底，也用于「重置设置」时显式写回，
// 保证重置后一定回到这一套默认值，不依赖 persistent domain 删除在自定义 suite 上的行为。
static NSDictionary<NSString *, id> *PODefaultSettingsDictionary(void){
    return @{
        @"enabled": @YES,
        @"favorites": @[],
        @"usageCounts": @{},
        @"recentAppsCount": @12,
        @"quickSwitchAppSlots": @12,
        @"leftHanded": @NO,
        @"hideOnScreenshot": @YES,
        @"hideLabels": @YES,
        @"handleSize": @34,
        @"nubHiddenPercentage": @50,
        @"landscapeBehavior": @"rotate",
        @"landscapeWindowRatio": @"native",
        @"externalURLRoutingEnabled": @YES,
        @"externalURLRoutingWhitelist": @[],
        @"hapticFeedback": @YES,
        @"soundFeedback": @YES,
        @"keyboardAvoiding": @YES,
        @"landscapeKeyboardZoom": @YES,
        @"lockHandle": @NO,
        @"autoNub": @NO,
        @"autoNub-time": @0,
        @"handleActivationGuard": @NO,
        @"iconSize": @35,
        @"handleOpacity": @70,
        @"cardTopInset": @(-60),
        @"cornerRadius": @20,
        @"panelSizePercent": @100,
        @"adjustHandleVerticalGap": @90,
        @"backdropDim": @50,
        @"cardSizePreset": @"Standard",
        @"adjustHandlesEnabled": @YES,
        POEnabledPendingRespringKey: @NO,
    };
}

// 运行时状态键：重置设置时不写回，避免改变插件启用状态与待重启标志。
static BOOL POIsRuntimeStateKey(NSString *key){
    return [key isEqualToString:@"enabled"] || [key isEqualToString:POEnabledPendingRespringKey];
}

+(NSUserDefaults *)settingsDefaults{
    static NSUserDefaults *defaults;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.mlgm.pulloverx"];
        [defaults registerDefaults:PODefaultSettingsDictionary()];
    });
    return defaults;
}
+(NSDictionary<NSString *, id> *)settings{
    @synchronized (self) {
        // TTL 兜底：偏好变更通知若漏发，缓存最多 stale 10s，不会永久用旧设置。
        // 高频路径 10s 内仍走缓存，不放大 dictionaryRepresentation 开销。
        static const NSTimeInterval kPOSettingsCacheTTL = 10;
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (POCachedSettings && now - POCachedSettingsUptime >= kPOSettingsCacheTTL) {
            [self reloadSettings]; // @synchronized 可重入；reload 内会刷新时间戳
        }
        if (!POCachedSettings) {
            NSDictionary *snapshot = [[self settingsDefaults] dictionaryRepresentation];
            PORuntimeEnabled = [snapshot[@"enabled"] boolValue];
            PORuntimeEnabledInitialized = YES;
            POCachedSettings = [snapshot copy];
            POCachedSettingsUptime = now;
            [self updateExternalURLRoutingCacheWithSettings:POCachedSettings];
        }
        return POCachedSettings;
    }
}
+ (void)reloadSettings {
    @synchronized (self) {
        NSDictionary *snapshot = [[self settingsDefaults] dictionaryRepresentation];
        BOOL pendingRespring = [snapshot[POEnabledPendingRespringKey] boolValue];
        if (!PORuntimeEnabledInitialized) {
            PORuntimeEnabled = [snapshot[@"enabled"] boolValue];
            PORuntimeEnabledInitialized = YES;
        } else if (!pendingRespring) {
            PORuntimeEnabled = [snapshot[@"enabled"] boolValue];
        }

        NSMutableDictionary *effectiveSettings = [snapshot mutableCopy];
        effectiveSettings[@"enabled"] = @(PORuntimeEnabled);
        POCachedSettings = [effectiveSettings copy];
        POCachedSettingsUptime = NSProcessInfo.processInfo.systemUptime;
        [self updateExternalURLRoutingCacheWithSettings:POCachedSettings];
    }
}

// 高频交互路径（如拖动调整把手）下就地更新单个缓存键，避免每帧重建全量偏好快照；
// 持久化仍由调用方写入 defaults，其余键保持不变。
+ (void)updateCachedSetting:(NSString *)key value:(id)value {
    if (key.length == 0) {
        return;
    }
    @synchronized (self) {
        NSMutableDictionary *mut = [POCachedSettings mutableCopy] ?: [NSMutableDictionary dictionary];
        mut[key] = value ?: [NSNull null];
        POCachedSettings = [mut copy];
        POCachedSettingsUptime = NSProcessInfo.processInfo.systemUptime;
    }
}
+ (CGFloat)cgFloatSetting:(NSString *)key fallback:(CGFloat)fallback {
    id value = [self settings][key];
    if ([value isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)value doubleValue];
    }
    return fallback;
}

+ (NSString *)stringSetting:(NSString *)key {
    id value = [self settings][key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

+ (NSDictionary<NSString *, NSNumber *> *)usageCounts{
    // 与其他偏好一致走 POCachedSettings 快照：reloadSettings / updateCachedSetting 之外
    // 不重复调用 -dictionaryRepresentation（后者是全量重建，排序比较器里会被放大数千倍）。
    id raw = [self settings][@"usageCounts"];
    return [raw isKindOfClass:[NSDictionary class]] ? raw : @{};
}

+ (NSUInteger)usageCountForBundleId:(NSString *)bundleId{
    if (bundleId.length == 0) { return 0; }
    NSNumber *n = [self usageCounts][bundleId];
    return [n isKindOfClass:[NSNumber class]] ? n.unsignedIntegerValue : 0;
}

+ (void)recordUsageForBundleId:(NSString *)bundleId{
    if (bundleId.length == 0) { return; }
    NSUserDefaults *defaults = [self settingsDefaults];
    NSMutableDictionary<NSString *, NSNumber *> *counts = [[self usageCounts] mutableCopy];
    counts[bundleId] = @([self usageCountForBundleId:bundleId] + 1);
    [defaults setObject:counts forKey:@"usageCounts"];
    [defaults synchronize];
    [self reloadSettings];
}

+ (void)resetUsageCounts{
    NSUserDefaults *defaults = [self settingsDefaults];
    [defaults setObject:@{} forKey:@"usageCounts"];
    [defaults synchronize];
    [self reloadSettings];
}

+ (void)resetAllSettings{
    NSUserDefaults *defaults = [self settingsDefaults];
    // 显式把固化默认值逐项写回 suite，覆盖任何持久覆盖；自定义 suite 上
    // removePersistentDomainForName 可能不生效，故不依赖 domain 删除。
    NSDictionary<NSString *, id> *defaultsDict = PODefaultSettingsDictionary();
    for (NSString *key in defaultsDict) {
        if (POIsRuntimeStateKey(key)) {
            continue;
        }
        [defaults setObject:defaultsDict[key] forKey:key];
    }
    [defaults synchronize];
    POCachedSettings = nil;
    POExternalURLRoutingWhitelist = nil;
    [self reloadSettings];
}

+ (BOOL)isEnabled {
    return [[self settings][@"enabled"] boolValue];
}

+ (BOOL)isExternalURLRoutingEnabled {
    return [[self settings][@"externalURLRoutingEnabled"] boolValue];
}

+ (BOOL)isExternalURLRoutingTargetBundleId:(NSString *)bundleId {
    if (bundleId.length == 0 || ![self isExternalURLRoutingEnabled]) {
        return NO;
    }
    @synchronized (self) {
        return [POExternalURLRoutingWhitelist containsObject:bundleId];
    }
}

+ (UIImage *)iconImageForIdentifier:(NSString *)identifier {
    if (identifier.length == 0) {
        return nil;
    }

    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26) {
        UIImage *iconServicesImage = POIconServicesImageForIdentifier(identifier);
        if (iconServicesImage) {
            return iconServicesImage;
        }
    }

    Class iconControllerClass = NSClassFromString(@"SBIconController");
    if (!iconControllerClass || ![iconControllerClass respondsToSelector:@selector(sharedInstance)]) {
        return POIconServicesImageForIdentifier(identifier);
    }

    SBIconController *iconController = [iconControllerClass sharedInstance];
    if (!iconController) {
        return POIconServicesImageForIdentifier(identifier);
    }

    SBIconModel *iconModel = nil;
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26) {
        if (![iconController respondsToSelector:@selector(iconModel)]) {
            return POIconServicesImageForIdentifier(identifier);
        }
        iconModel = iconController.iconModel;
    } else {
        if (![iconController respondsToSelector:@selector(model)]) {
            return POIconServicesImageForIdentifier(identifier);
        }
        iconModel = iconController.model;
    }
    if (!iconModel || ![iconModel respondsToSelector:@selector(applicationIconForBundleIdentifier:)]) {
        return POIconServicesImageForIdentifier(identifier);
    }

    SBIcon *icon = [iconModel applicationIconForBundleIdentifier:identifier];
    SBHIconImageCache *cache = iconController.tableUIIconImageCache;
    if (!icon || !cache || ![cache respondsToSelector:@selector(imageForIcon:)]) {
        return POIconServicesImageForIdentifier(identifier);
    }
    UIImage *cachedImage = [cache imageForIcon:icon];
    return cachedImage ?: POIconServicesImageForIdentifier(identifier);
}


@end
