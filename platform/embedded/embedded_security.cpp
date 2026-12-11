#include "embedded_security.h"

#include "core/config/engine.h"
#include "scene/main/scene_tree.h"
#include "scene/main/viewport.h"
#include "scene/main/window.h"
#include "servers/audio/audio_server.h"

#include <atomic>
#include <chrono>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>

#include <dlfcn.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <mach-o/dyld.h>
#include <sys/proc.h>
#include <sys/sysctl.h>
#endif

// 默认检测间隔（秒）：每个间隔只跑一个检测点。
static constexpr double DEFAULT_CHECK_INTERVAL = 1.0;
// touch 坐标随机偏移的最大幅度（像素）。
static constexpr float TOUCH_JITTER = 22.0f;

// 调试用：定义后命中检测点会打印到 stderr。正式包不要开，否则等于告诉对方"被发现了"。
// #define EMBEDDED_SECURITY_DEBUG

namespace {

using Clock = std::chrono::steady_clock;

std::atomic<double> check_interval{ DEFAULT_CHECK_INTERVAL };
std::atomic<uint32_t> detected_flags{ 0 };
std::atomic<int> next_point{ 0 };
bool ticking_started = false;
Clock::time_point last_check;

constexpr size_t DETAIL_SIZE = 256;

enum SabotageEffect {
	SABOTAGE_NONE = 0,
	SABOTAGE_TIME_SCALE, // 世界时间加减速
	SABOTAGE_PHYSICS, // 物理步进参数
	SABOTAGE_RENDER, // 画质
	SABOTAGE_AUDIO, // 音频音调
	SABOTAGE_INPUT, // touch 坐标
	SABOTAGE_MAX
};

struct SavedState {
	bool valid = false;
	double time_scale = 1.0;
	int physics_ticks = 60;
	int max_physics_steps = 8;
	double physics_jitter = 0.5;
	Viewport::MSAA msaa = Viewport::MSAA_DISABLED;
	Viewport::ScreenSpaceAA screen_space_aa = Viewport::SCREEN_SPACE_AA_DISABLED;
	float scaling_3d = 1.0f;
	float audio_speed = 1.0f;
};

SavedState saved;
SabotageEffect current_effect = SABOTAGE_NONE;
SabotageEffect last_effect = SABOTAGE_NONE;
Clock::time_point effect_expire;
Clock::time_point next_effect_time;
std::atomic<bool> input_sabotage{ false };

std::mt19937 &rng() {
	static std::mt19937 gen([] {
		std::random_device rd;
		const uint32_t t = (uint32_t)Clock::now().time_since_epoch().count();
		std::seed_seq seq{ rd(), rd(), rd(), rd(), t };
		return std::mt19937(seq);
	}());
	return gen;
}

float randf_range(float p_from, float p_to) {
	std::uniform_real_distribution<float> dist(p_from, p_to);
	return dist(rng());
}

int randi_range(int p_from, int p_to) {
	std::uniform_int_distribution<int> dist(p_from, p_to);
	return dist(rng());
}

bool chance(float p_probability) {
	return randf_range(0.0f, 1.0f) < p_probability;
}

bool icontains(const char *p_haystack, const char *p_needle) {
	if (!p_haystack || !p_needle) {
		return false;
	}
	for (const char *h = p_haystack; *h; h++) {
		const char *a = h;
		const char *b = p_needle;
		while (*a && *b && std::tolower((unsigned char)*a) == std::tolower((unsigned char)*b)) {
			a++;
			b++;
		}
		if (!*b) {
			return true;
		}
	}
	return false;
}

const char *ROOT_PATHS[] = {
	// iOS 越狱
	"/Applications/Cydia.app",
	"/Applications/Sileo.app",
	"/Applications/Zebra.app",
	"/Library/MobileSubstrate/MobileSubstrate.dylib",
	"/usr/libexec/cydia",
	"/usr/sbin/sshd",
	"/etc/apt",
	"/private/var/lib/apt",
	"/private/var/lib/cydia",
	"/private/var/stash",
	"/bin/bash",
	// Android / Linux root
	"/system/app/Superuser.apk",
	"/system/app/SuperSU.apk",
	"/data/adb/magisk",
	"/sbin/.magisk",
	"/cache/.disable_magisk",
	nullptr
};

const char *ROOT_EXECUTABLES[] = {
	"/system/bin/su",
	"/system/xbin/su",
	"/system/bin/failsafe/su",
	"/system/sd/xbin/su",
	"/sbin/su",
	"/su/bin/su",
	"/data/local/xbin/su",
	"/data/local/bin/su",
	"/system/bin/magisk",
	nullptr
};

const char *INJECT_ENV_VARS[] = {
	"DYLD_INSERT_LIBRARIES",
	"LD_PRELOAD",
	nullptr
};

const char *HOOK_IMAGE_KEYWORDS[] = {
	"frida",
	"gadget",
	"substrate",
	"substitute",
	"cycript",
	"xposed",
	"lsplant",
	"sandhook",
	"sslkillswitch",
	nullptr
};

const char *HOOK_SYMBOLS[] = {
	"MSHookFunction",
	"MSHookMessageEx",
	"MSHookMemory",
	"frida_agent_main",
	"DobbyHook",
	nullptr
};

bool check_root_paths(char *r_detail, size_t p_size) {
	for (int i = 0; ROOT_PATHS[i]; i++) {
		if (access(ROOT_PATHS[i], F_OK) == 0) {
			snprintf(r_detail, p_size, "path exists: %s", ROOT_PATHS[i]);
			return true;
		}
	}
	return false;
}

bool check_root_executables(char *r_detail, size_t p_size) {
	for (int i = 0; ROOT_EXECUTABLES[i]; i++) {
		if (access(ROOT_EXECUTABLES[i], X_OK) == 0) {
			snprintf(r_detail, p_size, "executable: %s", ROOT_EXECUTABLES[i]);
			return true;
		}
	}
	return false;
}

bool check_env_injection(char *r_detail, size_t p_size) {
	for (int i = 0; INJECT_ENV_VARS[i]; i++) {
		const char *value = getenv(INJECT_ENV_VARS[i]);
		if (value && *value) {
			snprintf(r_detail, p_size, "env %s=%s", INJECT_ENV_VARS[i], value);
			return true;
		}
	}
	return false;
}

bool check_loaded_images(char *r_detail, size_t p_size) {
#if defined(__APPLE__)
	const uint32_t count = _dyld_image_count();
	for (uint32_t i = 0; i < count; i++) {
		const char *name = _dyld_get_image_name(i);
		if (!name) {
			continue;
		}
		for (int k = 0; HOOK_IMAGE_KEYWORDS[k]; k++) {
			if (icontains(name, HOOK_IMAGE_KEYWORDS[k])) {
				snprintf(r_detail, p_size, "loaded image: %s", name);
				return true;
			}
		}
	}
	return false;
#else
	FILE *maps = fopen("/proc/self/maps", "r");
	if (!maps) {
		return false;
	}
	char line[512];
	bool hit = false;
	while (!hit && fgets(line, sizeof(line), maps)) {
		for (int k = 0; HOOK_IMAGE_KEYWORDS[k]; k++) {
			if (icontains(line, HOOK_IMAGE_KEYWORDS[k])) {
				line[strcspn(line, "\r\n")] = '\0';
				snprintf(r_detail, p_size, "mapped: %s", line);
				hit = true;
				break;
			}
		}
	}
	fclose(maps);
	return hit;
#endif
}

bool check_hook_symbols(char *r_detail, size_t p_size) {
	for (int i = 0; HOOK_SYMBOLS[i]; i++) {
		if (dlsym(RTLD_DEFAULT, HOOK_SYMBOLS[i])) {
			snprintf(r_detail, p_size, "symbol: %s", HOOK_SYMBOLS[i]);
			return true;
		}
	}
	return false;
}

bool check_debugger(char *r_detail, size_t p_size) {
#if defined(__APPLE__)
	struct kinfo_proc info;
	size_t size = sizeof(info);
	int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
	if (sysctl(mib, 4, &info, &size, nullptr, 0) != 0 || size == 0) {
		return false;
	}
	if (info.kp_proc.p_flag & P_TRACED) {
		snprintf(r_detail, p_size, "process is traced");
		return true;
	}
	return false;
#else
	FILE *status = fopen("/proc/self/status", "r");
	if (!status) {
		return false;
	}
	char line[256];
	bool hit = false;
	while (fgets(line, sizeof(line), status)) {
		if (strncmp(line, "TracerPid:", 10) == 0) {
			const long tracer = strtol(line + 10, nullptr, 10);
			if (tracer != 0) {
				snprintf(r_detail, p_size, "TracerPid: %ld", tracer);
				hit = true;
			}
			break;
		}
	}
	fclose(status);
	return hit;
#endif
}

void run_detection(const Clock::time_point &p_now) {
	const double interval = check_interval.load();
	if (interval <= 0.0) {
		return;
	}
	if (!ticking_started) {
		ticking_started = true;
		last_check = p_now;
		return;
	}
	if (std::chrono::duration<double>(p_now - last_check).count() < interval) {
		return;
	}
	last_check = p_now;

	// 每次只跑一个检测点，轮转执行。
	const int point = next_point.load();
	next_point.store((point + 1) % EmbeddedSecurity::POINT_MAX);

	char detail[DETAIL_SIZE] = { 0 };
	bool hit = false;
	switch (point) {
		case EmbeddedSecurity::POINT_ROOT_PATHS:
			hit = check_root_paths(detail, DETAIL_SIZE);
			break;
		case EmbeddedSecurity::POINT_ROOT_EXECUTABLES:
			hit = check_root_executables(detail, DETAIL_SIZE);
			break;
		case EmbeddedSecurity::POINT_ENV_INJECTION:
			hit = check_env_injection(detail, DETAIL_SIZE);
			break;
		case EmbeddedSecurity::POINT_LOADED_IMAGES:
			hit = check_loaded_images(detail, DETAIL_SIZE);
			break;
		case EmbeddedSecurity::POINT_HOOK_SYMBOLS:
			hit = check_hook_symbols(detail, DETAIL_SIZE);
			break;
		case EmbeddedSecurity::POINT_DEBUGGER:
			hit = check_debugger(detail, DETAIL_SIZE);
			break;
		default:
			break;
	}

	if (hit) {
		detected_flags.fetch_or(1u << point);
#ifdef EMBEDDED_SECURITY_DEBUG
		fprintf(stderr, "[security] detection point %d hit: %s\n", point, detail);
#endif
	}
}

Viewport *get_main_viewport() {
	SceneTree *tree = SceneTree::get_singleton();
	if (!tree) {
		return nullptr;
	}
	return tree->get_root().ptr();
}

void capture_saved() {
	saved.valid = true;

	Engine *engine = Engine::get_singleton();
	if (engine) {
		saved.time_scale = engine->get_time_scale();
		saved.physics_ticks = engine->get_physics_ticks_per_second();
		saved.max_physics_steps = engine->get_max_physics_steps_per_frame();
		saved.physics_jitter = engine->get_physics_jitter_fix();
	}

	Viewport *viewport = get_main_viewport();
	if (viewport) {
		saved.msaa = viewport->get_msaa_3d();
		saved.screen_space_aa = viewport->get_screen_space_aa();
		saved.scaling_3d = viewport->get_scaling_3d_scale();
	}

	AudioServer *audio = AudioServer::get_singleton();
	if (audio) {
		saved.audio_speed = audio->get_playback_speed_scale();
	}
}

void revert_effect() {
	input_sabotage.store(false);

	if (current_effect == SABOTAGE_NONE) {
		return;
	}

	if (saved.valid) {
		Engine *engine = Engine::get_singleton();
		if (engine) {
			engine->set_time_scale(saved.time_scale);
			engine->set_physics_ticks_per_second(saved.physics_ticks);
			engine->set_max_physics_steps_per_frame(saved.max_physics_steps);
			engine->set_physics_jitter_fix(saved.physics_jitter);
		}

		Viewport *viewport = get_main_viewport();
		if (viewport) {
			viewport->set_msaa_3d(saved.msaa);
			viewport->set_screen_space_aa(saved.screen_space_aa);
			viewport->set_scaling_3d_scale(saved.scaling_3d);
		}

		AudioServer *audio = AudioServer::get_singleton();
		if (audio) {
			audio->set_playback_speed_scale(saved.audio_speed);
		}
	}

	saved.valid = false;
	current_effect = SABOTAGE_NONE;
}

void apply_effect(SabotageEffect p_effect) {
	revert_effect();
	capture_saved();
	current_effect = p_effect;

	switch (p_effect) {
		case SABOTAGE_TIME_SCALE: {
			Engine *engine = Engine::get_singleton();
			if (engine) {
				// 多数时候变慢，偶尔变快。
				engine->set_time_scale(chance(0.65f) ? randf_range(0.55f, 0.85f) : randf_range(1.2f, 1.6f));
			}
		} break;

		case SABOTAGE_PHYSICS: {
			Engine *engine = Engine::get_singleton();
			if (engine) {
				const int ticks = saved.physics_ticks;
				const int new_ticks = chance(0.6f) ? MAX(15, ticks / 2) : MIN(240, ticks * 2);
				engine->set_physics_ticks_per_second(new_ticks);
				engine->set_max_physics_steps_per_frame(randi_range(1, 3));
				engine->set_physics_jitter_fix(0.0);
			}
		} break;

		case SABOTAGE_RENDER: {
			Viewport *viewport = get_main_viewport();
			if (viewport) {
				viewport->set_msaa_3d(Viewport::MSAA_DISABLED);
				viewport->set_screen_space_aa(Viewport::SCREEN_SPACE_AA_DISABLED);
				viewport->set_scaling_3d_scale(randf_range(0.5f, 0.75f));
			}
		} break;

		case SABOTAGE_AUDIO: {
			AudioServer *audio = AudioServer::get_singleton();
			if (audio) {
				audio->set_playback_speed_scale(chance(0.5f) ? randf_range(0.75f, 0.9f) : randf_range(1.1f, 1.3f));
			}
		} break;

		case SABOTAGE_INPUT: {
			input_sabotage.store(true);
		} break;

		default:
			break;
	}
}

void run_sabotage(const Clock::time_point &p_now) {
	if (current_effect != SABOTAGE_NONE) {
		if (p_now < effect_expire) {
			return;
		}
		// 效果到期：恢复原值，间歇几秒再换下一个效果。
		revert_effect();
		next_effect_time = p_now + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<float>(randf_range(2.0f, 6.0f)));
		return;
	}

