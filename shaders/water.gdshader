shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D water_mask_tex : filter_linear_mipmap, repeat_disable;
uniform float terrain_size = 26000.0;

uniform vec3 sun_dir = vec3(0.613, 0.719, 0.326);
uniform vec3 deep_color : source_color = vec3(0.010, 0.046, 0.114);
uniform vec3 shallow_color : source_color = vec3(0.032, 0.160, 0.212);
uniform vec3 sky_reflect_color : source_color = vec3(0.42, 0.64, 0.88);
uniform vec3 haze_color : source_color = vec3(0.56, 0.72, 0.90);
uniform vec3 sun_haze_color : source_color = vec3(0.95, 0.88, 0.76);
uniform float haze_density = 0.000024;
uniform float wave_strength = 0.24;

varying vec3 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec2 wave_grad(vec2 p, float t, float cam_dist) {
	vec2 g = vec2(0.0);
	float s1 = dot(p, vec2(0.017, 0.011)) + t * 0.52;
	g += vec2(0.017, 0.011) * cos(s1) * 1.55;
	float s2 = dot(p, vec2(-0.013, 0.022)) + t * 0.46;
	g += vec2(-0.013, 0.022) * cos(s2) * 1.25;
	float mid_a = 1.0 / (1.0 + cam_dist * 0.00024);
	float a1 = dot(p, vec2(0.055, 0.032)) + t * 1.05;
	g += vec2(0.055, 0.032) * cos(a1) * 0.65 * mid_a;
	float a2 = dot(p, vec2(-0.042, 0.068)) + t * 0.86;
	g += vec2(-0.042, 0.068) * cos(a2) * 0.52 * mid_a;
	float fine_a = 1.0 / (1.0 + cam_dist * 0.00075);
	float a3 = dot(p, vec2(0.19, -0.15)) - t * 1.80;
	g += vec2(0.19, -0.15) * cos(a3) * 0.25 * fine_a;
	return g;
}

void fragment() {
	vec3 to_cam = CAMERA_POSITION_WORLD - v_world_pos;
	float cam_dist = length(to_cam);
	vec3 view_dir_w = to_cam / max(cam_dist, 0.001);
	vec3 sdir = normalize(sun_dir);

	vec2 map_uv = (v_world_pos.xz + vec2(terrain_size * 0.5)) / terrain_size;
	float inside = step(0.002, map_uv.x) * step(map_uv.x, 0.998) * step(0.002, map_uv.y) * step(map_uv.y, 0.998);
	float wmask = mix(1.0, texture(water_mask_tex, clamp(map_uv, vec2(0.0), vec2(1.0))).r, inside);

	vec2 wg = wave_grad(v_world_pos.xz, TIME, cam_dist) * wave_strength;
	vec3 world_n = normalize(vec3(-wg.x, 1.0, -wg.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// Crisp Schlick Fresnel reflection
	float ndotv = clamp(dot(world_n, view_dir_w), 0.0, 1.0);
	float fresnel = 0.02 + 0.98 * pow(1.0 - ndotv, 4.8);

	float coastal = clamp(1.0 - smoothstep(0.14, 0.92, wmask), 0.0, 1.0);
	float streak = 0.5 + 0.5 * sin(v_world_pos.x * 0.00055 + cos(v_world_pos.z * 0.00042) * 2.2);
	vec3 water_col = mix(deep_color, shallow_color, clamp(coastal * 0.88 + streak * 0.14, 0.0, 1.0));

	// Coastal surf foam
	float foam_band = smoothstep(0.02, 0.24, wmask) * (1.0 - smoothstep(0.24, 0.52, wmask));
	float foam_w = 0.55 + 0.45 * sin(v_world_pos.x * 0.09 + v_world_pos.z * 0.09 - TIME * 1.6);
	water_col = mix(water_col, vec3(0.80, 0.88, 0.92), foam_band * foam_w * 0.42);

	vec3 col = mix(water_col, sky_reflect_color, clamp(fresnel * 0.68, 0.0, 0.68));

	// Sparkling sun glitter path on ocean waves (crisp specular shimmer without washing out horizon)
	vec3 refl = reflect(-view_dir_w, world_n);
	float sun_spec = pow(max(dot(refl, sdir), 0.0), 170.0);
	col += vec3(1.0, 0.94, 0.82) * sun_spec * 0.95;

	// Mie solar horizon scatter
	float sun_dot = max(dot(-view_dir_w, sdir), 0.0);
	vec3 scatter_col = mix(haze_color, sun_haze_color, pow(sun_dot, 6.5) * 0.34);
	float haze_d = max(0.0, cam_dist - 2400.0);
	float haze = 1.0 - exp(-haze_d * haze_density);
	col = mix(col, scatter_col, clamp(haze, 0.0, 0.90));

	ALBEDO = col;
	ROUGHNESS = mix(0.055, 0.18, clamp(cam_dist / 16000.0, 0.0, 1.0));
	METALLIC = 0.06;
	SPECULAR = 0.94;
}
