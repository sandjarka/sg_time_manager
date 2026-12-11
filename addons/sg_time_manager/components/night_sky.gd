@tool
class_name NightSky
extends Node
## Controls star visibility on a dedicated, local shader material or an independent sky.

#region Exported Properties
@export var cycle: DayNightCycle:
	set(value):
		cycle = value
		_editor_binding_changed()
@export var target: MeshInstance3D:
	set(value):
		target = value
		_editor_binding_changed()
@export var world_environment: WorldEnvironment:
	set(value):
		world_environment = value
		_editor_binding_changed()
@export var toon_sky: ToonSky = null:
	set(value):
		toon_sky = value
		_toon_configured = is_instance_valid(value)
		_editor_binding_changed()
@export var parameter: StringName = &"night_blend":
	set(value):
		parameter = value
		_editor_binding_changed()
@export var full_night_deg: float = -18.0:
	set(value):
		full_night_deg = value
		_editor_binding_changed()
@export var fade_out_deg: float = -5.0:
	set(value):
		fade_out_deg = value
		_editor_binding_changed()
@export_range(0.0, 4.0, 0.01) var star_intensity: float = 1.0:
	set(value):
		star_intensity = value
		_editor_binding_changed()
## Game days for a full turn around the Y axis. Zero keeps stars stationary.
@export_range(0.0, 365.0, 0.01) var rotation_period_days: float = 0.0:
	set(value):
		rotation_period_days = value
		_editor_binding_changed()
@export_range(0.0, 1.0, 0.01) var twinkle_strength: float = 0.0:
	set(value):
		twinkle_strength = value
		_editor_binding_changed()
## Game seconds per twinkle cycle. Each star uses a different starting phase.
@export_range(1.0, 86400.0, 0.1) var twinkle_period_seconds: float = 30.0:
	set(value):
		twinkle_period_seconds = value
		_editor_binding_changed()
#endregion

#region Constants
const Clock = preload("res://addons/sg_time_manager/core/time_manager.gd")
const _ENVIRONMENT_OWNER: StringName = &"_time_manager_environment_owner"
const _SKY_OWNER: StringName = &"_time_manager_sky_owner"
const _MESH_OWNER: StringName = &"_time_manager_stars_mesh_owner"
const _INTENSITY: StringName = &"star_intensity"
const _ROTATION: StringName = &"star_rotation"
const _TWINKLE_STRENGTH: StringName = &"star_twinkle_strength"
const _TWINKLE_PHASE: StringName = &"star_twinkle_phase"
#endregion

#region Private Properties
var _bound_cycle: DayNightCycle
var _bound_toon: ToonSky
var _toon_configured: bool = false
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
var _mesh: MeshInstance3D
var _source_mesh_material: Material
var _bound_parameter: StringName
var _optional_uniforms: Dictionary[StringName, bool] = {}
var _sent_uniforms: Dictionary[StringName, float] = {}
var _blend: float = 0.0
var _preview_cycle: DayNightCycle
var _preview_toon: ToonSky
var _preview_mesh: MeshInstance3D
var _preview_source: Material
var _preview_material: ShaderMaterial
var _preview_parameter: StringName
var _preview_shader_code: String = ""
var _preview_uniforms: Dictionary[StringName, bool] = {}
var _preview_sent: Dictionary[StringName, float] = {}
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
		_apply_sample(_bound_cycle.get_solar_elevation_deg(), _bound_cycle.get_sample_instant_usec())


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
	_release_toon()
	_release_mesh()
	_release_world()


func _on_cycle_exiting() -> void:
	_detach_cycle()
	if _valid_target(self):
		_queue_attach()


func _on_restore_cancelled() -> void:
	if not _sampled and _valid_target(self) and _valid_target(_bound_cycle) and _bound_cycle == cycle:
		_apply_sample(_bound_cycle.get_solar_elevation_deg(), _bound_cycle.get_sample_instant_usec())


func _on_visual_sample(instant_usec: int, _snap: bool) -> void:
	if Engine.is_editor_hint() or not _valid_target(self):
		return
	if not _valid_target(_bound_cycle) or _bound_cycle != cycle:
		rebind()
		return
	_apply_sample(_bound_cycle.get_solar_elevation_deg(), instant_usec)
#endregion

#region Public Methods
func get_night_blend() -> float:
	return _blend
#endregion