	if (p_now < next_effect_time) {
		return;
	}

	SabotageEffect effect = (SabotageEffect)randi_range(1, SABOTAGE_MAX - 1);
	if (effect == last_effect) {
		effect = (SabotageEffect)((effect % (SABOTAGE_MAX - 1)) + 1);
	}
	last_effect = effect;

	apply_effect(effect);
	effect_expire = p_now + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<float>(randf_range(5.0f, 15.0f)));
}

} // namespace

void EmbeddedSecurity::set_interval(double p_seconds) {
	check_interval.store(p_seconds);
}

double EmbeddedSecurity::get_interval() {
	return check_interval.load();
}

void EmbeddedSecurity::tick() {
	const Clock::time_point now = Clock::now();
	run_detection(now);
	if (detected_flags.load() != 0) {
		run_sabotage(now);
	}
}

void EmbeddedSecurity::tamper_touch(float &x, float &y) {
	if (!input_sabotage.load(std::memory_order_relaxed)) {
		return;
	}
	x += randf_range(-TOUCH_JITTER, TOUCH_JITTER);
	y += randf_range(-TOUCH_JITTER, TOUCH_JITTER);
}

uint32_t EmbeddedSecurity::get_flags() {
	return detected_flags.load();
}

bool EmbeddedSecurity::is_tampered() {
	return detected_flags.load() != 0;
}

void EmbeddedSecurity::reset() {
	revert_effect();
	detected_flags.store(0);
	next_point.store(0);
	ticking_started = false;
}
