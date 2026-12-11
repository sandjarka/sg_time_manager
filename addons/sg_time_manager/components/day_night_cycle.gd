@tool
class_name DayNightCycle
extends Node3D
## Optional scene-local presentation. Never writes to the global clock.

#region Signals
signal solar_elevation_changed(elevation_deg: float)
signal visual_sample_changed(instant_usec: int, snap: bool)
signal preview_sample_changed(instant_usec: int)
signal _restore_cancelled()
signal _preview_closed()
#endregion

#region Exported Properties
@export_group("Bindings")
@export var sun: DirectionalLight3D:
	set(value):
		sun = value
		_request_preview(true)
@export var moon: DirectionalLight3D:
	set(value):
		moon = value
		_request_preview(true)
@export var world_environment: WorldEnvironment:
	set(value):
		world_environment = value
		_request_preview(true)
@export var daytime_lights: Array[Light3D] = []:
	set(value):
		daytime_lights = value
		_request_preview(true)
@export var exposure_camera: Camera3D = null
@export_group("Timing")
@export_range(0.0, 5.0, 0.01) var update_interval_seconds: float = 0.1
@export_range(-1440, 1440) var offset_minutes: int = 0:
	set(value):
		offset_minutes = value
		_request_preview()
@export_group("Lighting")
@export var lighting_profile: LightingProfile = null:
	get:
		return _lighting_profile
	set(value):
		set_lighting_profile(value)
@export var sun_energy: float = 1.2
@export var moon_energy: float = 0.15
@export var sun_day_color: Color = Color(1.0, 0.95, 0.85)
@export var sun_twilight_color: Color = Color(1.0, 0.42, 0.18)
@export var moon_color: Color = Color(0.52, 0.66, 1.0)
@export var day_ambient_color: Color = Color(0.75, 0.83, 1.0)
@export var night_ambient_color: Color = Color(0.10, 0.14, 0.27)
@export var day_ambient_energy: float = 0.7
@export var night_ambient_energy: float = 0.2
@export var day_fog_color: Color = Color(0.68, 0.78, 0.92)
@export var night_fog_color: Color = Color(0.08, 0.1, 0.19)
@export var day_fog_density: float = 0.002
@export var night_fog_density: float = 0.005
@export_group("Solar orbit")
@export_range(0.0, 24.0, 0.01) var visual_sunrise_hour: float = 6.0:
	set(value):
		visual_sunrise_hour = value
		_request_preview()
@export_range(-180.0, 180.0, 0.1) var sun_orbit_yaw_deg: float = 0.0:
	set(value):
		sun_orbit_yaw_deg = value
		_request_preview()
@export_range(1.0, 90.0, 0.1) var sun_orbit_inclination_deg: float = 90.0:
	set(value):
		sun_orbit_inclination_deg = value
		_request_preview()
@export_group("Lunar orbit")
@export_range(1.0, 365.0, 0.00001) var lunar_period_days: float = 29.53059:
	set(value):
		lunar_period_days = value
		_request_preview()
@export var lunar_phase_epoch_usec: int = 0:
	set(value):
		lunar_phase_epoch_usec = value
		_request_preview()
@export_range(-180.0, 180.0, 0.1) var moon_orbit_yaw_deg: float = 0.0:
	set(value):
		moon_orbit_yaw_deg = value
		_request_preview()
@export_range(1.0, 90.0, 0.1) var moon_orbit_inclination_deg: float = 75.0:
	set(value):
		moon_orbit_inclination_deg = value
		_request_preview()
@export_group("Astronomy (optional approximation)")
@export var use_astronomical_model: bool = false:
	set(value):
		use_astronomical_model = value
		_request_preview()
@export_range(-89.9, 89.9, 0.1) var latitude_deg: float = 45.0:
	set(value):
		latitude_deg = value
		_request_preview()
@export_range(-180.0, 180.0, 0.1) var longitude_deg: float = 0.0:
	set(value):
		longitude_deg = value
		_request_preview()
@export var calendar: GameCalendar:
	set(value):
		calendar = value
		_request_preview()
@export_group("Editor preview")
@export var preview_enabled: bool = false:
	set(value):
		if preview_enabled != value:
			preview_enabled = value
			_request_preview(true)
@export_range(0.0, 24.0, 0.01) var preview_hour: float = 8.0:
	set(value):
		preview_hour = value
		_request_preview()
@export var preview_camera: Camera3D = null:
	set(value):
		preview_camera = value
		_request_preview(true)
@export var preview_geometry: Array[MeshInstance3D] = []:
	set(value):
		preview_geometry = value
		_request_preview(true)
@export var preview_lights: Array[Light3D] = []:
	set(value):
		preview_lights = value
		_request_preview(true)
#endregion

#region Constants
const Clock = preload("res://addons/sg_time_manager/core/time_manager.gd")
const _ENVIRONMENT_OWNER: StringName = &"_time_manager_environment_owner"
const _ENERGY_OWNER: StringName = &"_time_manager_light_energy_owner"
const _DIRECTION_OWNER: StringName = &"_time_manager_direction_owner"
const _EXPOSURE_OWNER: StringName = &"_time_manager_camera_attributes_owner"
const _PREVIEW_SIZE: Vector2i = Vector2i(384, 216)
const _PREVIEW_MAP_LIMIT: int = 8
#endregion

