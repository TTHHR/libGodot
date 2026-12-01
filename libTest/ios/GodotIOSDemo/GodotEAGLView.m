#import "GodotEAGLView.h"

@implementation GodotEAGLView

+ (Class)layerClass {
	return [CAEAGLLayer class];
}

- (CAEAGLLayer *)godotLayer {
	return (CAEAGLLayer *)self.layer;
}

@end