#region Private Methods
func _apply_sample(elevation: float, instant_usec: int) -> void:
	_sampled = true
	if not _valid_thresholds():
		_warn_once("night and fade thresholds must be finite and increasing")
		_release_toon()
		_release_mesh()
		_release_world()
		return
	_blend = _calculate_visibility(elevation)
	if is_instance_valid(_bound_toon) and _bound_toon != toon_sky:
		_release_toon()
	if _toon_configured:
		_release_mesh()
		_release_world()
		if target != null or world_environment != null:
			_warn_once("ToonSky takes precedence over mesh and standalone world bindings")
		if not _valid_target(toon_sky) or toon_sky.cycle != _bound_cycle:
			_release_toon()
			_warn_once("combined stars require an active ToonSky on the same cycle")
			return
		_bound_toon = toon_sky
		var stars: Dictionary[StringName, float] = _calculate_star_sample(instant_usec)
		stars[&"star_visibility"] = _blend
		_bound_toon._set_stars(get_instance_id(), _bound_cycle, stars)
		return
	_reconcile_material()
	if _material == null:
		return
	_write_uniform(_bound_parameter, _blend)
	if _optional_uniforms.is_empty():
		return
	var star_sample: Dictionary[StringName, float] = _calculate_star_sample(instant_usec)
	for uniform: StringName in _optional_uniforms:
		_write_uniform(uniform, star_sample[uniform])


func _calculate_star_sample(instant_usec: int) -> Dictionary[StringName, float]:
	var intensity: float = clampf(star_intensity, 0.0, 4.0) if is_finite(star_intensity) else 1.0
	var turn_days: float = clampf(rotation_period_days, 0.0, 365.0) if is_finite(rotation_period_days) else 0.0
	var strength: float = clampf(twinkle_strength, 0.0, 1.0) if is_finite(twinkle_strength) else 0.0
	var twinkle_seconds: float = clampf(twinkle_period_seconds, 1.0, 86400.0) if is_finite(twinkle_period_seconds) else 30.0
	var turn_usec: int = int(roundf(turn_days * float(Clock.USEC_PER_DAY)))
	var twinkle_usec: int = int(roundf(twinkle_seconds * float(Clock.USEC_PER_SECOND)))
	var rotation: float = TAU * _phase_at(instant_usec, turn_usec)
	var phase: float = _phase_at(instant_usec, twinkle_usec) if strength > 0.0 else 0.0
	return {_INTENSITY: intensity, _ROTATION: rotation, _TWINKLE_STRENGTH: strength, _TWINKLE_PHASE: phase}


func _valid_thresholds() -> bool:
	return is_finite(full_night_deg) and is_finite(fade_out_deg) and full_night_deg < fade_out_deg


func _calculate_visibility(elevation: float) -> float:
	return 1.0 - smoothstep(full_night_deg, fade_out_deg, elevation)


func _phase_at(instant_usec: int, period_usec: int) -> float:
	return float(posmod(instant_usec, period_usec)) / float(period_usec) if period_usec > 0 else 0.0


func _write_uniform(uniform: StringName, value: float) -> void:
	_write_material_uniform(_material, _sent_uniforms, uniform, value)


func _write_material_uniform(material: ShaderMaterial, sent: Dictionary[StringName, float], uniform: StringName, value: float) -> void:
	if not sent.has(uniform) or sent[uniform] != value:
		material.set_shader_parameter(uniform, value)
		sent[uniform] = value


func _reconcile_material() -> void:
	if _valid_target(_mesh) and _mesh == target and _owns(_mesh, _MESH_OWNER) and _mesh.material_override == _material and _material_matches():
		return
	_release_mesh()
	if _valid_target(target):
		var material: ShaderMaterial = target.material_override as ShaderMaterial
		if _supports_material(material, Shader.MODE_SPATIAL):
			if world_environment != null:
				_warn_once("the star mesh takes precedence over the standalone world binding")
			_release_world()
			if _available(target, _MESH_OWNER):
				_mesh = target
				_source_mesh_material = material
				_record_material(material.duplicate() as ShaderMaterial)
				_mesh.set_meta(_MESH_OWNER, get_instance_id())
				_mesh.material_override = _material
			return
		_warn_once("the star mesh shader must declare the blend as a float uniform", target.get_instance_id())
	_reconcile_world()


func _release_toon() -> void:
	if is_instance_valid(_bound_toon):
		_bound_toon._release_stars(get_instance_id())
	_bound_toon = null


func _release_mesh() -> void:
	if is_instance_valid(_mesh) and _owns(_mesh, _MESH_OWNER):
		if _mesh.material_override == _material:
			_mesh.material_override = _source_mesh_material
		_mesh.remove_meta(_MESH_OWNER)
	if _mesh != null or _source_mesh_material != null:
		_record_material(null)
	_mesh = null
	_source_mesh_material = null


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
	_bound_parameter = parameter
	_optional_uniforms = _get_optional_uniforms(_shader)
	_sent_uniforms.clear()


func _get_optional_uniforms(shader: Shader) -> Dictionary[StringName, bool]:
	var result: Dictionary[StringName, bool] = {}
	if shader == null or shader.get_mode() != Shader.MODE_SPATIAL:
		return result
	for uniform: Dictionary in shader.get_shader_uniform_list():
		var uniform_name: StringName = StringName(uniform["name"])
		if uniform_name != parameter and uniform["type"] == TYPE_FLOAT \
			and uniform_name in [_INTENSITY, _ROTATION, _TWINKLE_STRENGTH, _TWINKLE_PHASE]:
			result[uniform_name] = true
	return result


