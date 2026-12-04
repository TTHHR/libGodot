#import "GodotIOSViewController.h"
#import "GodotEAGLView.h"
#import "GodotLoadingView.h"

#include "embedded_export.h"

#define GLAD_GLES2
#include <glad/gl.h>

#import <OpenGLES/EAGL.h>

#include <cstdarg>
#include <cstdio>
#include <dlfcn.h>
#include <string>

static void GodotLogger(const char *format, ...) {
	va_list args;
	va_start(args, format);
	vfprintf(stderr, format, args);
	va_end(args);
	fputc('\n', stderr);
}

static GLADapiproc GodotGLGetProcAddress(const char *name) {
	return reinterpret_cast<GLADapiproc>(dlsym(RTLD_DEFAULT, name));
}

// GLAD 与 GLES3 rasterizer 在 EGL_STATIC 模式下会调用 eglGetProcAddress；
// iOS 没有 EGL，这里用 dlsym 从 OpenGLES framework 解析符号。
extern "C" void *eglGetProcAddress(const char *name) {
	return dlsym(RTLD_DEFAULT, name);
}

@implementation GodotIOSViewController {
	EAGLContext *_context;
	GLuint _framebuffer;
	GLuint _colorBuffer;
	GLuint _depthBuffer;
	GLint _width;
	GLint _height;
	CADisplayLink *_displayLink;
	GODOT_LIB_STEP_TYPE _step;
	BOOL _godotInited;
	UILabel *_fpsLabel;
	NSUInteger _fpsFrameCount;
	CFTimeInterval _fpsLastTime;
	double _initGodotEndTime;
	BOOL _firstRunTimingLogged;
	GodotLoadingView *_loadingView;
}

- (void)loadView {
	fprintf(stderr, "[iOS timing] launch -> loadView: %.3f ms\n", (CACurrentMediaTime() - GodotIOSLaunchTime) * 1000.0);

	GodotEAGLView *view = [[GodotEAGLView alloc] initWithFrame:[UIScreen mainScreen].bounds];
	view.contentScaleFactor = [UIScreen mainScreen].scale;
	view.multipleTouchEnabled = NO;
	view.userInteractionEnabled = YES;
	self.view = view;

	_loadingView = [[GodotLoadingView alloc] initWithFrame:view.bounds];
	_loadingView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	[_loadingView startAnimating];
	[view addSubview:_loadingView];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	[self initOpenGL];
	[self initGodot];

	_displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)];
	[_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

	[[NSNotificationCenter defaultCenter] addObserver:self
	                                         selector:@selector(appDidEnterBackground:)
	                                             name:UIApplicationDidEnterBackgroundNotification
	                                           object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self
	                                         selector:@selector(appWillEnterForeground:)
	                                             name:UIApplicationWillEnterForegroundNotification
	                                           object:nil];

	_fpsLabel = [[UILabel alloc] initWithFrame:CGRectZero];
	_fpsLabel.textColor = [UIColor whiteColor];
	_fpsLabel.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.5];
	_fpsLabel.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular];
	_fpsLabel.textAlignment = NSTextAlignmentLeft;
	_fpsLabel.userInteractionEnabled = NO;
	_fpsLabel.layer.cornerRadius = 4.0;
	_fpsLabel.clipsToBounds = YES;
	_fpsLabel.text = @"FPS --";
	[self.view addSubview:_fpsLabel];

	_fpsLastTime = CACurrentMediaTime();
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[_displayLink invalidate];
	godotLibShutdown();
	[EAGLContext setCurrentContext:nil];
}

