extends Node

signal image_ready(result: Dictionary)

var _bridge: Object = null

func _ready() -> void:
	_bridge = Engine.get_singleton("NativeImagePickerBridge")
	if _bridge == null:
		push_warning("NativeImagePicker singleton is not available on this platform.")
		return
	_bridge.connect("image_picked", Callable(self, "_on_image_picked"))

func pick_image(options: Dictionary = {}) -> void:
	var request := options.duplicate()
	request["crop"] = false
	_request(request)

func pick_and_crop(options: Dictionary = {}) -> void:
	var request := options.duplicate()
	request["crop"] = true
	_request(request)

func release_image(file_id: String) -> void:
	if _bridge != null and not file_id.is_empty():
		_bridge.release_image(file_id)

func cleanup_temp() -> void:
	if _bridge != null:
		_bridge.cleanup_temp()

func _request(options: Dictionary) -> void:
	if _bridge == null:
		image_ready.emit({
			"ok": false,
			"error": "NativeImagePicker singleton is not available",
		})
		return
	_bridge.request_pick(JSON.stringify(options))

func _on_image_picked(result_json: String) -> void:
	var parsed: Variant = JSON.parse_string(result_json)
	if typeof(parsed) != TYPE_DICTIONARY:
		image_ready.emit({
			"ok": false,
			"error": "Invalid image picker result",
		})
		return
	image_ready.emit(parsed)
