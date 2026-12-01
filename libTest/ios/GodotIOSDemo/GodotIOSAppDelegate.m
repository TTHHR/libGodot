#import "GodotIOSAppDelegate.h"
#import "GodotIOSViewController.h"

@implementation GodotIOSAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
	self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
	self.window.rootViewController = [[GodotIOSViewController alloc] init];
	[self.window makeKeyAndVisible];
	return YES;
}

@end
