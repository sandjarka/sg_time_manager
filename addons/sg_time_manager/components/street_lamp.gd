@tool
class_name StreetLamp
extends Node
## Drives a group of lights and an optional emissive surface using solar elevation.

#region Exported Properties
@export var cycle: DayNightCycle:
	set(value):
		cycle = value
		_editor_binding_changed()
@export var lights: Array[Light3D] = []:
	set(value):
		lights = value
		_editor_binding_changed()
@export var emissive_mesh: MeshInstance3D:
	set(value):
		emissive_mesh = value
		_editor_binding_changed()
@export var full_night_deg: float = -5.0:
	set(value):
		full_night_deg = value
		_editor_binding_changed()
@export var off_deg: float = 1.0:
	set(value):
		off_deg = value
		_editor_binding_changed()
@export_range(0.0, 100.0, 0.01, "or_greater") var night_energy: float = 2.0:
	set(value):
		night_energy = value
		_editor_binding_changed()
@export var emission_color: Color = Color(1.0, 0.65, 0.2):
	set(value):
		emission_color = value
		_editor_binding_changed()
@export_range(0.0, 20.0) var emission_energy: float = 2.0:
	set(value):
		emission_energy = value
		_editor_binding_changed()
@export var use_hysteresis: bool = false:
	set(value):
		use_hysteresis = value
		_editor_binding_changed()
@export_range(-90.0, 90.0, 0.1) var turn_on_deg: float = -3.0:
	set(value):
		turn_on_deg = value
		_editor_binding_changed()
@export_range(-90.0, 90.0, 0.1) var turn_off_deg: float = 0.0:
	set(value):
		turn_off_deg = value
		_editor_binding_changed()
@export_range(0.0, 3600.0, 0.1) var fade_game_seconds: float = 120.0
@export var intensity_curve: Curve = null:
	set(value):
		intensity_curve = value
		_editor_binding_changed()
@export_range(0, 127, 1) var emission_surface_index: int = 0:
	set(value):
		emission_surface_index = value
		_editor_binding_changed()
#endregion

#region Constants
const Clock = preload("res://addons/sg_time_manager/core/time_manager.gd")
const _ENERGY_OWNER: StringName = &"_time_manager_light_energy_owner"
const _EMISSION_OWNER: StringName = &"_time_manager_emission_owner"
#endregion

#region Private Properties
var _bound_cycle: DayNightCycle
var _waiting_cycle: DayNightCycle
var _attach_generation: int = 0
var _sampled: bool = false
var _warned: Dictionary[String, bool] = {}
var _mesh: MeshInstance3D
var _mesh_resource: Mesh
var _source_material: Material
var _material: StandardMaterial3D
var _uses_surface: bool = false
var _surface_index: int = -1
var _material_slot: StringName
var _energies: Dictionary[int, PackedFloat64Array] = {}
var _blend: float = 0.0
var _latch_valid: bool = false
var _lamp_on: bool = false
var _fade_start_gain: float = 0.0
var _fade_start_usec: int = 0
var _fade_duration_usec: int = 0
var _gain_curve: Curve
var _has_mapped_gain: bool = false
var _last_gain: float = 0.0
var _last_mapped_gain: float = 0.0
var _preview_cycle: DayNightCycle
var _preview_energies: Dictionary[int, PackedFloat64Array] = {}
var _preview_mesh: MeshInstance3D
var _preview_source: Material
var _preview_material: StandardMaterial3D
var _preview_surface: int = -1
var _preview_slot: StringName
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
		_apply_sample(_bound_cycle.get_solar_elevation_deg(), _bound_cycle.get_sample_instant_usec(), true)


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
	_latch_valid = false
	_disconnect_gain_curve()
	_release_bindings()


func _on_cycle_exiting() -> void:
	_detach_cycle()
	if _valid_target(self):
		_queue_attach()


func _on_restore_cancelled() -> void:
	if not _sampled and _valid_target(self) and _valid_target(_bound_cycle) and _bound_cycle == cycle:
		_apply_sample(_bound_cycle.get_solar_elevation_deg(), _bound_cycle.get_sample_instant_usec(), true)


func _on_visual_sample(instant_usec: int, snap: bool) -> void:
	if Engine.is_editor_hint() or not _valid_target(self):
		return
	if not _valid_target(_bound_cycle) or _bound_cycle != cycle:
		rebind()
		return
	_apply_sample(_bound_cycle.get_solar_elevation_deg(), instant_usec, snap)
