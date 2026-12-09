#import <PhotosUI/PhotosUI.h>
#import <UIKit/UIKit.h>

@protocol TOCropViewControllerDelegate;

@interface GodotImagePicker : NSObject <PHPickerViewControllerDelegate, TOCropViewControllerDelegate>

+ (void)installWithViewController:(UIViewController *)viewController;
+ (GodotImagePicker *)shared;

- (void)presentWithOptions:(NSString *)optionsJson;

@end
