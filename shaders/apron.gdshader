shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D conc_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D conc_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 box_size = vec2(220.0, 960.0);

varying vec3 v_local;
varying vec3 v_world;

void vertex() {
	v_local = VERTEX;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Weathered airport concrete apron slabs (6m x 6m expansion joints + subtle rubber/oil wear)
	vec2 uv_fine = v_world.xz / 14.0;
	vec2 uv_mid = v_world.xz / 58.0;
	vec3 a1 = texture(conc_albedo, uv_fine).rgb;
	vec3 a2 = texture(conc_albedo, uv_mid).rgb;
	float l1 = dot(a1, vec3(0.299, 0.587, 0.114));
	float l2 = dot(a2, vec3(0.299, 0.587, 0.114));

	// Warm light-beige Chek Lap Kok concrete slab tone matching airport_hd_baked.png
	vec3 base = vec3(0.56, 0.55, 0.52) * (0.88 + 0.24 * l1) * (0.92 + 0.16 * l2);

	// 6m concrete slab expansion seams + per-slab slight color variation
	vec2 slab_id = floor(v_world.xz / 6.0);
	float slab_h = fract(sin(dot(slab_id, vec2(127.1, 311.7))) * 43758.5453);
	base *= (0.955 + 0.09 * slab_h);

	vec2 sf = abs(fract(v_world.xz / 6.0) - 0.5) * 2.0;
	float joint = smoothstep(0.955, 0.995, max(sf.x, sf.y));
	base *= (1.0 - joint * 0.18);

	// Subtle tire/jet-exhaust oil weathering near stand centerlines
	float wear = smoothstep(0.38, 0.72, sin(v_world.z * 0.032) * 0.5 + 0.5) * (0.5 + 0.5 * l2);
	base *= (1.0 - wear * 0.08);

	vec3 n1 = texture(conc_normal, uv_fine).rgb * 2.0 - 1.0;
	vec3 n2 = texture(conc_normal, uv_mid).rgb * 2.0 - 1.0;
	NORMAL_MAP = normalize(mix(n1, n2, 0.4)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.18;

	// Opaque early-Z concrete slab (zero alpha-overdraw cost on Intel Iris Plus!)
	ALBEDO = base;
	ROUGHNESS = 0.88 - wear * 0.08;
	METALLIC = 0.02;
	SPECULAR = 0.28;
}