#endregion

#region Public Methods
func get_lighting_blend() -> float:
	return _blend
#endregion

#region Private Methods
func _apply_sample(elevation: float, instant_usec: int, snap: bool) -> void:
	_sampled = true
	if not _valid_thresholds():
		_warn_once("the active lamp thresholds must be finite and increasing")
		_latch_valid = false
		_release_bindings()
		return
	_blend = _map_gain(_evaluate_gain(elevation, instant_usec, snap))
	_reconcile_material()
	var active: Dictionary[int, Light3D] = {}
	for light: Light3D in lights:
		if _valid_target(light):
			active[light.get_instance_id()] = light
	for id: int in _energies.keys():
		if not active.has(id) or not _owns(active[id], _ENERGY_OWNER):
			_release_energy(id)
	for id: int in active:
		_apply_energy(active[id])
	if _material != null:
		_apply_emission(_material, _blend)


func _valid_thresholds() -> bool:
	if use_hysteresis:
		return LightingProfile._valid_elevation_pair(turn_on_deg, turn_off_deg)
	return is_finite(full_night_deg) and is_finite(off_deg) and full_night_deg < off_deg


func _snap_gain(elevation: float) -> float:
	if use_hysteresis:
		return 1.0 if elevation <= (turn_on_deg + turn_off_deg) * 0.5 else 0.0
	return 1.0 - smoothstep(full_night_deg, off_deg, elevation)


func _evaluate_gain(elevation: float, instant_usec: int, snap: bool) -> float:
	if not use_hysteresis:
		_latch_valid = false
		return _snap_gain(elevation)
	if snap or not _latch_valid:
		var gain: float = _snap_gain(elevation)
		_lamp_on = gain > 0.0
		_latch_valid = true
		_fade_duration_usec = 0
		return gain

	var next_on: bool = _lamp_on
	if elevation <= turn_on_deg:
		next_on = true
	elif elevation >= turn_off_deg:
		next_on = false
	if next_on != _lamp_on:
		_fade_start_gain = _fade_gain(instant_usec)
		_fade_start_usec = instant_usec
		var seconds: float = clampf(fade_game_seconds, 0.0, 3600.0) if is_finite(fade_game_seconds) else 120.0
		_fade_duration_usec = int(roundf(seconds * float(Clock.USEC_PER_SECOND)))
		_lamp_on = next_on
	return _fade_gain(instant_usec)


func _fade_gain(instant_usec: int) -> float:
	var terminal: float = 1.0 if _lamp_on else 0.0
	if _fade_duration_usec == 0:
		return terminal
	var elapsed: int = clampi(instant_usec - _fade_start_usec, 0, _fade_duration_usec)
	var progress: float = float(elapsed) / float(_fade_duration_usec)
	return lerpf(_fade_start_gain, terminal, smoothstep(0.0, 1.0, progress))


func _map_gain(gain: float) -> float:
	if intensity_curve != _gain_curve:
		_disconnect_gain_curve()
		_gain_curve = intensity_curve
		if _gain_curve != null:
			_gain_curve.changed.connect(_invalidate_gain)
	if not _has_mapped_gain or _last_gain != gain:
		_last_gain = gain
		_last_mapped_gain = _sample_intensity(gain)
		_has_mapped_gain = true
	return _last_mapped_gain


func _invalidate_gain() -> void:
	_has_mapped_gain = false


func _disconnect_gain_curve() -> void:
	if _gain_curve != null:
		_gain_curve.changed.disconnect(_invalidate_gain)
	_gain_curve = null
	_has_mapped_gain = false


func _sample_intensity(gain: float) -> float:
	if intensity_curve == null or intensity_curve.point_count == 0:
		return gain
	if LightingProfile._has_normalized_domain(intensity_curve):
		var result: float = intensity_curve.get_point_position(0).y if intensity_curve.point_count == 1 else intensity_curve.sample(gain)
		if is_finite(result):
			return clampf(result, 0.0, 1.0)
	_warn_once("the intensity curve requires a normalized domain and finite values")
	return gain


