#import <UIKit/UIKit.h>
#import <QuartzCore/CAEAGLLayer.h>

@interface GodotEAGLView : UIView

@property (nonatomic, readonly) CAEAGLLayer *godotLayer;

@end
