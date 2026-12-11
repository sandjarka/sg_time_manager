@tool
class_name ToonSky
extends Node
## Applies continuous day, dusk and night weights to an explicitly bound sky.

#region Exported Properties
@export var cycle: DayNightCycle:
	set(value):
		cycle = value
		_editor_binding_changed()
@export var world_environment: WorldEnvironment:
	set(value):
		world_environment = value
		_editor_binding_changed()
@export var night_deg: float = -18.0:
	set(value):
		night_deg = value
		_editor_binding_changed()
@export var dusk_deg: float = -4.0:
	set(value):
		dusk_deg = value
		_editor_binding_changed()
@export var day_deg: float = 15.0:
	set(value):
		day_deg = value
		_editor_binding_changed()
@export var zenith_gradient: Gradient = null:
	set(value):
		zenith_gradient = value
		_editor_binding_changed()
@export var horizon_gradient: Gradient = null:
	set(value):
		horizon_gradient = value
		_editor_binding_changed()
@export var show_moon_disc: bool = false:
	set(value):
		show_moon_disc = value
		_editor_binding_changed()
#endregion

#region Constants
const _ENVIRONMENT_OWNER: StringName = &"_time_manager_environment_owner"
const _SKY_OWNER: StringName = &"_time_manager_sky_owner"
#endregion

#region Private Properties
var _bound_cycle: DayNightCycle
var _waiting_cycle: DayNightCycle
var _attach_generation: int = 0
var _sampled: bool = false
var _warned: Dictionary[String, bool] = {}
var _world: WorldEnvironment
var _source_environment: Environment
var _shell: Environment
var _source_sky: Sky
var _sky: Sky
var _material: ShaderMaterial
var _shader: Shader
var _shader_code: String = ""
var _weights: Vector3 = Vector3(1.0, 0.0, 0.0)
var _uniform_types: Dictionary[StringName, int] = {}
var _sent: Dictionary[StringName, Variant] = {}
var _star_owner_id: int = 0
var _stars: Dictionary[StringName, float] = {}
var _preview_cycle: DayNightCycle
var _preview_world: WorldEnvironment
var _preview_source_sky: Sky
var _preview_sky: Sky
var _preview_material: ShaderMaterial
var _preview_shader: Shader
var _preview_shader_code: String = ""
var _preview_uniforms: Dictionary[StringName, int] = {}
var _preview_sent: Dictionary[StringName, Variant] = {}
var _preview_star_owner_id: int = 0
var _preview_stars: Dictionary[StringName, float] = {}
#endregion

#region Lifecycle
func _enter_tree() -> void:
	_queue_attach()


func _exit_tree() -> void:
	_attach_generation += 1
	if Engine.is_editor_hint():
		_detach_preview()
		return
	_detach_cycle()


func _queue_attach() -> void:
	_attach_generation += 1
	_attach.call_deferred(_attach_generation)


## Reconciles the explicit cycle and refreshes from its committed elevation.
func rebind() -> void:
	_attach_generation += 1
	_attach(_attach_generation)


func _attach(generation: int) -> void:
	if generation != _attach_generation or not _valid_target(self):
		return
	if Engine.is_editor_hint():
		_attach_preview()
		return
	if is_instance_valid(_bound_cycle) and _bound_cycle != cycle:
		_detach_cycle()
	if is_instance_valid(_waiting_cycle):
		_waiting_cycle.tree_entered.disconnect(_queue_attach)
	_waiting_cycle = null
	if not is_instance_valid(cycle) or cycle.is_queued_for_deletion():
		return
	if not cycle.is_inside_tree():
		_waiting_cycle = cycle
		_waiting_cycle.tree_entered.connect(_queue_attach)
		return
	if not is_instance_valid(_bound_cycle):
		_bound_cycle = cycle
		_bound_cycle.visual_sample_changed.connect(_on_visual_sample)
		_bound_cycle._restore_cancelled.connect(_on_restore_cancelled)
		_bound_cycle.tree_exiting.connect(_on_cycle_exiting)
	if _bound_cycle._has_committed_sample():
		_apply_elevation(_bound_cycle.get_solar_elevation_deg())


