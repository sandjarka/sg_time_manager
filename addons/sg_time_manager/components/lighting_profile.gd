@tool
class_name LightingProfile
extends Resource
## Reusable, read-only inputs for DayNightCycle. Curves and gradients use native interpolation.
## Optional empty resources use the matching scalar or color blend.

const TWILIGHT_START_DEG: float = -6.8921026
const TWILIGHT_END_DEG: float = 12.709032
const MOON_VISIBLE_BELOW_DEG: float = -2.0
const MOON_FULL_ABOVE_DEG: float = 5.0

@export_group("Sun")
## Base energy multiplier. The curve returns a [0, 1] factor at normalized solar height.
@export_range(0.0, 100.0, 0.01) var sun_energy: float = 1.2
@export var sun_energy_curve: Curve = null
@export var sun_day_color: Color = Color(1.0, 0.95, 0.85)
@export var sun_twilight_color: Color = Color(1.0, 0.42, 0.18)
## Samples normalized solar height. Falls back to a smooth twilight-to-day blend.
@export var sun_color_gradient: Gradient = null
## Lower and upper solar elevation in degrees. The daylight ramp uses their sine values.
@export_range(-90.0, 90.0, 0.01) var twilight_start_deg: float = TWILIGHT_START_DEG
@export_range(-90.0, 90.0, 0.01) var twilight_end_deg: float = TWILIGHT_END_DEG

@export_group("Moon")
## Base energy multiplier. The curve returns a [0, 1] factor at normalized lunar height.
@export_range(0.0, 100.0, 0.01) var moon_energy: float = 0.15
@export var moon_energy_curve: Curve = null
@export var moon_color: Color = Color(0.52, 0.66, 1.0)
## Samples normalized lunar height. Falls back to moon_color.
@export var moon_color_gradient: Gradient = null
## Endpoints of the horizon visibility ramp in degrees.
@export_range(-90.0, 90.0, 0.01) var moon_visible_below_deg: float = MOON_VISIBLE_BELOW_DEG
@export_range(-90.0, 90.0, 0.01) var moon_full_above_deg: float = MOON_FULL_ABOVE_DEG
@export_range(0.0, 1.0, 0.01) var moon_daylight_suppression: float = 1.0

@export_group("Ambient")
## Energy in [0, 16]. The curve gives an absolute value at the daylight coefficient.
@export_range(0.0, 16.0, 0.01) var day_ambient_energy: float = 0.7
@export_range(0.0, 16.0, 0.01) var night_ambient_energy: float = 0.2
@export var ambient_energy_curve: Curve = null
@export var day_ambient_color: Color = Color(0.75, 0.83, 1.0)
@export var night_ambient_color: Color = Color(0.10, 0.14, 0.27)
## Samples the daylight coefficient. Both channels otherwise blend linearly from night to day.
@export var ambient_color_gradient: Gradient = null

@export_group("Fog")
## Environment density in [0, 1]. The curve gives an absolute value at the sky blend.
@export_range(0.0, 1.0, 0.0001) var day_fog_density: float = 0.002
@export_range(0.0, 1.0, 0.0001) var night_fog_density: float = 0.005
@export var fog_density_curve: Curve = null
@export var day_fog_color: Color = Color(0.68, 0.78, 0.92)
@export var night_fog_color: Color = Color(0.08, 0.10, 0.19)
## Samples the sky blend. Both channels otherwise blend linearly from night to day.
@export var fog_color_gradient: Gradient = null

@export_group("Exposure")
@export var manage_exposure: bool = false
## Practical camera multiplier. The curve gives an absolute value at the daylight coefficient.
@export_range(0.01, 16.0, 0.01) var exposure_multiplier: float = 1.0
@export var exposure_curve: Curve = null


## Validates the authored values and nested points without changing the Resources.
func validate() -> Error:
	if not _valid_elevation_pair(twilight_start_deg, twilight_end_deg) \
		or not _valid_elevation_pair(moon_visible_below_deg, moon_full_above_deg) \
		or not _in_range(sun_energy, 0.0, 100.0) \
		or not _in_range(moon_energy, 0.0, 100.0) \
		or not _in_range(moon_daylight_suppression, 0.0, 1.0) \
		or not _in_range(day_ambient_energy, 0.0, 16.0) \
		or not _in_range(night_ambient_energy, 0.0, 16.0) \
		or not _in_range(day_fog_density, 0.0, 1.0) \
		or not _in_range(night_fog_density, 0.0, 1.0) \
		or not _in_range(exposure_multiplier, 0.01, 16.0):
		return ERR_INVALID_PARAMETER
	for color: Color in [sun_day_color, sun_twilight_color, moon_color, day_ambient_color,
			night_ambient_color, day_fog_color, night_fog_color]:
		if not _valid_color(color):
			return ERR_INVALID_PARAMETER
	for gradient: Gradient in [sun_color_gradient, moon_color_gradient, ambient_color_gradient, fog_color_gradient]:
		if not _valid_gradient(gradient):
			return ERR_INVALID_PARAMETER
	if not _valid_curve(sun_energy_curve, 0.0, 1.0) \
		or not _valid_curve(moon_energy_curve, 0.0, 1.0) \
		or not _valid_curve(ambient_energy_curve, 0.0, 16.0) \
		or not _valid_curve(fog_density_curve, 0.0, 1.0) \
		or not _valid_curve(exposure_curve, 0.01, 16.0):
		return ERR_INVALID_PARAMETER
	return OK


static func _in_range(value: float, lower: float, upper: float) -> bool:
	return is_finite(value) and value >= lower and value <= upper


static func _valid_elevation_pair(lower: float, upper: float) -> bool:
	return _in_range(lower, -90.0, 90.0) and _in_range(upper, -90.0, 90.0) and lower < upper


static func _valid_color(color: Color) -> bool:
	return _in_range(color.r, 0.0, 16.0) and _in_range(color.g, 0.0, 16.0) \
		and _in_range(color.b, 0.0, 16.0) and _in_range(color.a, 0.0, 1.0)


static func _has_normalized_domain(curve: Curve) -> bool:
	return curve.min_domain == 0.0 and curve.max_domain == 1.0


static func _valid_curve(curve: Curve, lower: float, upper: float) -> bool:
	if curve == null or curve.point_count == 0:
		return true
	if not _has_normalized_domain(curve):
		return false
	# Curve positions use Vector2 precision, including values authored at the output bounds.
	var value_bounds: Vector2 = Vector2(lower, upper)
	var previous: float = -1.0
	for index: int in range(curve.point_count):
		var point: Vector2 = curve.get_point_position(index)
		if not _in_range(point.x, 0.0, 1.0) or point.x <= previous or not _in_range(point.y, value_bounds.x, value_bounds.y) \
			or not is_finite(curve.get_point_left_tangent(index)) or not is_finite(curve.get_point_right_tangent(index)):
			return false
		previous = point.x
	return true


static func _valid_gradient(gradient: Gradient) -> bool:
	if gradient == null:
		return true
	var previous: float = -1.0
	for index: int in range(gradient.get_point_count()):
		var offset: float = gradient.get_offset(index)
		if not _in_range(offset, 0.0, 1.0) or offset < previous or not _valid_color(gradient.get_color(index)):
			return false
		previous = offset
	return true
