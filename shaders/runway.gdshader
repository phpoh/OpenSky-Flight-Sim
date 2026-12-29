shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D asphalt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float runway_length = 2600.0;
uniform float runway_width = 56.0;

varying vec3 v_local_pos;

void vertex() {
	v_local_pos = VERTEX;
}

void fragment() {
	// Authentic rich dark-charcoal aviation asphalt (Hong Kong VHHH / Shenzhen ZGSZ real tarmac tone)
	vec2 uv_coarse = v_local_pos.xz / 44.0;
	vec2 uv_fine = v_local_pos.xz / 10.5;
	vec3 a1 = texture(asphalt_albedo, uv_coarse).rgb;
	vec3 a2 = texture(asphalt_albedo, uv_fine).rgb;
	// Compress bright salt-and-pepper noise into smooth fine aviation macadam
	vec3 raw_a = mix(a1, a2, 0.50);
	float alum = dot(raw_a, vec3(0.299, 0.587, 0.114));
	vec3 smooth_a = mix(vec3(0.32), raw_a, 0.52);
	vec3 base = smooth_a * vec3(0.48, 0.50, 0.54) * (0.92 + 0.16 * alum);

	float u_w = v_local_pos.x / (runway_width * 0.5);
	float u_l = v_local_pos.z / (runway_length * 0.5);

	// Realistic heavy widebody rubber tire deposits in both touchdown zones & centerline
	float center_wear = exp(-u_w * u_w * 6.8);
	float tdz_n = exp(-pow((abs(u_l) - 0.60) * 4.8, 2.0));
	float rubber = clamp(center_wear * (0.18 + 0.60 * tdz_n), 0.0, 0.72);
	float gear_tracks = exp(-pow((abs(u_w) - 0.16) * 12.0, 2.0)) * (0.14 + 0.42 * tdz_n);
	rubber = clamp(rubber + gear_tracks, 0.0, 0.76);

	// Slightly darker asphalt shoulder outside edge stripes
	float shoulder = smoothstep(0.82, 0.90, abs(u_w));
	vec3 col = mix(base, base * 0.36, rubber);
	col = mix(col, base * 0.84, shoulder);

	// Subtle asphalt paving lane seams & 30m transverse expansion joints
	float lane = smoothstep(0.95, 1.0, abs(sin(v_local_pos.x * 3.14159 / 7.5)));
	float joint = smoothstep(0.97, 1.0, abs(sin(v_local_pos.z * 3.14159 / 30.0)));
	col *= (1.0 - joint * 0.09 - lane * 0.035);

	vec3 n1 = texture(asphalt_normal, uv_fine).rgb * 2.0 - 1.0;
	vec3 n2 = texture(asphalt_normal, uv_coarse).rgb * 2.0 - 1.0;
	NORMAL_MAP = normalize(mix(n1, n2, 0.45)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.22;

	ALBEDO = col;
	ROUGHNESS = mix(0.84, 0.58, rubber * 0.75) + shoulder * 0.08;
	METALLIC = 0.03;
	SPECULAR = 0.42;
}
