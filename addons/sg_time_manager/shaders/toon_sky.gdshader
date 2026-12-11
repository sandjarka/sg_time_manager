shader_type sky;

uniform float night_weight : hint_range(0.0, 1.0) = 0.0;
uniform float dusk_weight : hint_range(0.0, 1.0) = 0.0;
uniform float day_weight : hint_range(0.0, 1.0) = 1.0;
uniform vec4 day_zenith : source_color = vec4(0.14, 0.42, 0.78, 1.0);
uniform vec4 day_horizon : source_color = vec4(0.65, 0.83, 0.95, 1.0);
uniform vec4 dusk_zenith : source_color = vec4(0.16, 0.18, 0.43, 1.0);
uniform vec4 dusk_horizon : source_color = vec4(1.0, 0.39, 0.18, 1.0);
uniform vec4 night_zenith : source_color = vec4(0.008, 0.014, 0.04, 1.0);
uniform vec4 night_horizon : source_color = vec4(0.05, 0.07, 0.14, 1.0);
uniform bool use_zenith_gradient = false;
uniform bool use_horizon_gradient = false;
uniform vec4 sampled_zenith : source_color;
uniform vec4 sampled_horizon : source_color;
uniform bool show_sun_disc = false;
uniform vec3 sun_direction = vec3(1.0, 0.0, 0.0);
uniform vec4 sun_disc_color : source_color = vec4(1.0);
uniform bool show_moon_disc = false;
uniform vec3 moon_direction = vec3(-1.0, 0.0, 0.0);
uniform float moon_phase : hint_range(0.0, 1.0) = 0.0;
uniform float moon_visibility : hint_range(0.0, 1.0) = 0.0;
uniform vec4 moon_disc_color : source_color = vec4(0.52, 0.66, 1.0, 1.0);
uniform float star_visibility : hint_range(0.0, 1.0) = 0.0;
uniform float star_intensity : hint_range(0.0, 4.0) = 1.0;
uniform float star_rotation = 0.0;
uniform float star_twinkle_strength : hint_range(0.0, 1.0) = 0.0;
uniform float star_twinkle_phase : hint_range(0.0, 1.0) = 0.0;

#include "res://addons/sg_time_manager/shaders/stars.gdshaderinc"

float time_manager_moon_disc(vec3 direction) {
	const float radius = 0.04;
	if (dot(direction, moon_direction) < 1.0 - radius * radius || moon_phase == 0.0) {
		return 0.0;
	}
	vec3 pole = abs(moon_direction.y) > 0.98 ? vec3(0.0, 0.0, -1.0) : vec3(0.0, 1.0, 0.0);
	vec3 tangent = normalize(cross(pole, moon_direction));
	vec3 bitangent = cross(moon_direction, tangent);
	vec2 disk = vec2(dot(direction, tangent), dot(direction, bitangent)) / radius;
	float radius_squared = dot(disk, disk);
	vec3 normal = vec3(disk, sqrt(max(0.0, 1.0 - radius_squared)));
	float phase_angle = TAU * moon_phase;
	vec3 incoming = vec3(sin(phase_angle), 0.0, -cos(phase_angle));
	float lit = smoothstep(-0.02, 0.02, dot(normal, incoming));
	return lit * (1.0 - smoothstep(0.90, 1.0, radius_squared)) * moon_visibility;
}

void sky() {
	float height = pow(clamp(EYEDIR.y, 0.0, 1.0), 0.45);
	vec3 horizon = night_horizon.rgb * night_weight + dusk_horizon.rgb * dusk_weight + day_horizon.rgb * day_weight;
	vec3 zenith = night_zenith.rgb * night_weight + dusk_zenith.rgb * dusk_weight + day_zenith.rgb * day_weight;
	if (use_horizon_gradient) {
		horizon = sampled_horizon.rgb;
	}
	if (use_zenith_gradient) {
		zenith = sampled_zenith.rgb;
	}
	COLOR = mix(horizon, zenith, height);
	if (!AT_CUBEMAP_PASS) {
		if (show_sun_disc) {
			float disc = smoothstep(0.9994, 0.9998, dot(EYEDIR, sun_direction));
			COLOR += sun_disc_color.rgb * disc * (day_weight + dusk_weight) * 2.0;
		}
		if (show_moon_disc && moon_visibility > 0.0) {
			COLOR += moon_disc_color.rgb * time_manager_moon_disc(EYEDIR);
		}
		if (star_visibility > 0.0 && star_intensity > 0.0) {
			float stars = time_manager_star_mask(EYEDIR, 140.0, star_rotation, star_twinkle_strength, star_twinkle_phase);
			COLOR += vec3(0.85, 0.91, 1.0) * stars * star_intensity * star_visibility;
		}
	}
}