- (BOOL)initOpenGL {
	double glStart = CACurrentMediaTime();

	_context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
	if (!_context) {
		fprintf(stderr, "Failed to create GLES3 EAGLContext\n");
		fprintf(stderr, "[iOS timing] initOpenGL: %.3f ms\n", (CACurrentMediaTime() - glStart) * 1000.0);
		return NO;
	}
	if (![EAGLContext setCurrentContext:_context]) {
		fprintf(stderr, "Failed to make EAGLContext current\n");
		fprintf(stderr, "[iOS timing] initOpenGL: %.3f ms\n", (CACurrentMediaTime() - glStart) * 1000.0);
		return NO;
	}
	if (!gladLoadGLES2((GLADloadfunc)GodotGLGetProcAddress)) {
		fprintf(stderr, "Failed to load GLES2 functions\n");
		fprintf(stderr, "[iOS timing] initOpenGL: %.3f ms\n", (CACurrentMediaTime() - glStart) * 1000.0);
		return NO;
	}

	GodotEAGLView *view = (GodotEAGLView *)self.view;
	CAEAGLLayer *layer = view.godotLayer;
	layer.opaque = YES;
	layer.drawableProperties = @{
		kEAGLDrawablePropertyRetainedBacking : @NO,
		kEAGLDrawablePropertyColorFormat : kEAGLColorFormatRGBA8,
	};

	[self resizeFramebuffer];
	fprintf(stderr, "[iOS timing] initOpenGL: %.3f ms\n", (CACurrentMediaTime() - glStart) * 1000.0);
	return YES;
}

- (void)resizeFramebuffer {
	if (!_context) {
		return;
	}
	[EAGLContext setCurrentContext:_context];

	if (_framebuffer) {
		glDeleteFramebuffers(1, &_framebuffer);
	}
	if (_colorBuffer) {
		glDeleteRenderbuffers(1, &_colorBuffer);
	}
	if (_depthBuffer) {
		glDeleteRenderbuffers(1, &_depthBuffer);
	}

	glGenFramebuffers(1, &_framebuffer);
	glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);

	glGenRenderbuffers(1, &_colorBuffer);
	glBindRenderbuffer(GL_RENDERBUFFER, _colorBuffer);
	[_context renderbufferStorage:GL_RENDERBUFFER fromDrawable:((GodotEAGLView *)self.view).godotLayer];
	glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &_width);
	glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &_height);
	glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _colorBuffer);

	glGenRenderbuffers(1, &_depthBuffer);
	glBindRenderbuffer(GL_RENDERBUFFER, _depthBuffer);
	glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT16, _width, _height);
	glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, _depthBuffer);

	if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
		fprintf(stderr, "Godot framebuffer is incomplete\n");
	}
	glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);

	// GLES3 rasterizer 固定渲染到 TextureStorage::system_fbo（默认 0）。
	// iOS 没有可用的默认 framebuffer，必须把它指向 EAGL layer 的 FBO。
	godotLibSetSystemFramebuffer((unsigned int)_framebuffer);

	if (_godotInited) {
		godotLibWindowChange(_width, _height);
	}
}

- (void)initGodot {
	double methodStart = CACurrentMediaTime();
	fprintf(stderr, "[iOS timing] launch -> initGodot: %.3f ms\n", (methodStart - GodotIOSLaunchTime) * 1000.0);

	double osStart = CACurrentMediaTime();
	initGodotOs(GodotLogger);
	double osElapsed = CACurrentMediaTime() - osStart;
	_godotInited = YES;

	// 获取 App Bundle 中的 game.pck
	NSString *pckPath = [[NSBundle mainBundle]
	                     pathForResource:@"liwik"
	                     ofType:@"pck"];

	if (pckPath == nil) {
		NSLog(@"Cannot find game.pck in App Bundle");
		_initGodotEndTime = CACurrentMediaTime();
		_firstRunTimingLogged = YES;
		fprintf(stderr, "[iOS timing] initGodotOs: %.3f ms\n", osElapsed * 1000.0);
		fprintf(stderr, "[iOS timing] initGodot total: %.3f ms\n", (_initGodotEndTime - methodStart) * 1000.0);
		return;
	}

	// 获取宿主可执行文件路径
	NSString *executablePath = [[NSBundle mainBundle] executablePath];

	std::string pck = [pckPath UTF8String];
	std::string exec = [executablePath UTF8String];

	// Godot 命令行参数
	char mainPackArg[] = "--main-pack";

	char *cmdLine[] = {
		mainPackArg,
		const_cast<char *>(pck.c_str()),
		nullptr
	};

	if (!godotLibSetup(exec.c_str(), cmdLine, 2)) {
		fprintf(stderr, "Godot setup failed\n");
		_initGodotEndTime = CACurrentMediaTime();
		_firstRunTimingLogged = YES;
		fprintf(stderr, "[iOS timing] initGodotOs: %.3f ms\n", osElapsed * 1000.0);
		fprintf(stderr, "[iOS timing] initGodot total: %.3f ms\n", (_initGodotEndTime - methodStart) * 1000.0);
		return;
	}

	_step = GODOT_LIB_SETUP2;
	godotLibWindowChange(_width, _height);

	_initGodotEndTime = CACurrentMediaTime();
	_firstRunTimingLogged = NO;
	fprintf(stderr, "[iOS timing] initGodotOs: %.3f ms\n", osElapsed * 1000.0);
	fprintf(stderr, "[iOS timing] initGodot total: %.3f ms\n", (_initGodotEndTime - methodStart) * 1000.0);
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	_fpsLabel.frame = CGRectMake(12.0, self.view.safeAreaInsets.top + 8.0, 190.0, 24.0);
	_loadingView.frame = self.view.bounds;
	GLint w = (GLint)(self.view.bounds.size.width * self.view.contentScaleFactor);
	GLint h = (GLint)(self.view.bounds.size.height * self.view.contentScaleFactor);
	if (w != _width || h != _height) {
		[self resizeFramebuffer];
	}
}

