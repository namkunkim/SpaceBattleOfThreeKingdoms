shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D sector_gas : source_color, filter_linear, repeat_disable;
uniform vec2 sector_origin;
uniform vec2 sector_size;
uniform float seed;
varying vec2 world_xz;

float grain(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f *= f * (3.0 - 2.0 * f);
	vec4 s = vec4(0.0, 1.0, 57.0, 58.0) + dot(i, vec2(1.0, 57.0)) + seed;
	vec4 h = fract(sin(s) * 43758.5453);
	return mix(mix(h.x, h.y, f.x), mix(h.z, h.w, f.x), f.y);
}

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 map_uv = (world_xz - sector_origin) / sector_size;
	vec4 mapped = texture(sector_gas, map_uv);
	vec2 p = world_xz + vec2(seed * 0.61, seed * -0.47);
	float broad = grain(p * vec2(0.026, 0.043));
	float detail = grain(p * 0.16);
	float density = smoothstep(0.16, 0.82, broad * 0.82 + detail * 0.18);
	float regional = pow(mapped.a, 0.55) * (0.105 + 0.52 * density);
	float faint = smoothstep(0.58, 0.88, broad) * (0.018 + detail * 0.031);

	vec2 cell = floor(p / 11.0);
	float cell_seed = dot(cell, vec2(1.0, 57.0)) + seed;
	vec3 dust_pattern = fract(sin(cell_seed + vec3(0.0, 1786.0, 688.0)) * 43758.5453);
	float radius = length(fract(p / 11.0) - mix(vec2(0.17), vec2(0.83), dust_pattern.yz));
	float dust = step(0.91, dust_pattern.x) * (1.0 - smoothstep(0.008, 0.028, radius)) * 0.36;

	vec3 haze = mix(vec3(0.21, 0.29, 0.42), mapped.rgb * 1.20, smoothstep(0.0, 0.04, mapped.a));
	ALBEDO = mix(haze * (0.63 + detail * 0.40), vec3(0.55, 0.67, 0.84), dust);
	float layer_fade = smoothstep(0.2, 2.8, abs(CAMERA_POSITION_WORLD.y - NODE_POSITION_WORLD.y));
	ALPHA = (regional + faint + dust) * layer_fade;
}