func _apply_emission(material: StandardMaterial3D, gain: float) -> void:
	if not material.emission_enabled:
		material.emission_enabled = true
	if material.emission != emission_color:
		material.emission = emission_color
	var energy: float = maxf(0.0, emission_energy) * gain
	if not is_equal_approx(material.emission_energy_multiplier, energy):
		material.emission_energy_multiplier = energy


func _apply_energy(light: Light3D) -> void:
	var id: int = light.get_instance_id()
	if not _energies.has(id):
		if not _available(light, _ENERGY_OWNER):
			return
		light.set_meta(_ENERGY_OWNER, get_instance_id())
		_energies[id] = PackedFloat64Array([light.light_energy, light.light_energy])
	var energy: float = maxf(0.0, night_energy) * _blend
	if not is_equal_approx(light.light_energy, energy):
		light.light_energy = energy
	var values: PackedFloat64Array = _energies[id]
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


func _reconcile_material() -> void:
	if _valid_target(_mesh) and _mesh == emissive_mesh and _owns(_mesh, _material_slot):
		if _uses_surface and _surface_index == emission_surface_index and _mesh.material_override == null \
			and _mesh.mesh == _mesh_resource and _has_surface(_mesh, _surface_index) and _mesh.get_surface_override_material(_surface_index) == _material:
			return
		if not _uses_surface and _mesh.material_override == _material:
			return
	_release_material()
	if not _valid_target(emissive_mesh):
		return
	var surface: bool = emissive_mesh.material_override == null
	if surface and not _has_surface(emissive_mesh, emission_surface_index):
		_warn_once("the selected emission surface is out of range", emissive_mesh.get_instance_id())
		return
	var material: Material = emissive_mesh.get_active_material(emission_surface_index) if surface else emissive_mesh.material_override
	if not material is StandardMaterial3D:
		_warn_once("the effective emission material must be a StandardMaterial3D", emissive_mesh.get_instance_id())
		return
	var slot: StringName = _surface_slot(emission_surface_index) if surface else _EMISSION_OWNER
	if not _available(emissive_mesh, slot):
		return
	_mesh = emissive_mesh
	_mesh_resource = _mesh.mesh
	_uses_surface = surface
	_surface_index = emission_surface_index if surface else -1
	_material_slot = slot
	_source_material = _mesh.get_surface_override_material(_surface_index) if surface else _mesh.material_override
	_material = material.duplicate() as StandardMaterial3D
	_mesh.set_meta(_material_slot, get_instance_id())
	if surface:
		_mesh.set_surface_override_material(_surface_index, _material)
	else:
		_mesh.material_override = _material


func _release_bindings() -> void:
	_release_material()
	for id: int in _energies.keys():
		_release_energy(id)


func _release_material() -> void:
	if is_instance_valid(_mesh) and _owns(_mesh, _material_slot):
		if _uses_surface:
			if _has_surface(_mesh, _surface_index) and _mesh.get_surface_override_material(_surface_index) == _material:
				_mesh.set_surface_override_material(_surface_index, _source_material if _mesh.mesh == _mesh_resource else null)
		elif _mesh.material_override == _material:
			_mesh.material_override = _source_material
		_mesh.remove_meta(_material_slot)
	_mesh = null
	_mesh_resource = null
	_source_material = null
	_material = null


func _has_surface(node: MeshInstance3D, index: int) -> bool:
	return node.mesh != null and index >= 0 and index <= 127 and node.mesh.get_surface_count() > index


func _surface_slot(index: int) -> StringName:
	return StringName("%s_%d" % [_EMISSION_OWNER, index])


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
		push_warning("StreetLamp: %s." % message)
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
		warnings.append("Assign a DayNightCycle for lamp samples.")
	if not _valid_thresholds():
		warnings.append("Set finite, increasing thresholds for the active lamp mode.")
	if is_instance_valid(emissive_mesh):
		var current: Material = emissive_mesh.material_override
		if current == null and _has_surface(emissive_mesh, emission_surface_index):
			current = emissive_mesh.get_active_material(emission_surface_index)
		if not current is StandardMaterial3D:
			warnings.append("Assign a StandardMaterial3D mesh override or select a surface with that material.")
	if is_instance_valid(cycle) and cycle.preview_enabled:
		for light: Light3D in lights:
			if is_instance_valid(light) and not cycle.preview_lights.has(light):
				warnings.append("Include the lamp lights in the cycle's Preview Lights list.")
				break
		if is_instance_valid(emissive_mesh) and not cycle.preview_geometry.has(emissive_mesh):
			warnings.append("Include the emission mesh in the cycle's Preview Geometry list.")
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
		_release_preview_bindings()


