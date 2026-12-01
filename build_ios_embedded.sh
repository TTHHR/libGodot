#!/usr/bin/env bash

# 构建可被 iOS 宿主直接链接的 embedded 静态库（C ABI 在 libgodot 内）。
# 宿主代码在 libTest/ios，不使用 platform=ios 自带的 Godot SwiftUI 入口。
scons platform=embedded arch=arm64 ios=yes shared=yes dev_build=yes target=template_debug tools=no \
    vulkan=no x11=no fontconfig=no use_sowrap=no sdl=no alsa=no pulseaudio=no dbus=no udev=no \
    speechd=no wayland=no execinfo=no builtin_pcre2_with_jit=no lto=none disable_path_overrides=no \
    module_websocket_enabled=no module_upnp_enabled=no module_webrtc_enabled=no module_openxr_enabled=no \
    -j12
