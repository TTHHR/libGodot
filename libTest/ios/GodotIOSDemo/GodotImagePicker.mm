#import "GodotImagePicker.h"

#import "embedded_export.h"

#import <PhotosUI/PhotosUI.h>
#import <TOCropViewController.h>
#import <UIKit/UIKit.h>

static GodotImagePicker *godot_shared_image_picker = nil;

static void godot_send_picker_result(NSDictionary *result) {
	if (![result isKindOfClass:[NSDictionary class]]) {
		result = @{ @"ok" : @NO, @"cancelled" : @NO, @"error" : @"Invalid image picker result" };
	}

	NSError *json_error = nil;
	NSData *json_data = nil;
	@try {
		json_data = [NSJSONSerialization dataWithJSONObject:result options:0 error:&json_error];
	} @catch (NSException *exception) {
		json_error = [NSError errorWithDomain:@"GodotImagePicker" code:1 userInfo:@{NSLocalizedDescriptionKey : exception.reason ?: @"JSON serialization failed"}];
	}

	if (!json_data) {
		NSDictionary *fallback = @{
			@"ok" : @NO,
			@"cancelled" : @NO,
			@"error" : json_error.localizedDescription ?: @"JSON serialization failed",
		};
		json_data = [NSJSONSerialization dataWithJSONObject:fallback options:0 error:nil];
	}
	if (!json_data) {
		return;
	}

	NSString *json = [[NSString alloc] initWithData:json_data encoding:NSUTF8StringEncoding];
	if (!json) {
		return;
	}
	const char *json_c = json.UTF8String;
	if (json_c) {
		godotLibImagePickerResult(json_c);
	}
}

static NSDictionary *godot_picker_error(NSString *message, BOOL cancelled) {
	return @{
		@"ok" : @NO,
		@"cancelled" : @(cancelled),
		@"error" : message.length > 0 ? message : @"Unknown image picker error",
	};
}

static NSDictionary *godot_parse_options(NSString *options_json) {
	if (options_json.length == 0) {
		return @{};
	}
	NSData *options_data = [options_json dataUsingEncoding:NSUTF8StringEncoding];
	if (!options_data) {
		return @{};
	}

	id parsed = nil;
	@try {
		parsed = [NSJSONSerialization JSONObjectWithData:options_data options:0 error:nil];
	} @catch (NSException *) {
		parsed = nil;
	}
	return [parsed isKindOfClass:[NSDictionary class]] ? parsed : @{};
}

static double godot_double_value(id value, double fallback) {
	if ([value isKindOfClass:[NSNumber class]]) {
		return [(NSNumber *)value doubleValue];
	}
	if ([value isKindOfClass:[NSString class]]) {
		return [(NSString *)value doubleValue];
	}
	return fallback;
}

static NSString *godot_string_value(id value, NSString *fallback) {
	if ([value isKindOfClass:[NSString class]]) {
		return (NSString *)value;
	}
	return fallback;
}

static void godot_image_pick_request(const char *options_json) {
	NSString *options = @"{}";
	if (options_json) {
		NSString *decoded = [NSString stringWithUTF8String:options_json];
		if (decoded) {
			options = decoded;
		}
	}
	NSString *captured_options = [options copy];
	dispatch_async(dispatch_get_main_queue(), ^{
		[[GodotImagePicker shared] presentWithOptions:captured_options];
	});
}

@implementation GodotImagePicker {
	__weak UIViewController *_viewController;
	NSString *_tempDir;
	NSDictionary *_pickerOptions;
}

+ (GodotImagePicker *)shared {
	return godot_shared_image_picker;
}

+ (void)installWithViewController:(UIViewController *)viewController {
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		godot_shared_image_picker = [[GodotImagePicker alloc] init];
	});

	NSString *tempDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"GodotImagePicker"];
	[[NSFileManager defaultManager] createDirectoryAtPath:tempDir
	                          withIntermediateDirectories:YES
	                                           attributes:nil
	                                                error:nil];

	godot_shared_image_picker->_viewController = viewController;
	godot_shared_image_picker->_tempDir = tempDir;

	godotLibSetImagePickerTempDir(tempDir.UTF8String);
	godotLibSetImagePickerRequestCallback(godot_image_pick_request);
}

