#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "GodotIOSAppDelegate.h"

double GodotIOSLaunchTime = 0.0;

int main(int argc, char *argv[]) {
	@autoreleasepool {
		GodotIOSLaunchTime = CACurrentMediaTime();
		return UIApplicationMain(argc, argv, nil, NSStringFromClass([GodotIOSAppDelegate class]));
	}
}
