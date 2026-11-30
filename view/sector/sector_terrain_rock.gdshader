shader_type spatial;
render_mode cull_back;

uniform bool debris = false;
uniform vec3 fleet_focus;
uniform float fleet_clearance = 0.0;

varying vec3 world_position;
varying float fleet_visibility;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	fleet_visibility = 1.0;
	if (fleet_clearance > 0.0) {
		vec3 to_fleet = fleet_focus - CAMERA_POSITION_WORLD;
		float fleet_depth = max(length(to_fleet), 0.001);
		vec3 axis = to_fleet / fleet_depth;
		vec3 to_rock = MODEL_MATRIX[3].xyz - CAMERA_POSITION_WORLD;
		float depth = dot(to_rock, axis);
		float radius = 0.65 * max(length(MODEL_MATRIX[0].xyz),
			max(length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz)));
		float aperture = fleet_clearance * clamp(depth / fleet_depth, 0.0, 1.0);
		float from_axis = length(to_rock - depth * axis);
		float overlap = 1.0 - smoothstep(aperture * 0.72 + radius * 0.65,
			aperture * 1.18 + radius * 0.90 + 0.001, from_axis);
		float in_front = (1.0 - smoothstep(fleet_depth - radius * 0.2,
			fleet_depth + radius * 0.5, depth)) * smoothstep(-radius, 0.0, depth);
		fleet_visibility -= overlap * in_front;
	}
}

void fragment() {
	vec3 to_surface = world_position - CAMERA_POSITION_WORLD;
	float distance_to_surface = length(to_surface);
	float coverage;
	if (debris) {
		coverage = smoothstep(1.5, 5.0, distance_to_surface)
			* (1.0 - smoothstep(340.0, 580.0, distance_to_surface));
	} else {
		coverage = smoothstep(4.0, 13.0, distance_to_surface);
	}

	coverage *= fleet_visibility;

	if (coverage < 1.0) {
		float dither = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
		if (coverage <= dither) {
			discard;
		}
	}
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.95;
	SPECULAR = 0.35;
}