func _on_preview_sample(_instant_usec: int) -> void:
	if not Engine.is_editor_hint() or not _valid_target(self) or not is_instance_valid(_preview_cycle) or _preview_cycle != cycle:
		return
	update_configuration_warnings()
	if not _valid_thresholds():
		_release_preview_bindings()
		return
	var gain: float = _sample_intensity(_snap_gain(_preview_cycle._get_preview_sample()[&"solar_elevation"]))
	var active: Dictionary[int, Light3D] = {}
	for source: Light3D in lights:
		var clone: Light3D = _preview_cycle._get_preview_clone(source) as Light3D
		if clone != null:
			active[clone.get_instance_id()] = clone
	for id: int in _preview_energies.keys():
		if not active.has(id) or not _owns(active[id], _ENERGY_OWNER):
			_release_preview_energy(id)
	for id: int in active:
		var light: Light3D = active[id]
		if not _preview_energies.has(id):
			if not _available(light, _ENERGY_OWNER):
				continue
			light.set_meta(_ENERGY_OWNER, get_instance_id())
			_preview_energies[id] = PackedFloat64Array([light.light_energy, light.light_energy])
		var values: PackedFloat64Array = _preview_energies[id]
		var energy: float = maxf(0.0, night_energy) * gain
		if not is_equal_approx(light.light_energy, energy):
			light.light_energy = energy
		values[1] = light.light_energy
		_preview_energies[id] = values
	_reconcile_preview_material(_preview_cycle._get_preview_clone(emissive_mesh) as MeshInstance3D)
	if _preview_material != null:
		_apply_emission(_preview_material, gain)


func _reconcile_preview_material(mesh: MeshInstance3D) -> void:
	var surface: int = emission_surface_index if _valid_target(mesh) and mesh.material_override == null else -1
	if mesh == _preview_mesh and surface == _preview_surface and _preview_material_matches():
		return
	_release_preview_material()
	if not _valid_target(mesh) or (surface >= 0 and not _has_surface(mesh, surface)):
		return
	var source: Material = mesh.get_active_material(surface) if surface >= 0 else mesh.material_override
	if not source is StandardMaterial3D:
		return
	var slot: StringName = _surface_slot(surface) if surface >= 0 else _EMISSION_OWNER
	if not _available(mesh, slot):
		return
	_preview_mesh = mesh
	_preview_source = mesh.get_surface_override_material(surface) if surface >= 0 else mesh.material_override
	_preview_material = source.duplicate() as StandardMaterial3D
	_preview_surface = surface
	_preview_slot = slot
	mesh.set_meta(slot, get_instance_id())
	if surface >= 0:
		mesh.set_surface_override_material(surface, _preview_material)
	else:
		mesh.material_override = _preview_material


func _preview_material_matches() -> bool:
	if not _valid_target(_preview_mesh) or not _owns(_preview_mesh, _preview_slot):
		return false
	if _preview_surface >= 0:
		return _has_surface(_preview_mesh, _preview_surface) and _preview_mesh.get_surface_override_material(_preview_surface) == _preview_material
	return _preview_mesh.material_override == _preview_material


func _release_preview_material() -> void:
	if _preview_material_matches():
		if _preview_surface >= 0:
			_preview_mesh.set_surface_override_material(_preview_surface, _preview_source)
		else:
			_preview_mesh.material_override = _preview_source
	if is_instance_valid(_preview_mesh) and _owns(_preview_mesh, _preview_slot):
		_preview_mesh.remove_meta(_preview_slot)
	_preview_mesh = null
	_preview_source = null
	_preview_material = null
	_preview_surface = -1


func _release_preview_energy(id: int) -> void:
	var light: Light3D = instance_from_id(id) as Light3D
	var values: PackedFloat64Array = _preview_energies[id]
	if is_instance_valid(light) and _owns(light, _ENERGY_OWNER):
		if light.light_energy == values[1]:
			light.light_energy = values[0]
		light.remove_meta(_ENERGY_OWNER)
	_preview_energies.erase(id)


func _release_preview_bindings() -> void:
	_release_preview_material()
	for id: int in _preview_energies.keys():
		_release_preview_energy(id)
#endregion
