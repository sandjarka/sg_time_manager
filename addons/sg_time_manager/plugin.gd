@tool
extends EditorPlugin

#region Constants
const AUTOLOAD_NAME: String = "TimeManager"
const AUTOLOAD_KEY: String = "autoload/TimeManager"
const AUTOLOAD_PATH: String = "res://addons/sg_time_manager/core/time_manager.gd"
const OWNERSHIP_KEY: String = "time_manager/plugin/owned_autoload_entry"
#endregion

#region Lifecycle
func _enable_plugin() -> void:
	if ProjectSettings.has_setting(AUTOLOAD_KEY):
		if not _is_clock_singleton(ProjectSettings.get_setting(AUTOLOAD_KEY)):
			push_error("Time Manager: the TimeManager Autoload name is already in use.")
		return

	add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)
	var registered: Variant = ProjectSettings.get_setting(AUTOLOAD_KEY, null)
	if not _is_clock_singleton(registered):
		_clear_ownership()
		push_error("Time Manager: could not register the TimeManager Autoload.")
		return

	ProjectSettings.set_setting(OWNERSHIP_KEY, registered)
	var save_error: Error = ProjectSettings.save()
	if save_error != OK:
		if ProjectSettings.get_setting(AUTOLOAD_KEY, null) == registered:
			remove_autoload_singleton(AUTOLOAD_NAME)
		_clear_ownership()
		push_error("Time Manager: could not persist Autoload ownership (%s)." % error_string(save_error))


func _disable_plugin() -> void:
	if not ProjectSettings.has_setting(OWNERSHIP_KEY):
		return

	var current: Variant = ProjectSettings.get_setting(AUTOLOAD_KEY, null)
	var owned: Variant = ProjectSettings.get_setting(OWNERSHIP_KEY)
	if _matches_owned_entry(current, owned):
		remove_autoload_singleton(AUTOLOAD_NAME)
		if ProjectSettings.get_setting(AUTOLOAD_KEY, null) == current:
			push_error("Time Manager: could not remove the owned Autoload.")
			return
	_clear_ownership()
#endregion

#region Ownership
func _matches_owned_entry(current: Variant, owned: Variant) -> bool:
	if not _is_clock_singleton(current) or not _is_clock_singleton(owned):
		return false
	var current_entry: String = current
	var owned_entry: String = owned
	return current_entry == owned_entry or current_entry.begins_with("*uid://") \
		or owned_entry.begins_with("*uid://")


func _is_clock_singleton(raw_entry: Variant) -> bool:
	if not raw_entry is String:
		return false
	var entry: String = raw_entry
	if not entry.begins_with("*"):
		return false

	var path: String = entry.substr(1)
	if path.begins_with("uid://"):
		var id: int = ResourceUID.text_to_id(path)
		if id == ResourceUID.INVALID_ID or not ResourceUID.has_id(id):
			return false
		path = ResourceUID.get_id_path(id)
	return path.begins_with("res://") and path.simplify_path() == AUTOLOAD_PATH


func _clear_ownership() -> void:
	if not ProjectSettings.has_setting(OWNERSHIP_KEY):
		return
	ProjectSettings.clear(OWNERSHIP_KEY)
	var save_error: Error = ProjectSettings.save()
	if save_error != OK:
		push_error("Time Manager: could not persist Autoload cleanup (%s)." % error_string(save_error))
#endregion
