#import "GodotImagePicker.h"

#import "embedded_export.h"

#import <ImageIO/ImageIO.h>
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

/// Hard ceiling for both the crop view input and the exported image. A 12MP
/// photo decodes to ~48MB and the crop view holds several copies; the game only
/// needs a board-sized hint grid, so never honour an unbounded max_size.
static CGFloat godot_picker_pixel_limit(NSDictionary *options) {
	double requested = godot_double_value(options[@"max_size"], 2048.0);
	CGFloat limit = requested > 0 ? (CGFloat)requested : 2048.0;
	return MIN(MAX(limit, 512.0), 2048.0);
}

/// Decode a downscaled image straight from the file with ImageIO. The full
/// resolution bitmap is never created, and EXIF orientation is applied.
static UIImage *godot_load_scaled_image(NSURL *url, CGFloat maxPixels) {
	CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
	if (!source) {
		return nil;
	}
	NSDictionary *options = @{
		(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
		(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize : @(maxPixels),
		(__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform : @YES,
		(__bridge NSString *)kCGImageSourceShouldCacheImmediately : @YES,
	};
	CGImageRef thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
	CFRelease(source);
	if (!thumbnail) {
		return nil;
	}
	UIImage *image = [UIImage imageWithCGImage:thumbnail];
	CGImageRelease(thumbnail);
	return image;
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
	NSFileManager *fileManager = [NSFileManager defaultManager];
	[fileManager createDirectoryAtPath:tempDir
	          withIntermediateDirectories:YES
	                           attributes:nil
	                                error:nil];
	// Previous launches may have left cropped images behind (the OS purges tmp
	// lazily). Only image files in our own directory are removed.
	for (NSString *name in [fileManager contentsOfDirectoryAtPath:tempDir error:nil] ?: @[]) {
		NSString *extension = name.pathExtension.lowercaseString;
		if ([extension isEqualToString:@"jpg"] || [extension isEqualToString:@"jpeg"] || [extension isEqualToString:@"png"]) {
			[fileManager removeItemAtPath:[tempDir stringByAppendingPathComponent:name] error:nil];
		}
	}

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
		@autoreleasepool {
			CGFloat maxPixels = godot_picker_pixel_limit([strongSelf pickerOptions]);
			if (!loadError && url) {
				image = godot_load_scaled_image(url, maxPixels);
				if (!image) {
					loadError = [NSError errorWithDomain:@"GodotImagePicker" code:2 userInfo:@{NSLocalizedDescriptionKey : @"Cannot decode picked image"}];
				}
			}
			if (!loadError && !image) {
				loadError = [NSError errorWithDomain:@"GodotImagePicker" code:3 userInfo:@{NSLocalizedDescriptionKey : @"Cannot load picked image"}];
			}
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
	__weak GodotImagePicker *weakSelf = self;
	// Encode only after the crop UI is gone: otherwise the source image, the
	// cropped image, the downscaled output and the encoded NSData all coexist
	// while the cropper (and its GPU backing stores) is still alive.
	[cropViewController dismissViewControllerAnimated:YES completion:^{
		GodotImagePicker *strongSelf = weakSelf;
		NSDictionary *result = nil;
		@autoreleasepool {
			result = strongSelf ? [strongSelf resultForImage:image]
			                    : godot_picker_error(@"Image picker was released", NO);
		}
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
	CGFloat maxSize = godot_picker_pixel_limit(options);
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

	if (!outputData || ![outputData writeToFile:path atomically:NO]) {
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
