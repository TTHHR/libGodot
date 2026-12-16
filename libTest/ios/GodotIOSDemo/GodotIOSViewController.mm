#import "GodotIOSViewController.h"
#import "GodotEAGLView.h"
#import "GodotImagePicker.h"
#import "GodotLoadingView.h"

#include "embedded_export.h"

#define GLAD_GLES2
#include <glad/gl.h>

#import <OpenGLES/EAGL.h>

#include <cmath>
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

#pragma mark - 横屏提示

/// 第一屏的竖屏提示：手机图标来回旋转 + 文案，提示用户把设备横过来。
@interface GodotRotateHintView : UIView

- (void)startAnimating;
- (void)stopAnimating;

@end

@implementation GodotRotateHintView {
	UIView *_phoneView;
	UIView *_homeIndicatorView;
	UILabel *_titleLabel;
	UILabel *_subtitleLabel;
	BOOL _animating;
}

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (!self) {
		return nil;
	}

	self.backgroundColor = [UIColor colorWithRed:0.06 green:0.09 blue:0.16 alpha:1.0];
	self.userInteractionEnabled = NO;

	_phoneView = [[UIView alloc] initWithFrame:CGRectZero];
	_phoneView.layer.borderColor = [UIColor whiteColor].CGColor;
	_phoneView.layer.borderWidth = 3.0;
	_phoneView.layer.cornerRadius = 14.0;
	[self addSubview:_phoneView];

	_homeIndicatorView = [[UIView alloc] initWithFrame:CGRectZero];
	_homeIndicatorView.backgroundColor = [UIColor whiteColor];
	_homeIndicatorView.layer.cornerRadius = 2.0;
	[_phoneView addSubview:_homeIndicatorView];

	_titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
	_titleLabel.text = @"请将设备横屏";
	_titleLabel.textColor = [UIColor whiteColor];
	_titleLabel.font = [UIFont boldSystemFontOfSize:22.0];
	_titleLabel.textAlignment = NSTextAlignmentCenter;
	[self addSubview:_titleLabel];

	_subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
	_subtitleLabel.text = @"横屏后自动进入游戏";
	_subtitleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.7];
	_subtitleLabel.font = [UIFont systemFontOfSize:15.0];
	_subtitleLabel.textAlignment = NSTextAlignmentCenter;
	[self addSubview:_subtitleLabel];

	return self;
}

- (void)layoutSubviews {
	[super layoutSubviews];

	CGFloat width = self.bounds.size.width;
	CGFloat height = self.bounds.size.height;

	CGSize phoneSize = CGSizeMake(64.0, 116.0);
	_phoneView.bounds = CGRectMake(0.0, 0.0, phoneSize.width, phoneSize.height);
	_phoneView.center = CGPointMake(width / 2.0, height / 2.0 - 70.0);
	_homeIndicatorView.frame = CGRectMake((phoneSize.width - 22.0) / 2.0, phoneSize.height - 13.0, 22.0, 4.0);

	_titleLabel.frame = CGRectMake(0.0, CGRectGetMaxY(_phoneView.frame) + 44.0, width, 30.0);
	_subtitleLabel.frame = CGRectMake(0.0, CGRectGetMaxY(_titleLabel.frame) + 10.0, width, 22.0);
}

- (void)startAnimating {
	if (_animating) {
		return;
	}
	_animating = YES;

	// 竖屏 -> 横屏（逆时针 90°）再转回来，循环播放。
	CABasicAnimation *rotate = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
	rotate.fromValue = @0.0;
	rotate.toValue = @(-M_PI_2);
	rotate.duration = 1.1;
	rotate.autoreverses = YES;
	rotate.repeatCount = HUGE_VALF;
	rotate.removedOnCompletion = NO;
	rotate.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
	[_phoneView.layer addAnimation:rotate forKey:@"rotate"];
}

- (void)stopAnimating {
	_animating = NO;
	[_phoneView.layer removeAnimationForKey:@"rotate"];
}

@end

