shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D asphalt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float runway_length = 3000.0;
uniform float runway_width = 56.0;

varying vec3 v_local_pos;

void vertex() {
	v_local_pos = VERTEX;
}

void fragment() {
	// Fine-grained realistic aviation asphalt (two scales to eliminate ugly coarse gravel look)
	vec2 uv_coarse = v_local_pos.xz / 42.0;
	vec2 uv_fine = v_local_pos.xz / 9.5;
	vec3 a1 = texture(asphalt_albedo, uv_coarse).rgb;
	vec3 a2 = texture(asphalt_albedo, uv_fine).rgb;
	vec3 base = mix(a1, a2, 0.55) * vec3(0.66, 0.68, 0.72);

	// Normalize runway local coordinates: u_w in [-1, 1] across width, u_l in [-1, 1] along length
	float u_w = v_local_pos.x / (runway_width * 0.5);
	float u_l = v_local_pos.z / (runway_length * 0.5);

	// Realistic weathered rubber deposits along the centerline & both touchdown zones
	float center_wear = exp(-u_w * u_w * 7.5);
	float tdz_n = exp(-pow((abs(u_l) - 0.62) * 5.2, 2.0));
	float rubber = clamp(center_wear * (0.20 + 0.52 * tdz_n), 0.0, 0.68);
	// Slight twin main-gear tracks flanking the centerline
	float gear_tracks = exp(-pow((abs(u_w) - 0.16) * 14.0, 2.0)) * (0.14 + 0.35 * tdz_n);
	rubber = clamp(rubber + gear_tracks, 0.0, 0.72);

	// Darker asphalt shoulder outside runway white edge lines (|u_w| > 0.82)
	float shoulder = smoothstep(0.82, 0.90, abs(u_w));
	vec3 col = mix(base, base * 0.42, rubber);
	col = mix(col, base * 0.82, shoulder);

	// Subtle concrete/asphalt transverse slab joints every 30 m
	float joint = smoothstep(0.96, 1.0, abs(sin(v_local_pos.z * 3.14159 / 30.0)));
	col *= (1.0 - joint * 0.08);

	// Normal perturbation (gentle fine grain, not chunky gravel)
	vec3 n1 = texture(asphalt_normal, uv_fine).rgb * 2.0 - 1.0;
	vec3 n2 = texture(asphalt_normal, uv_coarse).rgb * 2.0 - 1.0;
	NORMAL_MAP = normalize(mix(n1, n2, 0.45)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.28;

	ALBEDO = col;
	// Rubber-coated asphalt has slightly smoother grazing sheen than bare shoulder
	ROUGHNESS = mix(0.86, 0.64, rubber * 0.7) + shoulder * 0.08;
	METALLIC = 0.02;
	SPECULAR = 0.38;
}
