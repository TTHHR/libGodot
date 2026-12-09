#pragma once

#include "core/templates/hash_map.h"
#include "core/object/object.h"
#include "core/os/mutex.h"
#include "core/string/ustring.h"

#include "embedded_export.h"

class EmbeddedImagePicker : public Object {
	GDCLASS(EmbeddedImagePicker, Object)

public:
	static void initialize();
	static void shutdown();
	static EmbeddedImagePicker *get_singleton() { return singleton; }

	static void set_request_callback(GODOT_IMAGE_PICK_REQUEST p_callback);
	static void set_temp_dir(const String &p_dir);

	void request_pick(const String &p_options_json);
	void release_image(const String &p_file_id);
	void cleanup_temp();
	void receive_result(const String &p_result_json);

protected:
	static void _bind_methods();

private:
	EmbeddedImagePicker();

public:
	~EmbeddedImagePicker();

	static EmbeddedImagePicker *singleton;
	static GODOT_IMAGE_PICK_REQUEST request_callback;
	static String temp_dir;

	Mutex mutex;
	HashMap<String, String> file_paths;
};
