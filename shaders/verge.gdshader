shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D grass_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 box_size = vec2(96.0, 2760.0);

varying vec3 v_local;
varying vec3 v_world;

void vertex() {
	v_local = VERTEX;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv_fine = v_world.xz / 14.0;
	vec2 uv_mid = v_world.xz / 68.0;
	vec3 g1 = texture(grass_albedo, uv_fine).rgb;
	vec3 g2 = texture(grass_albedo, uv_mid).rgb;
	// Match real Chek Lap Kok mowed airport grass tone (natural warm olive-green, not neon)
	vec3 col = mix(g1, g2, 0.45) * vec3(0.58, 0.66, 0.46);
	// Subtle mowing stripes parallel to runway
	float stripe = 0.96 + 0.04 * sin(v_world.x * 0.55);
	col *= stripe;

	vec3 n1 = texture(grass_normal, uv_fine).rgb * 2.0 - 1.0;
	vec3 n2 = texture(grass_normal, uv_mid).rgb * 2.0 - 1.0;
	NORMAL_MAP = normalize(mix(n1, n2, 0.4)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.35;

	// Softly feather outer edges into the 2.2 m/px satellite island so it blends invisibly from altitude!
	vec2 u = abs(v_local.xz) / (box_size * 0.5);
	float edge_x = 1.0 - smoothstep(0.55, 1.0, u.x);
	float edge_z = 1.0 - smoothstep(0.92, 1.0, u.y);
	// Also gently fade at high altitude (> 700 m) so pure 2.2m/px satellite takes over cleanly
	float cam_alt = max(0.0, CAMERA_POSITION_WORLD.y - 12.0);
	float alt_fade = 1.0 - smoothstep(320.0, 1100.0, cam_alt);

	ALBEDO = col;
	ROUGHNESS = 0.94;
	METALLIC = 0.0;
	SPECULAR = 0.20;
	ALPHA = clamp(edge_x * edge_z * (0.25 + 0.75 * alt_fade), 0.0, 1.0);
}