#region Private Properties
var _elevation: float = 0.0
var _daylight: float = 0.0
var _sky_blend: float = 0.0
var _presentation: Dictionary[StringName, Variant] = {}
var _lighting_profile: LightingProfile
var _last_update_usec: int = -1
var _clock: Clock
var _watched_tree: SceneTree
var _attach_generation: int = 0
var _attach_queued: bool = false
var _has_sample: bool = false
var _sampling: bool = false
var _world: WorldEnvironment
var _original_environment: Environment
var _environment: Environment
var _camera: Camera3D
var _original_attributes: CameraAttributes
var _inherited_attributes: CameraAttributes
var _practical_attributes: CameraAttributesPractical
var _energies: Dictionary[int, PackedFloat64Array] = {}
var _directions: Dictionary[int, Dictionary] = {}
var _warned: Dictionary[String, bool] = {}
var _preview_generation: int = 0
var _preview_pending: bool = false
var _preview_rebuild: bool = false
var _preview_root: Node3D
var _preview_view: SubViewport
var _preview_world: WorldEnvironment
var _preview_environment_source: Environment
var _preview_sun: DirectionalLight3D
var _preview_moon: DirectionalLight3D
var _preview_targets: Dictionary[int, Node3D] = {}
var _preview_light_energies: Dictionary[int, float] = {}
var _preview_sources: Array[Node] = []
var _preview_presentation: Dictionary[StringName, Variant] = {}
#endregion

#region Lifecycle
func _enter_tree() -> void:
	if Engine.is_editor_hint():
		_request_preview(true)
		return
	_queue_attach()


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		_preview_generation += 1
		_preview_pending = false
		_clear_preview(false)
		return
	_detach_clock()
	_stop_watching()


func _queue_attach() -> void:
	if Engine.is_editor_hint():
		return
	if not _attach_queued:
		_attach_queued = true
		_attach_clock.call_deferred(_attach_generation)


func _attach_clock(generation: int) -> void:
	if Engine.is_editor_hint() or generation != _attach_generation or not is_inside_tree() or is_queued_for_deletion():
		return
	_attach_queued = false
	if not is_instance_valid(_clock):
		var candidate: Node = get_tree().root.get_node_or_null(^"TimeManager")
		var clock: Clock = candidate as Clock
		if not is_instance_valid(clock) or not clock.is_inside_tree() or clock.is_queued_for_deletion():
			if candidate != null and clock == null:
				_warn_once("the /root/TimeManager node uses a foreign script", candidate)
			_watch_for_clock()
			return
		_clock = clock
		_clock.time_changed.connect(_on_time_changed)
		_clock.state_restore_cancelled.connect(_on_restore_cancelled)
		_clock.tree_exiting.connect(_on_clock_exiting)
		_stop_watching()
	refresh()


func _detach_clock() -> void:
	_attach_generation += 1
	_attach_queued = false
	if is_instance_valid(_clock):
		_clock.time_changed.disconnect(_on_time_changed)
		_clock.state_restore_cancelled.disconnect(_on_restore_cancelled)
		_clock.tree_exiting.disconnect(_on_clock_exiting)
	_clock = null
	_has_sample = false
	_release_exposure()
	_release_world()
	for id: int in _energies.keys():
		_release_energy(id)
	for id: int in _directions.keys():
		_release_direction(id)


func _watch_for_clock() -> void:
	if not is_instance_valid(_watched_tree):
		_watched_tree = get_tree()
		_watched_tree.node_added.connect(_on_node_added)


func _stop_watching() -> void:
	if is_instance_valid(_watched_tree):
		_watched_tree.node_added.disconnect(_on_node_added)
	_watched_tree = null


func _on_node_added(node: Node) -> void:
	if node.name == &"TimeManager" and node.get_parent() == _watched_tree.root and node is Clock:
		_queue_attach()


func _on_clock_exiting() -> void:
	_detach_clock()
	if is_inside_tree() and not is_queued_for_deletion():
		_watch_for_clock()
		_queue_attach()
#endregion

#region Public Methods
func get_solar_elevation_deg() -> float:
	return _elevation


func get_daylight() -> float:
	return _daylight


func get_sky_blend() -> float:
	return _sky_blend


## Last committed direction toward the sun.
func get_solar_direction() -> Vector3:
	return _presentation.get(&"sun_direction", Vector3.RIGHT)


## Last committed direction toward the moon.
func get_lunar_direction() -> Vector3:
	return _presentation.get(&"moon_direction", Vector3.LEFT)


## Last committed lunar phase in [0, 1). Zero is new moon, 0.5 is full moon.
func get_lunar_phase() -> float:
	return _presentation.get(&"moon_phase", 0.0)


func get_lunar_illumination() -> float:
	return _presentation.get(&"moon_illumination", 0.0)


func get_sample_instant_usec() -> int:
	return _presentation.get(&"instant_usec", 0)


## Selects a validated shared profile, or null to use the inline lighting fields.
func set_lighting_profile(profile: LightingProfile) -> Error:
	if profile == lighting_profile:
		return OK
	if _sampling or (is_instance_valid(_clock) and _clock.is_restoring_state()):
		return ERR_BUSY
	if profile != null and profile.validate() != OK:
		return ERR_INVALID_PARAMETER
	_lighting_profile = profile
	if Engine.is_editor_hint():
		_request_preview()
	else:
		refresh()
	return OK


## Reconciles bindings and reapplies a committed sample when attached.
func rebind() -> void:
	if Engine.is_editor_hint():
		_request_preview(true)
		return
	_attach_generation += 1
	_attach_queued = false
	_attach_clock(_attach_generation)


## Immediately samples current committed time and applies the scene bindings.
func refresh() -> void:
	if Engine.is_editor_hint():
		_request_preview()
		return
	_sample()


func _has_committed_sample() -> bool:
	return _has_sample and is_instance_valid(_clock) and (not _clock.is_restoring_state() or _sampling)


func _get_bound_environment(target: WorldEnvironment) -> Environment:
	if is_instance_valid(_world) and target == _world and _world.environment == _environment and _owns(_world, _ENVIRONMENT_OWNER):
		return _environment
	return null