func _detach_cycle() -> void:
	if is_instance_valid(_bound_cycle):
		_bound_cycle.visual_sample_changed.disconnect(_on_visual_sample)
		_bound_cycle._restore_cancelled.disconnect(_on_restore_cancelled)
		_bound_cycle.tree_exiting.disconnect(_on_cycle_exiting)
	_bound_cycle = null
	if is_instance_valid(_waiting_cycle):
		_waiting_cycle.tree_entered.disconnect(_queue_attach)
	_waiting_cycle = null
	_sampled = false
	_star_owner_id = 0
	_stars.clear()
	_release_world()


func _on_cycle_exiting() -> void:
	_detach_cycle()
	if _valid_target(self):
		_queue_attach()


func _on_restore_cancelled() -> void:
	if not _sampled and _valid_target(self) and _valid_target(_bound_cycle) and _bound_cycle == cycle:
		_apply_elevation(_bound_cycle.get_solar_elevation_deg())


func _on_visual_sample(_instant_usec: int, _snap: bool) -> void:
	if Engine.is_editor_hint() or not _valid_target(self):
		return
	if not _valid_target(_bound_cycle) or _bound_cycle != cycle:
		rebind()
		return
	_apply_elevation(_bound_cycle.get_solar_elevation_deg())
#endregion

#region Public Methods
## Returns (night, dusk, day), normalized to one.
func get_weights() -> Vector3:
	return _weights
#endregion

#region Private Methods
func _apply_elevation(elevation: float) -> void:
	_sampled = true
	if not _valid_thresholds():
		_warn_once("night, dusk and day thresholds must be finite and increasing")
		_release_world()
		return
	_reconcile_world()
	_weights = _calculate_weights(elevation)
	if _material == null:
		return
	var source_sun: DirectionalLight3D = _bound_cycle.sun
	_apply_sky_sample(_material, _uniform_types, _sent, _weights, _bound_cycle._presentation, source_sun)
	if _star_owner_id != 0 and not _valid_target(instance_from_id(_star_owner_id) as Node):
		_star_owner_id = 0
		_stars.clear()
	_apply_stars(_material, _uniform_types, _sent, _stars)


func _valid_thresholds() -> bool:
	return is_finite(night_deg) and is_finite(dusk_deg) and is_finite(day_deg) and night_deg < dusk_deg and dusk_deg < day_deg


func _calculate_weights(elevation: float) -> Vector3:
	if elevation <= dusk_deg:
		var transition: float = smoothstep(night_deg, dusk_deg, elevation)
		return Vector3(1.0 - transition, transition, 0.0)
	var transition: float = smoothstep(dusk_deg, day_deg, elevation)
	return Vector3(0.0, 1.0 - transition, transition)


func _apply_sky_sample(material: ShaderMaterial, types: Dictionary[StringName, int], sent: Dictionary[StringName, Variant],
		weights: Vector3, sample: Dictionary[StringName, Variant], source_sun: DirectionalLight3D) -> void:
	_write_uniform(material, types, sent, &"night_weight", weights.x)
	_write_uniform(material, types, sent, &"dusk_weight", weights.y)
	_write_uniform(material, types, sent, &"day_weight", weights.z)
	var dayness: float = weights.z + 0.5 * weights.y
	_apply_gradient(material, types, sent, zenith_gradient, dayness, &"use_zenith_gradient", &"sampled_zenith")
	_apply_gradient(material, types, sent, horizon_gradient, dayness, &"use_horizon_gradient", &"sampled_horizon")
	var sun_visible: bool = _valid_target(source_sun) and source_sun.is_visible_in_tree()
	_write_uniform(material, types, sent, &"show_sun_disc", sun_visible)
	if sun_visible:
		_write_uniform(material, types, sent, &"sun_direction", sample[&"sun_direction"])
		_write_uniform(material, types, sent, &"sun_disc_color", sample[&"sun_color"])
	_write_uniform(material, types, sent, &"show_moon_disc", show_moon_disc)
	if show_moon_disc:
		_write_uniform(material, types, sent, &"moon_direction", sample[&"moon_direction"])
		_write_uniform(material, types, sent, &"moon_phase", sample[&"moon_phase"])
		_write_uniform(material, types, sent, &"moon_visibility", sample[&"moon_visibility"])
		_write_uniform(material, types, sent, &"moon_disc_color", sample[&"moon_color"])


