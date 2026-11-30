shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D sector_gas : source_color, filter_linear, repeat_disable;
uniform sampler2D scene_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler3D turbulence : filter_linear, repeat_enable;
uniform vec2 sector_origin;
uniform vec2 sector_size;
uniform vec3 world_offset;
uniform vec3 world_scale = vec3(1.0);

const float HALF_HEIGHT = 355.0;
const float MAX_PATH = 540.0;
const int STEPS = 22;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

vec3 unproject(vec2 uv, float depth, mat4 inverse_projection) {
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		vec3 ndc = vec3(uv, depth) * 2.0 - 1.0;
	#else
		vec3 ndc = vec3(uv * 2.0 - 1.0, depth);
	#endif
	vec4 point = inverse_projection * vec4(ndc, 1.0);
	return point.xyz / point.w;
}

void fragment() {
	vec3 start_view = unproject(SCREEN_UV, 1.0, INV_PROJECTION_MATRIX);
	vec3 end_view = unproject(SCREEN_UV, textureLod(scene_depth, SCREEN_UV, 0.0).r, INV_PROJECTION_MATRIX);
	vec3 origin = ((INV_VIEW_MATRIX * vec4(start_view, 1.0)).xyz - world_offset) / world_scale;
	vec3 ray = (mat3(INV_VIEW_MATRIX) * (end_view - start_view)) / world_scale;
	float depth = length(ray);
	vec3 direction = ray / max(depth, 0.0001);

	// Intersect the sector bounds and clip the march at the nearest opaque surface.
	vec3 inv_direction = mix(vec3(-1.0), vec3(1.0), step(vec3(0.0), direction))
		/ max(abs(direction), vec3(0.0001));
	vec3 low = vec3(sector_origin.x, -HALF_HEIGHT, sector_origin.y);
	vec3 high = vec3(sector_origin.x + sector_size.x, HALF_HEIGHT, sector_origin.y + sector_size.y);
	vec3 a = (low - origin) * inv_direction;
	vec3 b = (high - origin) * inv_direction;
	vec3 entry = min(a, b);
	vec3 exit = max(a, b);
	float start = max(0.0, max(entry.x, max(entry.y, entry.z)));
	float end = min(min(depth, start + MAX_PATH), min(exit.x, min(exit.y, exit.z)));
	if (end <= start) {
		discard;
	}

	float step_size = (end - start) / float(STEPS);
	vec3 light_sum = vec3(0.0);
	float transmission = 1.0;
	for (int i = 0; i < STEPS; i++) {
		vec3 point = origin + direction * (start + (float(i) + 0.5) * step_size);
		vec2 map_uv = (point.xz - sector_origin) / sector_size;
		vec4 region = texture(sector_gas, map_uv);
		vec2 edge = min(map_uv, 1.0 - map_uv) * sector_size;
		float sector_fade = smoothstep(0.0, 160.0, min(edge.x, edge.y));
		float broad = texture(turbulence, point * vec3(0.011, 0.014, 0.011)).r;
		float fine = texture(turbulence, point * 0.034 + vec3(0.13, 0.51, 0.31)).r;
		float crest = sin(point.x * 0.0043 + point.z * 0.0036);
		float bend = sin(point.z * 0.0063 - point.x * 0.0022);
		float cloud_height = crest * 124.0 + bend * 57.0 + (broad - 0.5) * 58.0;
		float cloud_depth = 94.0 + broad * 47.0;
		float cloud = 1.0 - smoothstep(15.0, cloud_depth, abs(point.y - cloud_height));

		// High clouds extend above and below the lane, outside its navigable altitude.
		vec2 lobe_offset = vec2(260.0 + bend * 93.0, 290.0 + crest * 71.0);
		vec4 upper_region = texture(sector_gas, map_uv + lobe_offset / sector_size);
		vec4 lower_region = texture(sector_gas, map_uv - lobe_offset.yx / sector_size);
		float upper_height = 191.0 + crest * 56.0 + (broad - 0.5) * 61.0;
		float lower_height = -194.0 + bend * 61.0 + (broad - 0.5) * 63.0;
		float upper = 1.0 - smoothstep(12.0, 106.0, abs(point.y - upper_height));
		float lower = 1.0 - smoothstep(12.0, 106.0, abs(point.y - lower_height));
		float high_altitude = smoothstep(89.0, 145.0, abs(point.y));
		float structure = smoothstep(0.35, 0.69, broad * 0.73 + fine * 0.27);
		float foreground = smoothstep(8.0, 34.0, start + (float(i) + 0.5) * step_size);
		float cloud_density = pow(region.a, 0.78) * cloud;
		float upper_density = pow(upper_region.a, 0.78) * upper * high_altitude * 0.54;
		float lower_density = pow(lower_region.a, 0.78) * lower * high_altitude * 0.54;
		float wisps = (upper + lower) * high_altitude * (0.045 + 0.05 * abs(crest - bend));
		float combined_density = cloud_density + upper_density + lower_density + wisps;
		float density = combined_density * pow(structure, 1.45) * sector_fade * foreground;
		float extinction = 1.0 - exp(-0.031 * step_size * density);
		vec3 tint = (region.rgb * cloud_density + upper_region.rgb * upper_density
			+ lower_region.rgb * lower_density + vec3(0.28, 0.34, 0.45) * wisps)
			/ max(combined_density, 0.0001);
		vec3 haze = tint * (0.65 + structure * 0.51 + fine * 0.09);
		light_sum += haze * transmission * extinction;
		transmission *= 1.0 - extinction;
	}
	float opacity = 1.0 - transmission;
	ALBEDO = light_sum / max(opacity, 0.0001);
	ALPHA = min(opacity, 0.51);
}
