//
//  POApplicationHelper.h
//  PullOverX
//
//  Created by Will Smillie on 4/8/19.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "SpringBoardInterfaces.h"

@interface POApplicationHelper : NSObject

+ (NSArray<NSString *> *)recentAppsWithCount:(int)count;
+ (NSArray<NSString *> *)quickSwitchBundleIdentifiers;
+ (NSArray<NSString *> *)favoriteBundleIdentifiers;
+ (NSArray<NSString *> *)recentBundleIdentifiers;
+ (NSArray<NSString *> *)allUserApplicationBundleIds;
+ (NSString *)displayNameForBundleId:(NSString *)bundleId;
+ (void)invalidateDisplayNameCache;
+ (UIImage *)imageForBundleId:(NSString *)bundleId;
+ (NSString *)frontMostBundleId;
+ (BOOL)isHomeScreenActive;
+ (BOOL)isUserFacingApplicationBundleId:(NSString *)bundleId;
+ (UIInterfaceOrientationMask)supportedInterfaceOrientationsForBundleId:(NSString *)bundleId;
+ (BOOL)supportsLandscapeWindowRatio;

+ (NSUserDefaults *)settingsDefaults;
+ (NSDictionary<NSString *, id> *)settings;
+ (void)reloadSettings;
+ (void)updateCachedSetting:(NSString *)key value:(id)value;
+ (BOOL)isEnabled;
+ (BOOL)isExternalURLRoutingEnabled;
+ (BOOL)isExternalURLRoutingTargetBundleId:(NSString *)bundleId;

+ (CGFloat)cgFloatSetting:(NSString *)key fallback:(CGFloat)fallback;
+ (NSString *)stringSetting:(NSString *)key;

+ (NSDictionary<NSString *, NSNumber *> *)usageCounts;
+ (NSUInteger)usageCountForBundleId:(NSString *)bundleId;
+ (void)recordUsageForBundleId:(NSString *)bundleId;
+ (void)resetUsageCounts;
+ (void)resetAllSettings;

+ (UIImage *)iconImageForIdentifier:(NSString *)identifier;

@end