#pragma mark - 宿主视图控制器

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
	BOOL _godotStarted;
	BOOL _appInBackground;
	UILabel *_fpsLabel;
	NSUInteger _fpsFrameCount;
	CFTimeInterval _fpsLastTime;
	double _initGodotEndTime;
	BOOL _firstRunTimingLogged;
	GodotLoadingView *_loadingView;
	GodotRotateHintView *_rotateHintView;
	BOOL _hintShown;
	BOOL _didRequestLandscape;
	BOOL _landscapeRequestPending;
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

	// 第一屏只做方向处理：先尝试强制横屏，横屏后才走 Godot 的生命周期（GL / initGodotOs / godotLibSetup / 帧循环）。
	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center addObserver:self
	           selector:@selector(appDidEnterBackground:)
	               name:UIApplicationDidEnterBackgroundNotification
	             object:nil];
	[center addObserver:self
	           selector:@selector(appWillEnterForeground:)
	               name:UIApplicationWillEnterForegroundNotification
	             object:nil];
	[center addObserver:self
	           selector:@selector(deviceOrientationDidChange:)
	               name:UIDeviceOrientationDidChangeNotification
	             object:nil];
	[[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
}

- (void)viewDidAppear:(BOOL)animated {
	[super viewDidAppear:animated];

	if (_didRequestLandscape) {
		[self updateOrientationState];
		return;
	}
	_didRequestLandscape = YES;

	if ([self isLandscapeInterface]) {
		[self updateOrientationState];
		return;
	}

	// 启动时主动请求横屏；系统拒绝（例如开了方向锁定）或超时后，再走横屏提示。
	[self requestLandscapeOrientation];
	[self scheduleOrientationCheckAfter:1.0];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
	[super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
	[coordinator animateAlongsideTransition:nil
	                             completion:^(id<UIViewControllerTransitionCoordinatorContext> _Nonnull context) {
		                             self->_landscapeRequestPending = NO;
		                             [self updateOrientationState];
	                             }];
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[[UIDevice currentDevice] endGeneratingDeviceOrientationNotifications];
	[_displayLink invalidate];
	if (_godotInited) {
		godotLibShutdown();
	}
	[EAGLContext setCurrentContext:nil];
}

#pragma mark - 方向

// 宿主声明支持全部方向（过审需要），游戏本身只在横屏下运行。
- (BOOL)shouldAutorotate {
	return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
	return UIInterfaceOrientationMaskAll;
}

- (BOOL)isLandscapeInterface {
	UIWindowScene *windowScene = self.view.window.windowScene;
	if (windowScene != nil) {
		return UIInterfaceOrientationIsLandscape(windowScene.interfaceOrientation);
	}

	CGSize size = self.view.bounds.size;
	if (size.width > 0.0 && size.height > 0.0) {
		return size.width > size.height;
	}

	UIDeviceOrientation deviceOrientation = [UIDevice currentDevice].orientation;
	if (UIDeviceOrientationIsValidInterfaceOrientation(deviceOrientation)) {
		return UIDeviceOrientationIsLandscape(deviceOrientation);
	}

	// 方向未知时先不启动 Godot，等 viewDidAppear / 布局给出确定方向。
	return NO;
}

- (void)deviceOrientationDidChange:(NSNotification *)notification {
	// 设备方向先于界面方向变化，延后一轮 runloop 再判断界面方向。
	dispatch_async(dispatch_get_main_queue(), ^{
		[self updateOrientationState];
	});
}

// 主动请求横屏：宿主支持全部方向，这里直接向系统申请把界面转到横屏。
- (void)requestLandscapeOrientation {
	UIWindowScene *windowScene = self.view.window.windowScene;
	if (windowScene == nil) {
		return;
	}

	_landscapeRequestPending = YES;

	if (@available(iOS 16.0, *)) {
		UIWindowSceneGeometryPreferencesIOS *preferences = [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscape];
		[windowScene requestGeometryUpdateWithPreferences:preferences
		                                    errorHandler:^(NSError *_Nonnull error) {
			                                    // 例如系统开了方向锁定：保持 pending，交给超时检查去显示横屏提示。
			                                    NSLog(@"[iOS host] request landscape failed: %@", error.localizedDescription);
		                                    }];
	} else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
		[[UIDevice currentDevice] setValue:@(UIInterfaceOrientationLandscapeRight) forKey:@"orientation"];
		[UIViewController attemptRotationToDeviceOrientation];
#pragma clang diagnostic pop
	}
}

// 强制横屏没有成功（系统拒绝或没有发生旋转）时，超时后重新判断方向，仍然不是横屏就显示提示。
- (void)scheduleOrientationCheckAfter:(NSTimeInterval)delay {
	__weak GodotIOSViewController *weakSelf = self;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		GodotIOSViewController *strongSelf = weakSelf;
		if (!strongSelf) {
			return;
		}
		strongSelf->_landscapeRequestPending = NO;
		[strongSelf updateOrientationState];
	});
}