- (void)frame:(CADisplayLink *)link {
	if (godotLibShouldQuit()) {
		[_displayLink invalidate];
		return;
	}

	[EAGLContext setCurrentContext:_context];
	glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);

	bool swap = godotLibStep(_step);
	if (_step == GODOT_LIB_SETUP2) {
		_step = GODOT_LIB_SET_BOOT_LOGO;
	} else if (_step == GODOT_LIB_SET_BOOT_LOGO) {
		_step = GODOT_LIB_INIT;
	} else if (_step == GODOT_LIB_INIT) {
		_step = GODOT_LIB_RUN;
	}

	if (_step == GODOT_LIB_RUN && !_firstRunTimingLogged) {
		fprintf(stderr, "[iOS timing] initGodot done -> first RUN frame: %.3f ms\n", (CACurrentMediaTime() - _initGodotEndTime) * 1000.0);
		_firstRunTimingLogged = YES;
	}

	if (swap && _step == GODOT_LIB_RUN) {
		glBindRenderbuffer(GL_RENDERBUFFER, _colorBuffer);
		[_context presentRenderbuffer:GL_RENDERBUFFER];

		if (_loadingView) {
			[_loadingView fadeOutAndRemove];
			_loadingView = nil;
		}
	}

	[self updateFpsWithTimestamp:link.timestamp];
}

- (void)updateFpsWithTimestamp:(CFTimeInterval)timestamp {
	_fpsFrameCount++;
	if (_fpsLastTime <= 0) {
		_fpsLastTime = timestamp;
		return;
	}

	CFTimeInterval elapsed = timestamp - _fpsLastTime;
	if (elapsed < 1.0) {
		return;
	}

	double fps = (double)_fpsFrameCount / elapsed;
	double frame_ms = 1000.0 / fps;
	_fpsLabel.text = [NSString stringWithFormat:@"FPS %.1f  %.2f ms", fps, frame_ms];
	fprintf(stderr, "[iOS host] FPS %.1f (%.2f ms)\n", fps, frame_ms);

	_fpsFrameCount = 0;
	_fpsLastTime = timestamp;
}

- (void)sendTouch:(UITouch *)touch pressed:(BOOL)pressed {
	CGPoint p = [touch locationInView:self.view];
	float scale = (float)self.view.contentScaleFactor;
	float x = (float)p.x * scale;
	float y = (float)p.y * scale;
	godotLibMouseMove(x, y, 0);
	if (pressed) {
		godotLibMouseButton(1, true, x, y, 0);
	}
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[self sendTouch:[touches anyObject] pressed:YES];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[self sendTouch:[touches anyObject] pressed:NO];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	UITouch *touch = [touches anyObject];
	CGPoint p = [touch locationInView:self.view];
	float scale = (float)self.view.contentScaleFactor;
	godotLibMouseButton(1, false, (float)p.x * scale, (float)p.y * scale, 0);
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[self touchesEnded:touches withEvent:event];
}

- (void)appDidEnterBackground:(NSNotification *)notification {
	_displayLink.paused = YES;
}

- (void)appWillEnterForeground:(NSNotification *)notification {
	[EAGLContext setCurrentContext:_context];
	_fpsFrameCount = 0;
	_fpsLastTime = CACurrentMediaTime();
	_displayLink.paused = NO;
}

@end
