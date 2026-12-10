#import "GodotIOSAppDelegate.h"
#import "GodotIOSViewController.h"

#import <QuartzCore/QuartzCore.h>
#include <stdio.h>

@implementation GodotIOSAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
	return YES;
}

// 声明支持全部方向（过审需要）；游戏本身只在横屏下运行，竖屏由宿主提示用户横屏。
- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
	return UIInterfaceOrientationMaskAll;
}

- (UISceneConfiguration *)application:(UIApplication *)application
	configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
	                               options:(UISceneConnectionOptions *)options API_AVAILABLE(ios(13.0)) {
	UISceneConfiguration *configuration = [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:connectingSceneSession.role];
	configuration.delegateClass = [GodotIOSAppDelegate class];
	return configuration;
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions API_AVAILABLE(ios(13.0)) {
	if (![scene isKindOfClass:[UIWindowScene class]]) {
		return;
	}

	fprintf(stderr, "[iOS timing] launch -> scene connect: %.3f ms\n", (CACurrentMediaTime() - GodotIOSLaunchTime) * 1000.0);

	UIWindowScene *windowScene = (UIWindowScene *)scene;
	self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
	self.window.rootViewController = [[GodotIOSViewController alloc] init];
	[self.window makeKeyAndVisible];
}

@end