func _apply_gradient(material: ShaderMaterial, types: Dictionary[StringName, int], sent: Dictionary[StringName, Variant],
		gradient: Gradient, input: float, enable_uniform: StringName, color_uniform: StringName) -> void:
	var color_type: int = types.get(color_uniform, TYPE_NIL)
	if types.get(enable_uniform, TYPE_NIL) != TYPE_BOOL or (color_type != TYPE_COLOR and color_type != TYPE_VECTOR4):
		return
	var enabled: bool = gradient != null and gradient.get_point_count() > 0
	if enabled:
		var color: Color = gradient.sample(input)
		enabled = is_finite(color.r) and is_finite(color.g) and is_finite(color.b) and is_finite(color.a)
		if enabled:
			var bounded := Color(clampf(color.r, 0.0, 16.0), clampf(color.g, 0.0, 16.0),
				clampf(color.b, 0.0, 16.0), clampf(color.a, 0.0, 1.0))
			_write_uniform(material, types, sent, color_uniform, bounded)
	_write_uniform(material, types, sent, enable_uniform, enabled)


func _apply_stars(material: ShaderMaterial, types: Dictionary[StringName, int], sent: Dictionary[StringName, Variant],
		stars: Dictionary[StringName, float]) -> void:
	_write_uniform(material, types, sent, &"star_visibility", stars.get(&"star_visibility", 0.0))
	for parameter: StringName in stars:
		if parameter != &"star_visibility":
			_write_uniform(material, types, sent, parameter, stars[parameter])


func _set_stars(owner_id: int, source_cycle: DayNightCycle, values: Dictionary[StringName, float]) -> void:
	if Engine.is_editor_hint() or not _valid_target(self) or not _valid_target(instance_from_id(owner_id) as Node) or cycle != source_cycle:
		return
	if _star_owner_id != owner_id and _valid_target(instance_from_id(_star_owner_id) as Node):
		_warn_once("another NightSky owns the combined stars input", owner_id)
		return
	_star_owner_id = owner_id
	_stars = values
	if _world_lease_matches() and _material_matches():
		if _uniform_types.get(&"star_visibility", TYPE_NIL) != TYPE_FLOAT:
			_warn_once("the bound shader needs the float star_visibility input for combined stars", _shader.get_instance_id())
		_apply_stars(_material, _uniform_types, _sent, _stars)


func _release_stars(owner_id: int) -> void:
	if Engine.is_editor_hint() or _star_owner_id != owner_id:
		return
	_star_owner_id = 0
	_stars.clear()
	if _world_lease_matches() and _material_matches():
		_apply_stars(_material, _uniform_types, _sent, _stars)


func _write_uniform(material: ShaderMaterial, types: Dictionary[StringName, int], sent: Dictionary[StringName, Variant],
		parameter: StringName, value: Variant) -> void:
	var type: int = types.get(parameter, TYPE_NIL)
	if type == TYPE_VECTOR4 and value is Color:
		value = Vector4(value.r, value.g, value.b, value.a)
	if type == typeof(value) and (not sent.has(parameter) or sent[parameter] != value):
		material.set_shader_parameter(parameter, value)
		sent[parameter] = value


func _reconcile_world() -> void:
	var shared: bool = _bound_cycle.world_environment == world_environment
	var shell: Environment
	if _valid_target(world_environment):
		shell = _bound_cycle._get_bound_environment(world_environment) if shared else world_environment.environment
	if _world == world_environment and shell == _shell and _world_lease_matches() and shared == (_source_environment == null) and _material_matches():
		return
	_release_world()
	if not _valid_target(world_environment):
		return
	shell = _bound_cycle._get_bound_environment(world_environment) if shared else world_environment.environment
	if shell == null or shell.sky == null:
		return
	var material: ShaderMaterial = shell.sky.sky_material as ShaderMaterial
	if not _supports_material(material, Shader.MODE_SKY):
		_warn_once("the world sky shader must declare the required float uniforms", shell.sky.get_instance_id())
		return
	if not _available(world_environment, _SKY_OWNER) or (not shared and not _available(world_environment, _ENVIRONMENT_OWNER)):
		return

	var sky_copy: Sky = shell.sky.duplicate() as Sky
	var material_copy: ShaderMaterial = material.duplicate() as ShaderMaterial
	sky_copy.sky_material = material_copy
	_world = world_environment
	_source_sky = shell.sky
	_sky = sky_copy
	_record_material(material_copy)
	if shared:
		_shell = shell
	else:
		_source_environment = shell
		_shell = shell.duplicate() as Environment
		_world.set_meta(_ENVIRONMENT_OWNER, get_instance_id())
	_world.set_meta(_SKY_OWNER, get_instance_id())
	_shell.sky = _sky
	if not shared:
		_world.environment = _shell


