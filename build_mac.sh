export ANDROID_HOME="/home/harry/android-toolchain-darwin/android/"
export ANDROID_NDK_ROOT="/home/harry/android-toolchain-darwin/android/ndk/25.1.8937393/"
#build for linux release
#scons platform=linuxbsd dev_build=no target=template_release tools=no use_lto=yes disable_path_overrides=no module_websocket_enable=no module_upnp_enable=no module_webrtc_enable=no module_openxr_enabled=no -j12
#build for android release
#scons platform=android dev_build=no target=template_release tools=no use_lto=yes disable_path_overrides=no  module_websocket_enable=no module_upnp_enable=no module_webrtc_enable=no module_openxr_enabled=no -j12
#build for embedded dev
#scons platform=embedded arch=arm64 shared=yes dev_build=yes target=template_debug tools=no disable_path_overrides=no use_lto=yes module_websocket_enable=no module_upnp_enable=no module_webrtc_enable=no module_openxr_enabled=no -j12
#build for embedded dev aarch64
#scons platform=embedded arch=arm64 CC=aarch64-linux-gnu-gcc CXX=aarch64-linux-gnu-g++ shared=yes disable_path_overrides=no dev_build=no target=template_debug tools=no use_lto=yes module_websocket_enable=no module_upnp_enable=no module_webrtc_enable=no module_openxr_enabled=no -j12
#build for embedded dev arm64
#scons platform=embedded arch=arm64 shared=yes dev_build=yes target=template_debug tools=no disable_path_overrides=no use_lto=yes module_websocket_enable=no module_upnp_enable=no module_webrtc_enable=no module_openxr_enabled=no -j12
scons platform=macos arch=arm64 shared=no dev_build=no target=editor tools=yes disable_path_overrides=no use_lto=yes module_websocket_enable=no module_upnp_enable=no module_webrtc_enable=no module_openxr_enabled=no -j12