- (void)presentWithOptions:(NSString *)optionsJson {
	UIViewController *viewController = _viewController;
	if (!viewController || !viewController.view.window) {
		godot_send_picker_result(godot_picker_error(@"Host view controller is not ready", NO));
		return;
	}
	if (viewController.presentedViewController) {
		godot_send_picker_result(godot_picker_error(@"Another view controller is already presented", NO));
		return;
	}

	_pickerOptions = [godot_parse_options(optionsJson) copy];

	PHPickerConfiguration *configuration = [[PHPickerConfiguration alloc] init];
	configuration.filter = [PHPickerFilter imagesFilter];
	configuration.selectionLimit = 1;

	PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
	picker.delegate = self;
	picker.modalPresentationStyle = UIModalPresentationFormSheet;
	if (picker.popoverPresentationController) {
		picker.popoverPresentationController.sourceView = viewController.view;
	}
	[viewController presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results API_AVAILABLE(ios(14.0)) {
	__weak GodotImagePicker *weakSelf = self;

	if (results.count == 0) {
		[picker dismissViewControllerAnimated:YES completion:^{
			godot_send_picker_result(godot_picker_error(@"Image picking cancelled", YES));
		}];
		return;
	}

	PHPickerResult *result = results.firstObject;
	NSItemProvider *provider = result.itemProvider;
	if (!provider) {
		[picker dismissViewControllerAnimated:YES completion:^{
			godot_send_picker_result(godot_picker_error(@"Picked image has no item provider", NO));
		}];
		return;
	}

	[provider loadFileRepresentationForTypeIdentifier:@"public.image"
	                                 completionHandler:^(NSURL *_Nullable url, NSError *_Nullable error) {
		GodotImagePicker *strongSelf = weakSelf;
		if (!strongSelf) {
			return;
		}

		NSError *loadError = error;
		UIImage *image = nil;
		if (!loadError && url) {
			NSData *sourceData = [NSData dataWithContentsOfURL:url];
			image = [UIImage imageWithData:sourceData];
			if (!image) {
				loadError = [NSError errorWithDomain:@"GodotImagePicker" code:2 userInfo:@{NSLocalizedDescriptionKey : @"Cannot decode picked image"}];
			}
		}
		if (!loadError && !image) {
			loadError = [NSError errorWithDomain:@"GodotImagePicker" code:3 userInfo:@{NSLocalizedDescriptionKey : @"Cannot load picked image"}];
		}

		dispatch_async(dispatch_get_main_queue(), ^{
			if (loadError || !image) {
				[picker dismissViewControllerAnimated:YES completion:^{
					godot_send_picker_result(godot_picker_error(loadError.localizedDescription ?: @"Cannot load picked image", NO));
				}];
				return;
			}
			[strongSelf presentCropperWithImage:image fromPicker:picker];
		});
	}];
}

- (void)presentCropperWithImage:(UIImage *)image fromPicker:(PHPickerViewController *)picker {
	UIViewController *host = _viewController;
	if (!host) {
		[picker dismissViewControllerAnimated:YES completion:^{
			godot_send_picker_result(godot_picker_error(@"Host view controller is not ready", NO));
		}];
		return;
	}

	__weak GodotImagePicker *weakSelf = self;
	[picker dismissViewControllerAnimated:YES completion:^{
		GodotImagePicker *strongSelf = weakSelf;
		if (!strongSelf) {
			return;
		}

		TOCropViewController *cropper = [[TOCropViewController alloc] initWithImage:image];
		cropper.delegate = strongSelf;
		NSDictionary *options = [strongSelf pickerOptions];
		double aspect = godot_double_value(options[@"aspect"], 0.0);
		if (aspect > 0) {
			cropper.cropView.aspectRatio = CGSizeMake((CGFloat)aspect, 1.0);
			cropper.cropView.aspectRatioLockEnabled = YES;
		}
		cropper.modalPresentationStyle = UIModalPresentationFormSheet;
		if (cropper.popoverPresentationController) {
			cropper.popoverPresentationController.sourceView = host.view;
		}
		[host presentViewController:cropper animated:YES completion:nil];
	}];
}

- (void)cropViewController:(TOCropViewController *)cropViewController didCropToImage:(UIImage *)image withRect:(CGRect)cropRect angle:(NSInteger)angle {
	NSDictionary *result = [self resultForImage:image];
	[cropViewController dismissViewControllerAnimated:YES completion:^{
		godot_send_picker_result(result);
	}];
}

- (void)cropViewController:(TOCropViewController *)cropViewController didFinishCancelled:(BOOL)cancelled {
	[cropViewController dismissViewControllerAnimated:YES completion:^{
		godot_send_picker_result(godot_picker_error(@"Image cropping cancelled", YES));
	}];
}

- (NSDictionary *)resultForImage:(UIImage *)image {
	if (!image) {
		return godot_picker_error(@"Invalid cropped image", NO);
	}

	NSDictionary *options = [self pickerOptions];
	double maxSizeValue = godot_double_value(options[@"max_size"], 2048.0);
	CGFloat maxSize = maxSizeValue > 0 ? (CGFloat)maxSizeValue : 2048.0;
	NSString *format = [godot_string_value(options[@"format"], @"jpg") isEqualToString:@"png"] ? @"png" : @"jpg";
	double qualityValue = godot_double_value(options[@"quality"], 90.0);
	CGFloat quality = qualityValue > 0 ? (CGFloat)(qualityValue / 100.0) : 0.9;

	UIImage *outputImage = image;
	CGFloat maxDimension = MAX(image.size.width, image.size.height);
	if (maxDimension > maxSize) {
		CGFloat scale = maxSize / maxDimension;
		CGSize targetSize = CGSizeMake(MAX(1.0, floor(image.size.width * scale)), MAX(1.0, floor(image.size.height * scale)));
		UIGraphicsImageRendererFormat *rendererFormat = [UIGraphicsImageRendererFormat defaultFormat];
		rendererFormat.scale = 1.0;
		UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:targetSize format:rendererFormat];
		UIImage *sourceImage = image;
		outputImage = [renderer imageWithActions:^(UIGraphicsImageRendererContext *_Nonnull context) {
			[sourceImage drawInRect:CGRectMake(0, 0, targetSize.width, targetSize.height)];
		}];
	}

	NSData *outputData = [format isEqualToString:@"png"] ? UIImagePNGRepresentation(outputImage) : UIImageJPEGRepresentation(outputImage, quality);
	NSString *fileId = [[NSUUID UUID] UUIDString].lowercaseString;
	NSString *path = [[_tempDir stringByAppendingPathComponent:fileId] stringByAppendingPathExtension:format];

	if (!outputData || ![outputData writeToFile:path atomically:YES]) {
		return godot_picker_error(@"Cannot write cropped image", NO);
	}

	return @{
		@"ok" : @YES,
		@"cancelled" : @NO,
		@"file_id" : fileId,
		@"path" : path,
		@"mime" : [format isEqualToString:@"png"] ? @"image/png" : @"image/jpeg",
		@"width" : @(outputImage.size.width),
		@"height" : @(outputImage.size.height),
		@"bytes" : @(outputData.length),
		@"temporary" : @YES,
	};
}

- (NSDictionary *)pickerOptions {
	return _pickerOptions ?: @{};
}

@end
