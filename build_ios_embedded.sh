#!/usr/bin/env bash
set -e

# 自定义 AES 密钥（64 位十六进制字符，编译进模板用于脚本加密导出）
# 优先级：环境变量 SCRIPT_AES256_ENCRYPTION_KEY > 密钥文件 script_encryption_key.txt > 自动生成
KEY_FILE="$(dirname "$0")/script_encryption_key.txt"

if [ -z "$SCRIPT_AES256_ENCRYPTION_KEY" ]; then
    if [ ! -f "$KEY_FILE" ]; then
        openssl rand -hex 32 > "$KEY_FILE"
        echo "*** 已生成新的 AES-256 脚本加密密钥: $KEY_FILE"
        echo "*** 导出加密项目时必须使用相同密钥编译的模板"
    fi
    SCRIPT_AES256_ENCRYPTION_KEY="$(tr -d '[:space:]' < "$KEY_FILE")"
fi

if ! echo "$SCRIPT_AES256_ENCRYPTION_KEY" | grep -qE '^[0-9a-fA-F]{64}$'; then
    echo "错误: AES 密钥必须是 64 位十六进制字符 (当前: $SCRIPT_AES256_ENCRYPTION_KEY)" >&2
    exit 1
fi

export SCRIPT_AES256_ENCRYPTION_KEY

scons platform=embedded arch=arm64 ios=yes shared=yes dev_build=no target=template_release tools=no \
    vulkan=no x11=no fontconfig=no use_sowrap=no sdl=no alsa=no pulseaudio=no dbus=no udev=no \
    speechd=no wayland=no execinfo=no builtin_pcre2_with_jit=no lto=none disable_path_overrides=no \
    module_websocket_enabled=no module_upnp_enabled=no module_webrtc_enabled=no module_openxr_enabled=no \
    -j12
