#import "GodotLoadingView.h"

@implementation GodotLoadingView {
	UILabel *_messageLabel;
	NSMutableArray<UIView *> *_blocks;
	BOOL _animating;
}

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (!self) {
		return nil;
	}

	self.backgroundColor = [UIColor colorWithRed:0.06 green:0.09 blue:0.16 alpha:1.0];
	self.userInteractionEnabled = NO;

	_messageLabel = [[UILabel alloc] initWithFrame:CGRectZero];
	_messageLabel.translatesAutoresizingMaskIntoConstraints = NO;
	_messageLabel.text = @"正在搭建积木世界";
	_messageLabel.textColor = [UIColor whiteColor];
	_messageLabel.font = [UIFont boldSystemFontOfSize:20.0];
	_messageLabel.textAlignment = NSTextAlignmentCenter;
	[self addSubview:_messageLabel];

	[NSLayoutConstraint activateConstraints:@[
		[_messageLabel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
		[_messageLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-30.0],
	]];

	_blocks = [NSMutableArray array];
	NSArray<UIColor *> *colors = @[
		[UIColor colorWithRed:0.98 green:0.35 blue:0.36 alpha:1.0],
		[UIColor colorWithRed:0.99 green:0.73 blue:0.25 alpha:1.0],
		[UIColor colorWithRed:0.36 green:0.83 blue:0.48 alpha:1.0],
		[UIColor colorWithRed:0.32 green:0.66 blue:0.97 alpha:1.0],
		[UIColor colorWithRed:0.65 green:0.45 blue:0.92 alpha:1.0],
		[UIColor colorWithRed:0.96 green:0.45 blue:0.72 alpha:1.0],
	];

	CGFloat size = 18.0;
	CGFloat spacing = 12.0;
	CGFloat total = colors.count * size + (colors.count - 1) * spacing;
	for (NSUInteger i = 0; i < colors.count; i++) {
		UIView *block = [[UIView alloc] initWithFrame:CGRectMake((self.bounds.size.width - total) / 2.0 + i * (size + spacing), CGRectGetMidY(self.bounds) + 30.0, size, size)];
		block.backgroundColor = colors[i];
		block.layer.cornerRadius = 3.0;
		block.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin;
		[self addSubview:block];
		[_blocks addObject:block];
	}

	return self;
}

- (void)layoutSubviews {
	[super layoutSubviews];
	CGFloat size = 18.0;
	CGFloat spacing = 12.0;
	CGFloat total = _blocks.count * size + (_blocks.count - 1) * spacing;
	for (NSUInteger i = 0; i < _blocks.count; i++) {
		UIView *block = _blocks[i];
		CGRect frame = block.frame;
		frame.origin.x = (self.bounds.size.width - total) / 2.0 + i * (size + spacing);
		frame.origin.y = self.bounds.size.height / 2.0 + 30.0;
		block.frame = frame;
	}
}

- (void)startAnimating {
	if (_animating) {
		return;
	}
	_animating = YES;

	for (NSUInteger i = 0; i < _blocks.count; i++) {
		UIView *block = _blocks[i];
		CABasicAnimation *bounce = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
		bounce.fromValue = @0.0;
		bounce.toValue = @(-26.0);
		bounce.duration = 0.45;
		bounce.beginTime = CACurrentMediaTime() + i * 0.07;
		bounce.autoreverses = YES;
		bounce.repeatCount = HUGE_VALF;
		bounce.removedOnCompletion = NO;
		[block.layer addAnimation:bounce forKey:@"bounce"];
	}
}

- (void)fadeOutAndRemove {
	_animating = NO;
	for (UIView *block in _blocks) {
		[block.layer removeAllAnimations];
	}

	[UIView animateWithDuration:0.25 animations:^{
		self.alpha = 0.0;
	} completion:^(BOOL finished) {
		[self removeFromSuperview];
	}];
}

@end
