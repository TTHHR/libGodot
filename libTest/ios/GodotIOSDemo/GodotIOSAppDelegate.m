#import "GodotIOSAppDelegate.h"
#import "GodotIOSViewController.h"

#import <QuartzCore/QuartzCore.h>
#include <stdio.h>

@implementation GodotIOSAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
	return YES;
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
