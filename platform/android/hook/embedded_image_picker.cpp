#include "embedded_image_picker.h"

#include "core/config/engine.h"
#include "core/io/dir_access.h"
#include "core/object/class_db.h"
#include "core/io/json.h"
#include "core/os/memory.h"

EmbeddedImagePicker *EmbeddedImagePicker::singleton = nullptr;
GODOT_IMAGE_PICK_REQUEST EmbeddedImagePicker::request_callback = nullptr;
String EmbeddedImagePicker::temp_dir;

void EmbeddedImagePicker::initialize() {
	if (singleton) {
		return;
	}
	ClassDB::register_class<EmbeddedImagePicker>();
	singleton = memnew(EmbeddedImagePicker);
	Engine::get_singleton()->add_singleton(Engine::Singleton("NativeImagePickerBridge", singleton));
}

void EmbeddedImagePicker::shutdown() {
	if (!singleton) {
		return;
	}
	Engine::get_singleton()->remove_singleton("NativeImagePickerBridge");
	memdelete(singleton);
	singleton = nullptr;
	request_callback = nullptr;
	temp_dir = String();
}

EmbeddedImagePicker::EmbeddedImagePicker() {
}

EmbeddedImagePicker::~EmbeddedImagePicker() {
	MutexLock lock(mutex);
	file_paths.clear();
}

void EmbeddedImagePicker::_bind_methods() {
	ClassDB::bind_method(D_METHOD("request_pick", "options_json"), &EmbeddedImagePicker::request_pick, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("release_image", "file_id"), &EmbeddedImagePicker::release_image);
	ClassDB::bind_method(D_METHOD("cleanup_temp"), &EmbeddedImagePicker::cleanup_temp);
	ADD_SIGNAL(MethodInfo("image_picked", PropertyInfo(Variant::STRING, "result_json")));
}

void EmbeddedImagePicker::set_request_callback(GODOT_IMAGE_PICK_REQUEST p_callback) {
	request_callback = p_callback;
}

void EmbeddedImagePicker::set_temp_dir(const String &p_dir) {
	temp_dir = p_dir;
}

void EmbeddedImagePicker::request_pick(const String &p_options_json) {
	String options = p_options_json.is_empty() ? String("{}") : p_options_json;
	if (request_callback) {
		request_callback(options.utf8().get_data());
		return;
	}

	Dictionary result;
	result["ok"] = false;
	result["error"] = "No native image picker callback registered";
	receive_result(JSON::stringify(result));
}

void EmbeddedImagePicker::release_image(const String &p_file_id) {
	if (p_file_id.is_empty() || p_file_id.find("/") != -1 || p_file_id.find("\\") != -1) {
		return;
	}

	String path;
	{
		MutexLock lock(mutex);
		HashMap<String, String>::Iterator it = file_paths.find(p_file_id);
		if (it == file_paths.end()) {
			return;
		}
		path = it->value;
		file_paths.remove(it);
	}

	if (!path.is_empty()) {
		DirAccess::remove_absolute(path);
	}
}

void EmbeddedImagePicker::cleanup_temp() {
	if (temp_dir.is_empty() || !temp_dir.ends_with("GodotImagePicker")) {
		return;
	}
	Ref<DirAccess> dir = DirAccess::open(temp_dir);
	if (dir.is_null()) {
		return;
	}

	dir->list_dir_begin();
	String name = dir->get_next();
	while (!name.is_empty()) {
		if (!dir->current_is_dir() && name != "." && name != "..") {
			dir->remove(name);
		}
		name = dir->get_next();
	}
	dir->list_dir_end();

	MutexLock lock(mutex);
	file_paths.clear();
}

void EmbeddedImagePicker::receive_result(const String &p_result_json) {
	Variant parsed = JSON::parse_string(p_result_json);
	if (parsed.get_type() == Variant::DICTIONARY) {
		Dictionary result = parsed;
		if (result.get("ok", false) && result.has("file_id") && result.has("path")) {
			String file_id = result["file_id"];
			String path = result["path"];
			if (!file_id.is_empty() && !path.is_empty()) {
				MutexLock lock(mutex);
				file_paths[file_id] = path;
			}
		}
	}

	call_deferred("emit_signal", "image_picked", p_result_json);
}