func _sample(allow_restore: bool = false, snap: bool = true) -> void:
	if Engine.is_editor_hint() or not _valid_target(self) or _sampling or not _valid_target(_clock):
		return
	if _clock.is_restoring_state() and not allow_restore:
		return
	_sampling = true
	var instant_usec: int = _clock.get_instant_usec()
	var region_minutes: int = clampi(offset_minutes, -GameCalendar.MAX_OFFSET_MINUTES, GameCalendar.MAX_OFFSET_MINUTES)
	if region_minutes != offset_minutes:
		_warn_once("the visual offset is outside the calendar range and was clamped", self)
	var sample: Dictionary[StringName, Variant] = _calculate_sample(instant_usec, region_minutes, lighting_profile)
	if sample.get(&"invalid_profile", false):
		_warn_once("lighting inputs use fallback values for invalid fields", self)
	if sample.get(&"invalid_orbit", false):
		_warn_once("orbital inputs use fallback values for invalid fields", self)
	_elevation = sample[&"solar_elevation"]
	_daylight = sample[&"daylight"]
	_sky_blend = sample[&"sky_blend"]
	_presentation = sample
	_apply_lighting(sample)
	_last_update_usec = Time.get_ticks_usec()
	snap = snap or not _has_sample
	_has_sample = true
	solar_elevation_changed.emit(_elevation)
	visual_sample_changed.emit(instant_usec, snap)
	_sampling = false
#endregion

#region Private Methods
func _apply_lighting(sample: Dictionary[StringName, Variant]) -> void:
	_reconcile_world()
	for id: int in _energies.keys():
		var light: Light3D = instance_from_id(id) as Light3D
		if not _valid_target(light) or (light != sun and light != moon and not daytime_lights.has(light)) or not _owns(light, _ENERGY_OWNER):
			_release_energy(id)
	for id: int in _directions.keys():
		var light: DirectionalLight3D = instance_from_id(id) as DirectionalLight3D
		if not _valid_target(light) or (light != sun and light != moon) or not _owns(light, _DIRECTION_OWNER):
			_release_direction(id)

	if _valid_target(sun):
		_apply_direction(sun, sample[&"sun_direction"], sample[&"sun_color"])
		_apply_energy(sun, sample[&"sun_energy"])
	if _valid_target(moon) and moon != sun:
		_apply_direction(moon, sample[&"moon_direction"], sample[&"moon_color"])
		_apply_energy(moon, sample[&"moon_energy"])
	elif _valid_target(moon):
		_warn_once("the same light is bound to the sun and moon, so it is driven by the sun", moon)
	var seen: Dictionary[int, bool] = {}
	for light: Light3D in daytime_lights:
		if _valid_target(light) and light != sun and light != moon:
			var id: int = light.get_instance_id()
			if not seen.has(id):
				seen[id] = true
				_apply_energy(light)
	if _environment != null:
		_apply_environment_sample(_environment, sample)
	_reconcile_exposure(sample[&"manage_exposure"])
	if _practical_attributes != null:
		_practical_attributes.exposure_multiplier = sample[&"exposure_multiplier"]


func _apply_environment_sample(environment: Environment, sample: Dictionary[StringName, Variant]) -> void:
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = sample[&"ambient_color"]
	environment.ambient_light_energy = sample[&"ambient_energy"]
	environment.fog_light_color = sample[&"fog_color"]
	environment.fog_density = sample[&"fog_density"]


func _reconcile_world() -> void:
	if _valid_target(_world) and _world == world_environment and _get_bound_environment(_world) != null:
		return
	_release_world()
	if not _valid_target(world_environment) or world_environment.environment == null:
		return
	if not _claim(world_environment, _ENVIRONMENT_OWNER):
		return
	_world = world_environment
	_original_environment = _world.environment
	_environment = _original_environment.duplicate() as Environment
	_world.environment = _environment


func _release_world() -> void:
	if is_instance_valid(_world) and _owns(_world, _ENVIRONMENT_OWNER):
		if _world.environment == _environment:
			_world.environment = _original_environment
		_world.remove_meta(_ENVIRONMENT_OWNER)
	_world = null
	_original_environment = null
	_environment = null


func _reconcile_exposure(enabled: bool) -> void:
	if not enabled or not _valid_target(exposure_camera) or not _can_manage_exposure():
		_release_exposure()
		return
	var inherited: CameraAttributes = world_environment.camera_attributes if _valid_target(world_environment) else null
	if _camera == exposure_camera and _owns(_camera, _EXPOSURE_OWNER) and _camera.attributes == _practical_attributes:
		if _original_attributes != null or inherited == _inherited_attributes:
			return
	_release_exposure()

	var original: CameraAttributes = exposure_camera.attributes
	var source: CameraAttributes = original if original != null else inherited
	if source != null and not (source is CameraAttributesPractical):
		_warn_once("managed exposure requires practical camera attributes", exposure_camera)
		return
	if not _claim(exposure_camera, _EXPOSURE_OWNER):
		return
	_camera = exposure_camera
	_original_attributes = original
	_inherited_attributes = inherited if original == null else null
	_practical_attributes = source.duplicate() as CameraAttributesPractical if source != null else CameraAttributesPractical.new()
	_camera.attributes = _practical_attributes


func _release_exposure() -> void:
	if is_instance_valid(_camera) and _owns(_camera, _EXPOSURE_OWNER):
		if _camera.attributes == _practical_attributes:
			_camera.attributes = _original_attributes
		_camera.remove_meta(_EXPOSURE_OWNER)
	_camera = null
	_original_attributes = null
	_inherited_attributes = null
	_practical_attributes = null