- (void)updateOrientationState {
	// 强制横屏请求还没出结果，先不显示提示。
	if (_landscapeRequestPending) {
		return;
	}

	if (![self isLandscapeInterface]) {
		[self showRotateHint];
		_displayLink.paused = YES;
		return;
	}

	[self hideRotateHint];
	if (!_godotStarted) {
		[self startGodot];
		return;
	}
	if (!_appInBackground) {
		_displayLink.paused = NO;
	}
}

- (void)showRotateHint {
	if (!_rotateHintView) {
		_rotateHintView = [[GodotRotateHintView alloc] initWithFrame:self.view.bounds];
		_rotateHintView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
		[self.view addSubview:_rotateHintView];
	}
	[_rotateHintView startAnimating];
	if (_hintShown) {
		return;
	}
	_hintShown = YES;
	_rotateHintView.hidden = NO;
	_rotateHintView.alpha = 0.0;
	[UIView animateWithDuration:0.2
	                 animations:^{
		                 self->_rotateHintView.alpha = 1.0;
	                 }];
}

- (void)hideRotateHint {
	if (!_rotateHintView || !_hintShown) {
		return;
	}
	_hintShown = NO;
	[_rotateHintView stopAnimating];
	[UIView animateWithDuration:0.25
	                 animations:^{
		                 self->_rotateHintView.alpha = 0.0;
	                 }
	                 completion:^(BOOL finished) {
		                 if (!self->_hintShown) {
			                 self->_rotateHintView.hidden = YES;
		                 }
	                 }];
}

#pragma mark - Godot 生命周期

- (void)startGodot {
	if (_godotStarted) {
		return;
	}
	_godotStarted = YES;
	fprintf(stderr, "[iOS timing] launch -> startGodot (landscape): %.3f ms\n", (CACurrentMediaTime() - GodotIOSLaunchTime) * 1000.0);

	if (![self initOpenGL]) {
		return;
	}
	[self initGodot];
	[GodotImagePicker installWithViewController:self];

	_displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)];
	[_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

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
	_rotateHintView.frame = self.view.bounds;

	[self updateOrientationState];

	GLint w = (GLint)(self.view.bounds.size.width * self.view.contentScaleFactor);
	GLint h = (GLint)(self.view.bounds.size.height * self.view.contentScaleFactor);
	// 竖屏时 Godot 不运行，也不要把竖屏尺寸传给引擎。
	if (_godotStarted && [self isLandscapeInterface] && (w != _width || h != _height)) {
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
	//fprintf(stderr, "[iOS host] FPS %.1f (%.2f ms)\n", fps, frame_ms);

	_fpsFrameCount = 0;
	_fpsLastTime = timestamp;
}

- (BOOL)acceptsTouches {
	// 竖屏提示期间（以及后台）Godot 不运行，不把触摸喂给引擎。
	return _godotStarted && !_displayLink.paused;
}

- (void)sendTouch:(UITouch *)touch pressed:(BOOL)pressed {
	if (![self acceptsTouches]) {
		return;
	}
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
	if (![self acceptsTouches]) {
		return;
	}
	UITouch *touch = [touches anyObject];
	CGPoint p = [touch locationInView:self.view];
	float scale = (float)self.view.contentScaleFactor;
	godotLibMouseButton(1, false, (float)p.x * scale, (float)p.y * scale, 0);
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
	[self touchesEnded:touches withEvent:event];
}

- (void)appDidEnterBackground:(NSNotification *)notification {
	_appInBackground = YES;
	_displayLink.paused = YES;
}

- (void)appWillEnterForeground:(NSNotification *)notification {
	_appInBackground = NO;
	if (_context) {
		[EAGLContext setCurrentContext:_context];
	}
	_fpsFrameCount = 0;
	_fpsLastTime = CACurrentMediaTime();
	[self updateOrientationState];
}

@end
