// embedded_security.h
#pragma once

#include <cstdint>

/// 轻量的 root / hook 检测 + 静默降级。
///
/// - tick() 由渲染线程每帧调用：按间隔（默认 1 秒，可用 set_interval() 调整，<=0 关闭）
///   只执行一个检测点，检测点轮转执行，单帧开销可以忽略。
/// - 命中后不通知宿主（没有回调、没有导出状态查询、不打日志），
///   只在本模块内部置位，随后开始随机篡改引擎行为：
///   世界时间加减速、物理步进参数、画质、音频音调、touch 坐标。
/// - 篡改效果随机轮换、中途恢复并间歇停止，避免被直接定位到检测点。
class EmbeddedSecurity {
public:
	enum DetectionPoint {
		POINT_ROOT_PATHS = 0, // 越狱 / root 特征路径
		POINT_ROOT_EXECUTABLES, // su / magisk 等可执行文件
		POINT_ENV_INJECTION, // DYLD_INSERT_LIBRARIES / LD_PRELOAD
		POINT_LOADED_IMAGES, // 已加载镜像里的 hook 框架
		POINT_HOOK_SYMBOLS, // 常见 hook 符号
		POINT_DEBUGGER, // 调试器附加
		POINT_MAX
	};

	static void set_interval(double p_seconds);
	static double get_interval();

	/// 渲染线程每帧调用一次。
	static void tick();

	/// 宿主输入路径调用：篡改生效期间给 touch 坐标加随机偏移。
	static void tamper_touch(float &x, float &y);

	/// 仅供模块内部使用，不通过 C ABI 导出。
	static uint32_t get_flags();
	static bool is_tampered();
	static void reset();
};
