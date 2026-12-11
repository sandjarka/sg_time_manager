shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never, shadows_disabled, fog_disabled;

uniform float night_blend : hint_range(0.0, 1.0) = 0.0;
uniform float star_density : hint_range(20.0, 300.0) = 140.0;
uniform float star_intensity : hint_range(0.0, 4.0) = 1.0;
uniform float star_rotation = 0.0;
uniform float star_twinkle_strength : hint_range(0.0, 1.0) = 0.0;
uniform float star_twinkle_phase : hint_range(0.0, 1.0) = 0.0;
varying vec3 local_direction;

#include "res://addons/sg_time_manager/shaders/stars.gdshaderinc"

void vertex() {
	local_direction = VERTEX;
}

void fragment() {
	vec3 dir = normalize(local_direction);
	float stars = time_manager_star_mask(dir, star_density, star_rotation, star_twinkle_strength, star_twinkle_phase);
	ALBEDO = vec3(0.85, 0.91, 1.0) * star_intensity;
	ALPHA = clamp(stars * night_blend * star_intensity, 0.0, 1.0);
}
