float time_manager_star_hash(vec3 cell) {
	return fract(sin(dot(cell, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

float time_manager_star_mask(vec3 direction, float density, float rotation, float twinkle_strength, float twinkle_phase) {
	float horizon = smoothstep(0.0, 0.12, direction.y);
	if (horizon == 0.0) {
		return 0.0;
	}
	vec3 pattern_direction = direction;
	if (rotation != 0.0) {
		float cosine = cos(rotation);
		float sine = sin(rotation);
		pattern_direction.xz = vec2(cosine * direction.x - sine * direction.z, sine * direction.x + cosine * direction.z);
	}
	vec3 cell = pattern_direction * density;
	float seed = time_manager_star_hash(floor(cell));
	float point = 1.0 - smoothstep(0.08, 0.22, length(fract(cell) - vec3(0.5)));
	float twinkle = 1.0;
	if (twinkle_strength > 0.0) {
		twinkle = mix(1.0, 0.75 + 0.25 * sin(TAU * (twinkle_phase + seed)), twinkle_strength);
	}
	return point * step(0.84, seed) * horizon * twinkle;
}