func _world_lease_matches() -> bool:
	return is_instance_valid(_world) and _owns(_world, _SKY_OWNER) and _world.environment == _shell and _shell.sky == _sky and _sky.sky_material == _material and (_source_environment == null or _owns(_world, _ENVIRONMENT_OWNER))


func _release_world() -> void:
	if is_instance_valid(_world):
		var restore_branch: bool = _world_lease_matches()
		if _owns(_world, _SKY_OWNER):
			if restore_branch:
				_shell.sky = _source_sky
			_world.remove_meta(_SKY_OWNER)
		if _owns(_world, _ENVIRONMENT_OWNER):
			if restore_branch and _source_environment != null:
				_world.environment = _source_environment
			_world.remove_meta(_ENVIRONMENT_OWNER)
	if _world != null or _shell != null:
		_record_material(null)
	_world = null
	_source_environment = null
	_shell = null
	_source_sky = null
	_sky = null


func _record_material(material: ShaderMaterial) -> void:
	_material = material
	_shader = material.shader if material != null else null
	_shader_code = _shader.code if _shader != null else ""
	_uniform_types = _get_uniform_types(_shader)
	_sent.clear()


func _get_uniform_types(shader: Shader) -> Dictionary[StringName, int]:
	var types: Dictionary[StringName, int] = {}
	if shader != null:
		for uniform: Dictionary in shader.get_shader_uniform_list():
			types[StringName(uniform["name"])] = uniform["type"]
	return types


func _material_matches() -> bool:
	return _material != null and _shader != null and _material.shader == _shader and _shader.code == _shader_code


func _supports_material(material: ShaderMaterial, shader_mode: Shader.Mode) -> bool:
	if material == null or material.shader == null or material.shader.get_mode() != shader_mode:
		return false
	var found: Array[StringName] = []
	for uniform: Dictionary in material.shader.get_shader_uniform_list():
		if uniform["type"] == TYPE_FLOAT:
			found.append(StringName(uniform["name"]))
	return found.has(&"day_weight") and found.has(&"dusk_weight") and found.has(&"night_weight")


func _valid_target(node: Node) -> bool:
	return is_instance_valid(node) and node.is_inside_tree() and not node.is_queued_for_deletion()


func _owns(node: Node, slot: StringName) -> bool:
	return node.get_meta(slot, 0) == get_instance_id()


func _available(node: Node, slot: StringName) -> bool:
	var owner_id: int = node.get_meta(slot, 0)
	if owner_id == 0 or owner_id == get_instance_id():
		return true
	var owner_node: Node = instance_from_id(owner_id) as Node
	if is_instance_valid(owner_node) and owner_node.is_inside_tree():
		_warn_once("another visual component owns %s" % slot, node.get_instance_id())
		return false
	return true


func _warn_once(message: String, binding_id: int = 0) -> void:
	var key: String = "%d:%s" % [binding_id, message]
	if not _warned.has(key):
		_warned[key] = true
		push_warning("ToonSky: %s." % message)
#endregion

#region Editor preview
func _editor_binding_changed() -> void:
	if Engine.is_editor_hint() and _valid_target(self):
		_queue_attach()


func _get_configuration_warnings() -> PackedStringArray:
	var warnings: PackedStringArray = []
	if not Engine.is_editor_hint():
		return warnings
	if not is_instance_valid(cycle):
		warnings.append("Assign a DayNightCycle for sky samples.")
	if not _valid_thresholds():
		warnings.append("Set increasing, finite night, dusk and day thresholds.")
	if is_instance_valid(cycle) and cycle.preview_enabled and world_environment != cycle.world_environment:
		warnings.append("Preview requires the WorldEnvironment assigned to the cycle.")
	elif is_instance_valid(world_environment) and world_environment.environment != null:
		var sky: Sky = world_environment.environment.sky
		if sky == null or not _supports_material(sky.sky_material as ShaderMaterial, Shader.MODE_SKY):
			warnings.append("Assign a sky shader with float night_weight, dusk_weight and day_weight uniforms.")
	return warnings