func _can_manage_exposure() -> bool:
	var method: StringName = RenderingServer.get_current_rendering_method()
	if method != &"forward_plus" and method != &"mobile":
		_warn_once("managed exposure requires Forward+ or Mobile (current renderer: %s)" % method, exposure_camera)
		return false
	if not bool(ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units", false)):
		_warn_once("managed exposure requires the physical light units project setting", exposure_camera)
		return false
	if RenderingServer.get_rendering_device() == null:
		_warn_once("managed exposure requires an active RenderingDevice", exposure_camera)
		return false
	return true


func _apply_energy(light: Light3D, directional_gain: float = -1.0) -> void:
	var id: int = light.get_instance_id()
	if not _energies.has(id):
		if not _claim(light, _ENERGY_OWNER):
			return
		_energies[id] = PackedFloat64Array([light.light_energy, light.light_energy])
	var values: PackedFloat64Array = _energies[id]
	values[1] = directional_gain if directional_gain >= 0.0 else values[0] * _daylight
	light.light_energy = values[1]
	values[1] = light.light_energy
	_energies[id] = values


func _release_energy(id: int) -> void:
	var light: Light3D = instance_from_id(id) as Light3D
	var values: PackedFloat64Array = _energies[id]
	if is_instance_valid(light) and _owns(light, _ENERGY_OWNER):
		if light.light_energy == values[1]:
			light.light_energy = values[0]
		light.remove_meta(_ENERGY_OWNER)
	_energies.erase(id)


func _apply_direction(light: DirectionalLight3D, direction: Vector3, color: Color) -> void:
	var id: int = light.get_instance_id()
	if not _directions.has(id):
		if not _claim(light, _DIRECTION_OWNER):
			return
		_directions[id] = {"basis": light.basis, "color": light.light_color}
	var values: Dictionary = _directions[id]
	_point_light(light, direction)
	light.light_color = color
	values["last_basis"] = light.basis
	values["last_color"] = light.light_color


func _release_direction(id: int) -> void:
	var light: DirectionalLight3D = instance_from_id(id) as DirectionalLight3D
	var values: Dictionary = _directions[id]
	if is_instance_valid(light) and _owns(light, _DIRECTION_OWNER):
		if light.basis == values["last_basis"]:
			light.basis = values["basis"]
		if light.light_color == values["last_color"]:
			light.light_color = values["color"]
		light.remove_meta(_DIRECTION_OWNER)
	_directions.erase(id)


func _valid_target(node: Node) -> bool:
	return is_instance_valid(node) and node.is_inside_tree() and not node.is_queued_for_deletion()


func _owns(node: Node, slot: StringName) -> bool:
	return node.get_meta(slot, 0) == get_instance_id()


func _claim(node: Node, slot: StringName) -> bool:
	var owner_id: int = node.get_meta(slot, 0)
	if owner_id == get_instance_id():
		return true
	var owner_node: Node = instance_from_id(owner_id) as Node
	if is_instance_valid(owner_node) and owner_node.is_inside_tree():
		_warn_once("another visual component owns %s" % slot, node)
		return false
	node.set_meta(slot, get_instance_id())
	return true


func _warn_once(message: String, node: Node) -> void:
	var key: String = "%d:%s" % [node.get_instance_id(), message]
	if not _warned.has(key):
		_warned[key] = true
		push_warning("DayNightCycle: %s (%s)." % [message, node.name])


func _point_light(light: DirectionalLight3D, direction: Vector3) -> void:
	if not light.is_inside_tree():
		return
	# DirectionalLight3D emits along local -Z; incoming rays point away from the sun.
	var up: Vector3 = Vector3.FORWARD if absf(direction.dot(Vector3.UP)) > 0.98 else Vector3.UP
	light.look_at(light.global_position - direction, up)


## Computes one sample without reading the clock or touching scene nodes.
func _calculate_sample(instant_usec: int, region_minutes: int, profile: LightingProfile) -> Dictionary[StringName, Variant]:
	var region: Dictionary[String, Variant] = GameCalendar.get_local_time(instant_usec, region_minutes)
	var local_day: int = int(region["local_day_number"]) - 1
	var day_progress: float = float(region["usec_of_day"]) / float(Clock.USEC_PER_DAY)
	var sample: Dictionary[StringName, Variant] = {&"instant_usec": instant_usec}

	var sunrise_hour: float = _orbit_value(visual_sunrise_hour, 0.0, 24.0, 6.0, sample)
	var orbit_angle: float = TAU * (day_progress - fposmod(sunrise_hour, 24.0) / 24.0)
	var sun_direction: Vector3
	if use_astronomical_model:
		var latitude: float = _orbit_value(latitude_deg, -89.9, 89.9, 45.0, sample)
		var longitude: float = _orbit_value(longitude_deg, -180.0, 180.0, 0.0, sample)
		var year_fraction: float = _season_fraction(instant_usec, region_minutes, local_day, day_progress)
		var solar_hours: float = day_progress * 24.0 + longitude / 15.0 - float(region_minutes) / 60.0
		sun_direction = _astronomical_direction(solar_hours, latitude, year_fraction)
	else:
		var yaw: float = _orbit_value(sun_orbit_yaw_deg, -180.0, 180.0, 0.0, sample)
		var tilt: float = _orbit_value(sun_orbit_inclination_deg, 1.0, 90.0, 90.0, sample)
		sun_direction = _orbit_direction(orbit_angle, yaw, tilt)

	var period_days: float = _orbit_value(lunar_period_days, 1.0, 365.0, 29.53059, sample)
	var period_usec: int = int(roundf(period_days * float(Clock.USEC_PER_DAY)))
	var epoch_usec: int = lunar_phase_epoch_usec
	if epoch_usec < 0 or epoch_usec > Clock.MAX_INSTANT_USEC:
		sample[&"invalid_orbit"] = true
		epoch_usec = 0
	var phase: float = float(posmod(instant_usec - epoch_usec, period_usec)) / float(period_usec)
	var moon_yaw: float = _orbit_value(moon_orbit_yaw_deg, -180.0, 180.0, 0.0, sample)
	var moon_tilt: float = _orbit_value(moon_orbit_inclination_deg, 1.0, 90.0, 75.0, sample)
	var moon_direction: Vector3 = _orbit_direction(orbit_angle - TAU * phase, moon_yaw, moon_tilt)
	var illumination: float = 0.5 - 0.5 * cos(TAU * phase)

	sample[&"sun_direction"] = sun_direction
	sample[&"solar_elevation"] = rad_to_deg(asin(clampf(sun_direction.y, -1.0, 1.0)))
	sample[&"moon_direction"] = moon_direction
	sample[&"moon_phase"] = phase
	sample[&"moon_illumination"] = illumination
	_sample_lighting(sample, profile, sun_direction.y, moon_direction.y, illumination)
	return sample


func _orbit_direction(angle: float, yaw_deg: float, inclination_deg: float) -> Vector3:
	var tilt: float = deg_to_rad(inclination_deg)
	var height: float = sin(angle)
	return Vector3(cos(angle), height * sin(tilt), height * cos(tilt)).rotated(Vector3.UP, deg_to_rad(yaw_deg)).normalized()


func _season_fraction(instant_usec: int, region_minutes: int, local_day: int, day_progress: float) -> float:
	if calendar != null and calendar.mode == GameCalendar.Mode.GREGORIAN:
		var date: Dictionary[String, Variant] = calendar.get_local_date(instant_usec, region_minutes)
		if not date.is_empty():
			var year: int = date["year"]
			var date_seconds: int = Time.get_unix_time_from_datetime_dict({
				"year": year, "month": date["month"], "day": date["day"], "hour": 0, "minute": 0, "second": 0,
			})
			var year_start: int = Time.get_unix_time_from_datetime_dict({
				"year": year, "month": 1, "day": 1, "hour": 0, "minute": 0, "second": 0,
			})
			var ordinal_zero: float = float(date_seconds - year_start) / float(Clock.SECONDS_PER_DAY)
			var year_days: float = 366.0 if GameCalendar.is_leap_year(year) else 365.0
			return (ordinal_zero + day_progress) / year_days
	return (float(posmod(local_day, 365)) + day_progress) / 365.0


func _astronomical_direction(solar_hours: float, latitude_deg_value: float, year_fraction: float) -> Vector3:
	var declination: float = deg_to_rad(23.44 * sin(TAU * (year_fraction - 80.0 / 365.0)))
	var latitude: float = deg_to_rad(latitude_deg_value)
	var hour_angle: float = deg_to_rad((solar_hours - 12.0) * 15.0)
	var east: float = -cos(declination) * sin(hour_angle)
	var up: float = sin(latitude) * sin(declination) + cos(latitude) * cos(declination) * cos(hour_angle)
	var north: float = cos(latitude) * sin(declination) - sin(latitude) * cos(declination) * cos(hour_angle)
	return Vector3(east, up, -north).normalized()


func _orbit_value(value: float, lower: float, upper: float, fallback: float, sample: Dictionary[StringName, Variant]) -> float:
	if LightingProfile._in_range(value, lower, upper):
		return value
	sample[&"invalid_orbit"] = true
	return fallback


func _sample_lighting(sample: Dictionary[StringName, Variant], profile: LightingProfile, sun_height: float, moon_height: float,
		illumination: float) -> void:
	var twilight_start: float = LightingProfile.TWILIGHT_START_DEG
	var twilight_end: float = LightingProfile.TWILIGHT_END_DEG
	var moon_fade_start: float = LightingProfile.MOON_VISIBLE_BELOW_DEG
	var moon_fade_end: float = LightingProfile.MOON_FULL_ABOVE_DEG
	if profile != null:
		if LightingProfile._valid_elevation_pair(profile.twilight_start_deg, profile.twilight_end_deg):
			twilight_start = profile.twilight_start_deg
			twilight_end = profile.twilight_end_deg
		else:
			sample[&"invalid_profile"] = true
		if LightingProfile._valid_elevation_pair(profile.moon_visible_below_deg, profile.moon_full_above_deg):
			moon_fade_start = profile.moon_visible_below_deg
			moon_fade_end = profile.moon_full_above_deg
		else:
			sample[&"invalid_profile"] = true
	var twilight_low: float = sin(deg_to_rad(twilight_start)) if profile != null else -0.12
	var twilight_high: float = sin(deg_to_rad(twilight_end)) if profile != null else 0.22
	var daylight: float = smoothstep(twilight_low, twilight_high, sun_height)
	var sky_blend: float = smoothstep(sin(deg_to_rad(-18.0)), maxf(twilight_high, sin(deg_to_rad(-17.999))), sun_height)
	var suppression: float = _lighting_value(profile.moon_daylight_suppression, 0.0, 1.0, 1.0, sample) if profile != null else 1.0
	var moon_visibility: float = smoothstep(moon_fade_start, moon_fade_end, rad_to_deg(asin(clampf(moon_height, -1.0, 1.0))))
	moon_visibility *= 1.0 - suppression * daylight

	sample[&"daylight"] = daylight
	sample[&"sky_blend"] = sky_blend
	sample[&"moon_visibility"] = moon_visibility
	if profile == null:
		sample[&"sun_energy"] = maxf(0.0, sun_energy) * daylight
		sample[&"moon_energy"] = maxf(0.0, moon_energy) * moon_visibility * illumination
		sample[&"sun_color"] = sun_twilight_color.lerp(sun_day_color, smoothstep(0.0, 0.5, sun_height))
		sample[&"moon_color"] = moon_color
		sample[&"ambient_energy"] = lerpf(night_ambient_energy, day_ambient_energy, daylight)
		sample[&"ambient_color"] = night_ambient_color.lerp(day_ambient_color, daylight)
		sample[&"fog_density"] = maxf(0.0, lerpf(night_fog_density, day_fog_density, sky_blend))
		sample[&"fog_color"] = night_fog_color.lerp(day_fog_color, sky_blend)
		sample[&"manage_exposure"] = false
		sample[&"exposure_multiplier"] = 1.0
		return
	_sample_direct_lighting(sample, profile, sun_height, moon_height, daylight, moon_visibility * illumination)
	_sample_environment_lighting(sample, profile, daylight, sky_blend)


func _sample_direct_lighting(sample: Dictionary[StringName, Variant], profile: LightingProfile, sun_height: float,
		moon_height: float, daylight: float, lit_moon: float) -> void:
	var solar_base: float = _lighting_value(profile.sun_energy, 0.0, 100.0, 1.2, sample)
	var lunar_base: float = _lighting_value(profile.moon_energy, 0.0, 100.0, 0.15, sample)
	var twilight: Color = _lighting_color(profile.sun_twilight_color, Color(1.0, 0.42, 0.18), sample)
	var day: Color = _lighting_color(profile.sun_day_color, Color(1.0, 0.95, 0.85), sample)
	var solar_color: Color = twilight.lerp(day, smoothstep(0.0, 0.5, sun_height))
	var lunar_color: Color = _lighting_color(profile.moon_color, Color(0.52, 0.66, 1.0), sample)
	var solar_input: float = clampf((sun_height + 1.0) * 0.5, 0.0, 1.0)
	var lunar_input: float = clampf((moon_height + 1.0) * 0.5, 0.0, 1.0)
	var solar_gain: float = _sample_curve(profile.sun_energy_curve, solar_input, 0.0, 1.0, daylight, sample)
	var lunar_gain: float = _sample_curve(profile.moon_energy_curve, lunar_input, 0.0, 1.0, 1.0, sample)
	sample[&"sun_energy"] = solar_base * solar_gain
	sample[&"moon_energy"] = lunar_base * lunar_gain * lit_moon
	sample[&"sun_color"] = _sample_gradient(profile.sun_color_gradient, solar_input, solar_color, sample)
	sample[&"moon_color"] = _sample_gradient(profile.moon_color_gradient, lunar_input, lunar_color, sample)


func _sample_environment_lighting(sample: Dictionary[StringName, Variant], profile: LightingProfile, daylight: float, sky_blend: float) -> void:
	var ambient_day: float = _lighting_value(profile.day_ambient_energy, 0.0, 16.0, 0.7, sample)
	var ambient_night: float = _lighting_value(profile.night_ambient_energy, 0.0, 16.0, 0.2, sample)
	var ambient_day_color: Color = _lighting_color(profile.day_ambient_color, Color(0.75, 0.83, 1.0), sample)
	var ambient_night_color: Color = _lighting_color(profile.night_ambient_color, Color(0.10, 0.14, 0.27), sample)
	var fog_day: float = _lighting_value(profile.day_fog_density, 0.0, 1.0, 0.002, sample)
	var fog_night: float = _lighting_value(profile.night_fog_density, 0.0, 1.0, 0.005, sample)
	var fog_day_color: Color = _lighting_color(profile.day_fog_color, Color(0.68, 0.78, 0.92), sample)
	var fog_night_color: Color = _lighting_color(profile.night_fog_color, Color(0.08, 0.10, 0.19), sample)

	var ambient_energy: float = lerpf(ambient_night, ambient_day, daylight)
	var ambient_color: Color = ambient_night_color.lerp(ambient_day_color, daylight)
	var fog_density: float = lerpf(fog_night, fog_day, sky_blend)
	var fog_color: Color = fog_night_color.lerp(fog_day_color, sky_blend)
	var exposure: float = 1.0
	if profile.manage_exposure:
		exposure = _lighting_value(profile.exposure_multiplier, 0.01, 16.0, 1.0, sample)
		exposure = _sample_curve(profile.exposure_curve, daylight, 0.01, 16.0, exposure, sample)
	sample[&"ambient_energy"] = _sample_curve(profile.ambient_energy_curve, daylight, 0.0, 16.0, ambient_energy, sample)
	sample[&"ambient_color"] = _sample_gradient(profile.ambient_color_gradient, daylight, ambient_color, sample)
	sample[&"fog_density"] = _sample_curve(profile.fog_density_curve, sky_blend, 0.0, 1.0, fog_density, sample)
	sample[&"fog_color"] = _sample_gradient(profile.fog_color_gradient, sky_blend, fog_color, sample)
	sample[&"manage_exposure"] = profile.manage_exposure
	sample[&"exposure_multiplier"] = exposure


func _lighting_value(value: float, lower: float, upper: float, fallback: float, sample: Dictionary[StringName, Variant]) -> float:
	if LightingProfile._in_range(value, lower, upper):
		return value
	sample[&"invalid_profile"] = true
	return fallback


func _lighting_color(color: Color, fallback: Color, sample: Dictionary[StringName, Variant]) -> Color:
	if LightingProfile._valid_color(color):
		return color
	sample[&"invalid_profile"] = true
	return fallback


func _sample_curve(curve: Curve, input: float, lower: float, upper: float, fallback: float,
		sample: Dictionary[StringName, Variant]) -> float:
	if curve == null or curve.point_count == 0:
		return fallback
	if LightingProfile._has_normalized_domain(curve):
		var value: float = curve.get_point_position(0).y if curve.point_count == 1 else curve.sample(input)
		if is_finite(value):
			return clampf(value, lower, upper)
	sample[&"invalid_profile"] = true
	return fallback


func _sample_gradient(gradient: Gradient, input: float, fallback: Color, sample: Dictionary[StringName, Variant]) -> Color:
	if gradient == null or gradient.get_point_count() == 0:
		return fallback
	var color: Color = gradient.sample(input)
	if not is_finite(color.r) or not is_finite(color.g) or not is_finite(color.b) or not is_finite(color.a):
		sample[&"invalid_profile"] = true
		return fallback
	return Color(clampf(color.r, 0.0, 16.0), clampf(color.g, 0.0, 16.0), clampf(color.b, 0.0, 16.0), clampf(color.a, 0.0, 1.0))
#endregion

#region Editor preview
func _validate_property(property: Dictionary) -> void:
	if property["name"] in [&"preview_enabled", &"preview_hour", &"preview_camera", &"preview_geometry", &"preview_lights"]:
		property["usage"] = int(property["usage"]) & ~PROPERTY_USAGE_STORAGE


func _get_configuration_warnings() -> PackedStringArray:
	var warnings: PackedStringArray = []
	if not Engine.is_editor_hint():
		return warnings
	if is_instance_valid(sun) and sun == moon:
		warnings.append("Assign distinct sun and moon lights to preview both directions.")
	if preview_geometry.size() > _PREVIEW_MAP_LIMIT or preview_lights.size() > _PREVIEW_MAP_LIMIT:
		warnings.append("Preview maps up to eight geometry and eight extra light references.")
	if preview_enabled and world_environment != null and world_environment.environment == null:
		warnings.append("Assign an Environment on the WorldEnvironment to preview its sky and fog.")
	return warnings


func _request_preview(rebuild: bool = false) -> void:
	if not Engine.is_editor_hint() or not _valid_target(self):
		return
	_preview_rebuild = _preview_rebuild or rebuild
	if not _preview_pending:
		_preview_pending = true
		_run_preview.call_deferred(_preview_generation)


func _run_preview(generation: int) -> void:
	if not Engine.is_editor_hint() or generation != _preview_generation or not _valid_target(self):
		return
	_preview_pending = false
	update_configuration_warnings()
	if not preview_enabled:
		_clear_preview()
		return
	var authored_environment: Environment = world_environment.environment if _valid_target(world_environment) else null
	if _preview_rebuild or not _valid_target(_preview_view) or _preview_environment_source != authored_environment:
		_clear_preview()
		_build_preview()

	var hour: float = fposmod(preview_hour, 24.0) if is_finite(preview_hour) else 8.0
	var instant: int = posmod(int(roundf(hour * float(Clock.USEC_PER_HOUR))), Clock.USEC_PER_DAY)
	var region: int = clampi(offset_minutes, -GameCalendar.MAX_OFFSET_MINUTES, GameCalendar.MAX_OFFSET_MINUTES)
	var sample: Dictionary[StringName, Variant] = _calculate_sample(instant, region, lighting_profile)
	var preview_basis: Basis = global_basis.orthonormalized().transposed()
	var sun_direction: Vector3 = sample[&"sun_direction"]
	var moon_direction: Vector3 = sample[&"moon_direction"]
	sample[&"sun_direction"] = (preview_basis * sun_direction).normalized()
	sample[&"moon_direction"] = (preview_basis * moon_direction).normalized()
	_preview_presentation = sample
	_apply_preview_lighting(sample)
	preview_sample_changed.emit(instant)
	if _valid_target(_preview_view):
		_preview_view.render_target_update_mode = SubViewport.UPDATE_ONCE


func _build_preview() -> void:
	_preview_root = Node3D.new()
	add_child(_preview_root, false, Node.INTERNAL_MODE_BACK)
	_preview_view = SubViewport.new()
	_preview_view.world_3d = World3D.new()
	_preview_view.size = _PREVIEW_SIZE
	_preview_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_preview_root.add_child(_preview_view)

	var display: Sprite3D = Sprite3D.new()
	display.position = Vector3(0.0, 2.0, 0.0)
	display.pixel_size = 2.4 / float(_PREVIEW_SIZE.x)
	display.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	display.texture = _preview_view.get_texture()
	_preview_root.add_child(display)

	_preview_world = WorldEnvironment.new()
	if _valid_target(world_environment) and world_environment.environment != null:
		_preview_environment_source = world_environment.environment
		_preview_world.environment = _preview_environment_source.duplicate() as Environment
		_watch_preview_source(world_environment)
	else:
		_preview_world.environment = Environment.new()
		_preview_world.environment.background_mode = Environment.BG_COLOR
		_preview_world.environment.background_color = Color(0.16, 0.22, 0.32)
	_preview_view.add_child(_preview_world)

	var camera: Camera3D = Camera3D.new()
	_preview_view.add_child(camera)
	if _valid_target(preview_camera):
		camera.transform = global_transform.affine_inverse() * preview_camera.global_transform
		camera.projection = preview_camera.projection
		camera.keep_aspect = preview_camera.keep_aspect
		camera.fov = preview_camera.fov
		camera.size = preview_camera.size
		camera.near = preview_camera.near
		camera.far = preview_camera.far
		camera.frustum_offset = preview_camera.frustum_offset
		camera.h_offset = preview_camera.h_offset
		camera.v_offset = preview_camera.v_offset
		camera.cull_mask = preview_camera.cull_mask
		_watch_preview_source(preview_camera)
	else:
		camera.look_at_from_position(Vector3(8.0, 5.0, 8.0), Vector3.ZERO)
	camera.make_current()

	var mesh_count: int = 0
	for source: MeshInstance3D in preview_geometry:
		if mesh_count == _PREVIEW_MAP_LIMIT:
			break
		if _valid_target(source) and source.mesh != null and not _preview_targets.has(source.get_instance_id()):
			_clone_preview_mesh(source)
			mesh_count += 1
	if mesh_count == 0:
		var plane: PlaneMesh = PlaneMesh.new()
		plane.size = Vector2(12.0, 12.0)
		var ground: MeshInstance3D = MeshInstance3D.new()
		ground.mesh = plane
		_preview_view.add_child(ground)

	_preview_sun = _clone_preview_light(sun) as DirectionalLight3D
	_preview_moon = _clone_preview_light(moon) as DirectionalLight3D
	var light_count: int = 0
	for source: Light3D in preview_lights:
		if light_count == _PREVIEW_MAP_LIMIT:
			break
		if _valid_target(source) and not _preview_targets.has(source.get_instance_id()) and _clone_preview_light(source) != null:
			light_count += 1


func _clone_preview_mesh(source: MeshInstance3D) -> void:
	var clone: MeshInstance3D = MeshInstance3D.new()
	clone.mesh = source.mesh
	clone.material_override = source.material_override
	clone.layers = source.layers
	clone.cast_shadow = source.cast_shadow
	for index: int in range(source.mesh.get_surface_count()):
		clone.set_surface_override_material(index, source.get_surface_override_material(index))
	_add_preview_clone(source, clone)


func _clone_preview_light(source: Light3D) -> Light3D:
	if not _valid_target(source):
		return null
	var id: int = source.get_instance_id()
	var existing: Light3D = _preview_targets.get(id) as Light3D
	if existing != null:
		return existing
	var clone: Light3D
	if source is DirectionalLight3D:
		clone = DirectionalLight3D.new()
	elif source is OmniLight3D:
		var authored_omni: OmniLight3D = source as OmniLight3D
		var omni: OmniLight3D = OmniLight3D.new()
		omni.omni_range = authored_omni.omni_range
		omni.omni_attenuation = authored_omni.omni_attenuation
		clone = omni
	elif source is SpotLight3D:
		var authored_spot: SpotLight3D = source as SpotLight3D
		var spot: SpotLight3D = SpotLight3D.new()
		spot.spot_range = authored_spot.spot_range
		spot.spot_attenuation = authored_spot.spot_attenuation
		spot.spot_angle = authored_spot.spot_angle
		spot.spot_angle_attenuation = authored_spot.spot_angle_attenuation
		clone = spot
	else:
		return null
	clone.light_color = source.light_color
	clone.light_energy = source.light_energy
	clone.light_indirect_energy = source.light_indirect_energy
	clone.light_cull_mask = source.light_cull_mask
	clone.shadow_enabled = source.shadow_enabled
	_preview_light_energies[id] = source.light_energy
	_add_preview_clone(source, clone)
	return clone


func _add_preview_clone(source: Node3D, clone: Node3D) -> void:
	clone.transform = global_transform.affine_inverse() * source.global_transform
	clone.visible = source.is_visible_in_tree()
	_preview_view.add_child(clone)
	_preview_targets[source.get_instance_id()] = clone
	_watch_preview_source(source)


func _apply_preview_lighting(sample: Dictionary[StringName, Variant]) -> void:
	_apply_environment_sample(_preview_world.environment, sample)
	if _preview_sun != null:
		_preview_sun.set_meta(_ENERGY_OWNER, get_instance_id())
		_preview_sun.light_color = sample[&"sun_color"]
		_preview_sun.light_energy = sample[&"sun_energy"]
		_point_light(_preview_sun, sample[&"sun_direction"])
	if _preview_moon != null and _preview_moon != _preview_sun:
		_preview_moon.set_meta(_ENERGY_OWNER, get_instance_id())
		_preview_moon.light_color = sample[&"moon_color"]
		_preview_moon.light_energy = sample[&"moon_energy"]
		_point_light(_preview_moon, sample[&"moon_direction"])
	var daylight: float = sample[&"daylight"]
	for source: Light3D in daytime_lights:
		var clone: Light3D = _get_preview_clone(source) as Light3D
		if clone != null and clone != _preview_sun and clone != _preview_moon:
			clone.set_meta(_ENERGY_OWNER, get_instance_id())
			clone.light_energy = _preview_light_energies[source.get_instance_id()] * daylight


func _get_preview_clone(source: Node3D) -> Node3D:
	if not Engine.is_editor_hint() or not _valid_target(_preview_view) or not is_instance_valid(source):
		return null
	return _preview_targets.get(source.get_instance_id()) as Node3D


func _get_preview_world(source: WorldEnvironment) -> WorldEnvironment:
	if Engine.is_editor_hint() and _valid_target(_preview_view) and is_instance_valid(source) and source == world_environment:
		return _preview_world
	return null


func _get_preview_sample() -> Dictionary[StringName, Variant]:
	if Engine.is_editor_hint() and _valid_target(_preview_view):
		return _preview_presentation
	return {}


func _watch_preview_source(source: Node) -> void:
	if not _preview_sources.has(source):
		_preview_sources.append(source)
		source.tree_exiting.connect(_on_preview_source_exiting)


func _on_preview_source_exiting() -> void:
	_request_preview(true)


func _clear_preview(detach: bool = true) -> void:
	if is_instance_valid(_preview_root):
		_preview_closed.emit()
	for source: Node in _preview_sources:
		if is_instance_valid(source):
			source.tree_exiting.disconnect(_on_preview_source_exiting)
	_preview_sources.clear()
	_preview_presentation.clear()
	_preview_targets.clear()
	_preview_light_energies.clear()
	if is_instance_valid(_preview_root):
		_preview_root.hide()
		if detach and _preview_root.get_parent() == self:
			remove_child(_preview_root)
		_preview_root.queue_free()
	_preview_root = null
	_preview_view = null
	_preview_world = null
	_preview_environment_source = null
	_preview_sun = null
	_preview_moon = null
	_preview_rebuild = false
#endregion

#region Signal Handlers
func _on_time_changed(_previous: int, _current: int, reason: Clock.ChangeReason) -> void:
	var snap: bool = reason != Clock.ChangeReason.TICK
	var interval: float = clampf(update_interval_seconds, 0.0, 5.0) if is_finite(update_interval_seconds) else 0.1
	if snap or not _has_sample or Time.get_ticks_usec() - _last_update_usec >= int(interval * Clock.USEC_PER_SECOND):
		_sample(reason == Clock.ChangeReason.RESTORE, snap)


func _on_restore_cancelled() -> void:
	if not _has_sample:
		_sample(true)
	else:
		_restore_cancelled.emit()
#endregion
