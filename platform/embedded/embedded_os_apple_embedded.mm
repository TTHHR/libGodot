#include "embedded_os.h"

#ifdef APPLE_EMBEDDED_ENABLED

#import <Foundation/Foundation.h>

static String GodotIOSPathFromSearchPath(NSSearchPathDirectory p_directory) {
	String ret;
	NSArray *paths = NSSearchPathForDirectoriesInDomains(p_directory, NSUserDomainMask, YES);
	if (paths && [paths count] >= 1) {
		ret.append_utf8([[paths firstObject] UTF8String]);
	}
	return ret;
}

String EmbeddedOS::get_data_path() const {
	// App Bundle 是只读的，用户数据写到 Documents。
	return GodotIOSPathFromSearchPath(NSDocumentDirectory);
}

String EmbeddedOS::get_config_path() const {
	return GodotIOSPathFromSearchPath(NSDocumentDirectory);
}

String EmbeddedOS::get_cache_path() const {
	return GodotIOSPathFromSearchPath(NSCachesDirectory);
}

String EmbeddedOS::get_temp_path() const {
	static String ret;
	if (ret.is_empty()) {
		ret = String::utf8([NSTemporaryDirectory() UTF8String]);
	}
	return ret;
}

#endif