func _attach_preview() -> void:
	update_configuration_warnings()
	if is_instance_valid(_preview_cycle) and _preview_cycle != cycle:
		_detach_preview()
	if not is_instance_valid(cycle):
		return
	if not is_instance_valid(_preview_cycle):
		_preview_cycle = cycle
		_preview_cycle.preview_sample_changed.connect(_on_preview_sample)
		_preview_cycle._preview_closed.connect(_on_preview_closed)
	_preview_cycle._request_preview()


func _detach_preview() -> void:
	if is_instance_valid(_preview_cycle):
		_preview_cycle.preview_sample_changed.disconnect(_on_preview_sample)
		_preview_cycle._preview_closed.disconnect(_on_preview_closed)
		_preview_cycle._request_preview()
	_preview_cycle = null
	_on_preview_closed()


func _on_preview_closed() -> void:
	if Engine.is_editor_hint():
		_preview_star_owner_id = 0
		_preview_stars.clear()
		_release_preview_sky()


func _on_preview_sample(_instant_usec: int) -> void:
	if not Engine.is_editor_hint() or not _valid_target(self) or not is_instance_valid(_preview_cycle) or _preview_cycle != cycle:
		return
	update_configuration_warnings()
	var world: WorldEnvironment = _preview_cycle._get_preview_world(world_environment)
	if not _valid_thresholds() or not _valid_target(world):
		_release_preview_sky()
		return
	if world != _preview_world or not _preview_sky_matches() or _preview_material.shader != _preview_shader \
		or _preview_shader.code != _preview_shader_code:
		_release_preview_sky()
		var source: Sky = world.environment.sky
		if source == null or not _supports_material(source.sky_material as ShaderMaterial, Shader.MODE_SKY) or not _available(world, _SKY_OWNER):
			return
		_preview_world = world
		_preview_source_sky = source
		_preview_sky = source.duplicate() as Sky
		_preview_material = source.sky_material.duplicate() as ShaderMaterial
		_preview_shader = _preview_material.shader
		_preview_shader_code = _preview_shader.code
		_preview_uniforms = _get_uniform_types(_preview_shader)
		_preview_sky.sky_material = _preview_material
		_preview_world.environment.sky = _preview_sky
		_preview_world.set_meta(_SKY_OWNER, get_instance_id())
	var sample: Dictionary[StringName, Variant] = _preview_cycle._get_preview_sample()
	var source_sun: DirectionalLight3D = _preview_cycle._get_preview_clone(_preview_cycle.sun) as DirectionalLight3D
	_apply_sky_sample(_preview_material, _preview_uniforms, _preview_sent, _calculate_weights(sample[&"solar_elevation"]), sample, source_sun)
	if _preview_star_owner_id != 0 and not _valid_target(instance_from_id(_preview_star_owner_id) as Node):
		_preview_star_owner_id = 0
		_preview_stars.clear()
	_apply_stars(_preview_material, _preview_uniforms, _preview_sent, _preview_stars)


func _preview_sky_matches() -> bool:
	return _valid_target(_preview_world) and _owns(_preview_world, _SKY_OWNER) and _preview_world.environment.sky == _preview_sky \
		and _preview_sky.sky_material == _preview_material


func _release_preview_sky() -> void:
	if _preview_sky_matches():
		_preview_world.environment.sky = _preview_source_sky
	if is_instance_valid(_preview_world) and _owns(_preview_world, _SKY_OWNER):
		_preview_world.remove_meta(_SKY_OWNER)
	_preview_world = null
	_preview_sky = null
	_preview_source_sky = null
	_preview_material = null
	_preview_shader = null
	_preview_shader_code = ""
	_preview_uniforms.clear()
	_preview_sent.clear()


func _set_preview_stars(owner_id: int, source_cycle: DayNightCycle, values: Dictionary[StringName, float]) -> void:
	if not Engine.is_editor_hint() or not _valid_target(self) or cycle != source_cycle:
		return
	if _preview_star_owner_id != owner_id and _valid_target(instance_from_id(_preview_star_owner_id) as Node):
		return
	_preview_star_owner_id = owner_id
	_preview_stars = values
	if _preview_sky_matches():
		_apply_stars(_preview_material, _preview_uniforms, _preview_sent, _preview_stars)


func _release_preview_stars(owner_id: int) -> void:
	if not Engine.is_editor_hint() or _preview_star_owner_id != owner_id:
		return
	_preview_star_owner_id = 0
	_preview_stars.clear()
	if _preview_sky_matches():
		_apply_stars(_preview_material, _preview_uniforms, _preview_sent, _preview_stars)
#endregion