func _material_matches() -> bool:
	return _material != null and _shader != null and _material.shader == _shader and _shader.code == _shader_code and _bound_parameter == parameter


func _supports_material(material: ShaderMaterial, shader_mode: Shader.Mode) -> bool:
	if material == null or material.shader == null or material.shader.get_mode() != shader_mode:
		return false
	for uniform: Dictionary in material.shader.get_shader_uniform_list():
		if StringName(uniform["name"]) == parameter and uniform["type"] == TYPE_FLOAT:
			return true
	return false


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
		push_warning("NightSky: %s." % message)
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
		warnings.append("Assign a DayNightCycle for star samples.")
	if not _valid_thresholds():
		warnings.append("Set finite, increasing full-night and fade-out thresholds.")
	if _toon_configured:
		if not is_instance_valid(toon_sky) or toon_sky.cycle != cycle:
			warnings.append("Assign a ToonSky using the same cycle for combined stars.")
		elif is_instance_valid(target) or is_instance_valid(world_environment):
			warnings.append("Combined ToonSky stars take precedence over the mesh and standalone sky bindings.")
		if is_instance_valid(cycle) and cycle.preview_enabled and is_instance_valid(toon_sky) and toon_sky.world_environment != cycle.world_environment:
			warnings.append("Map the combined ToonSky to the cycle's WorldEnvironment for preview.")
	elif is_instance_valid(target) and not _supports_material(target.material_override as ShaderMaterial, Shader.MODE_SPATIAL):
		warnings.append("Give the star mesh a spatial shader override with the configured float blend uniform.")
	elif is_instance_valid(cycle) and cycle.preview_enabled and (not is_instance_valid(target) or not cycle.preview_geometry.has(target)):
		warnings.append("Map the star mesh in Preview Geometry or assign a mapped ToonSky for preview.")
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
		_release_preview_toon()
		_release_preview_mesh()


func _on_preview_sample(instant_usec: int) -> void:
	if not Engine.is_editor_hint() or not _valid_target(self) or not is_instance_valid(_preview_cycle) or _preview_cycle != cycle:
		return
	update_configuration_warnings()
	if not _valid_thresholds():
		_release_preview_toon()
		_release_preview_mesh()
		return
	var visibility: float = _calculate_visibility(_preview_cycle._get_preview_sample()[&"solar_elevation"])
	if _preview_toon != toon_sky:
		_release_preview_toon()
	if _toon_configured:
		_release_preview_mesh()
		if _valid_target(toon_sky) and toon_sky.cycle == _preview_cycle:
			_preview_toon = toon_sky
			var stars: Dictionary[StringName, float] = _calculate_star_sample(instant_usec)
			stars[&"star_visibility"] = visibility
			_preview_toon._set_preview_stars(get_instance_id(), _preview_cycle, stars)
		return
	var mesh: MeshInstance3D = _preview_cycle._get_preview_clone(target) as MeshInstance3D
	if not _valid_target(mesh):
		_release_preview_mesh()
		return
	if mesh != _preview_mesh or not _preview_mesh_matches():
		_release_preview_mesh()
		var source: ShaderMaterial = mesh.material_override as ShaderMaterial
		if not _supports_material(source, Shader.MODE_SPATIAL) or not _available(mesh, _MESH_OWNER):
			return
		_preview_mesh = mesh
		_preview_source = source
		_preview_material = source.duplicate() as ShaderMaterial
		_preview_parameter = parameter
		_preview_shader_code = source.shader.code
		_preview_uniforms = _get_optional_uniforms(source.shader)
		mesh.set_meta(_MESH_OWNER, get_instance_id())
		mesh.material_override = _preview_material
	_write_material_uniform(_preview_material, _preview_sent, parameter, visibility)
	if not _preview_uniforms.is_empty():
		var stars: Dictionary[StringName, float] = _calculate_star_sample(instant_usec)
		for uniform: StringName in _preview_uniforms:
			_write_material_uniform(_preview_material, _preview_sent, uniform, stars[uniform])


func _preview_mesh_matches() -> bool:
	return _valid_target(_preview_mesh) and _owns(_preview_mesh, _MESH_OWNER) and _preview_mesh.material_override == _preview_material \
		and _preview_parameter == parameter and _preview_material.shader.code == _preview_shader_code


func _release_preview_mesh() -> void:
	if is_instance_valid(_preview_mesh) and _owns(_preview_mesh, _MESH_OWNER):
		if _preview_mesh.material_override == _preview_material:
			_preview_mesh.material_override = _preview_source
		_preview_mesh.remove_meta(_MESH_OWNER)
	_preview_mesh = null
	_preview_source = null
	_preview_material = null
	_preview_sent.clear()
	_preview_uniforms.clear()


func _release_preview_toon() -> void:
	if is_instance_valid(_preview_toon):
		_preview_toon._release_preview_stars(get_instance_id())
	_preview_toon = null
#endregion
