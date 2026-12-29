shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D water_mask_tex : filter_linear_mipmap, repeat_disable;
uniform float terrain_size = 72000.0;
uniform vec2 terrain_offset = vec2(-14000.0, -12000.0);

uniform vec3 sun_dir = vec3(0.613, 0.719, 0.326);
uniform vec3 deep_color : source_color = vec3(0.014, 0.056, 0.118);
uniform vec3 shallow_color : source_color = vec3(0.036, 0.145, 0.188);
uniform vec3 sky_reflect_color : source_color = vec3(0.46, 0.66, 0.86);
uniform vec3 haze_color : source_color = vec3(0.58, 0.72, 0.87);
uniform vec3 sun_haze_color : source_color = vec3(0.95, 0.89, 0.79);
uniform float haze_density = 0.000018;
uniform float wave_strength = 0.22;

varying vec3 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec2 wave_grad(vec2 p, float t, float cam_dist) {
	vec2 g = vec2(0.0);
	float s1 = dot(p, vec2(0.016, 0.011)) + t * 0.50;
	g += vec2(0.016, 0.011) * cos(s1) * 1.45;
	float s2 = dot(p, vec2(-0.012, 0.021)) + t * 0.44;
	g += vec2(-0.012, 0.021) * cos(s2) * 1.18;
	float mid_a = 1.0 / (1.0 + cam_dist * 0.00022);
	float a1 = dot(p, vec2(0.052, 0.031)) + t * 1.02;
	g += vec2(0.052, 0.031) * cos(a1) * 0.60 * mid_a;
	float a2 = dot(p, vec2(-0.040, 0.064)) + t * 0.84;
	g += vec2(-0.040, 0.064) * cos(a2) * 0.48 * mid_a;
	float fine_a = 1.0 / (1.0 + cam_dist * 0.00070);
	float a3 = dot(p, vec2(0.18, -0.14)) - t * 1.75;
	g += vec2(0.18, -0.14) * cos(a3) * 0.22 * fine_a;
	return g;
}

void fragment() {
	vec3 to_cam = CAMERA_POSITION_WORLD - v_world_pos;
	float cam_dist = length(to_cam);
	vec3 view_dir_w = to_cam / max(cam_dist, 0.001);
	vec3 sdir = normalize(sun_dir);

	vec2 map_uv = (v_world_pos.xz - terrain_offset + vec2(terrain_size * 0.5)) / terrain_size;
	float inside = step(0.002, map_uv.x) * step(map_uv.x, 0.998) * step(0.002, map_uv.y) * step(map_uv.y, 0.998);
	float wmask = mix(1.0, texture(water_mask_tex, clamp(map_uv, vec2(0.0), vec2(1.0))).r, inside);

	vec2 wg = wave_grad(v_world_pos.xz, TIME, cam_dist) * wave_strength;
	vec3 world_n = normalize(vec3(-wg.x, 1.0, -wg.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// Crisp Schlick Fresnel sky reflection
	float ndotv = clamp(dot(world_n, view_dir_w), 0.0, 1.0);
	float fresnel = 0.02 + 0.98 * pow(1.0 - ndotv, 4.6);

	float coastal = clamp(1.0 - smoothstep(0.12, 0.90, wmask), 0.0, 1.0);
	float streak = 0.5 + 0.5 * sin(v_world_pos.x * 0.00045 + cos(v_world_pos.z * 0.00038) * 2.2);
	vec3 water_col = mix(deep_color, shallow_color, clamp(coastal * 0.85 + streak * 0.14, 0.0, 1.0));

	// Subtle coastal surf foam right along shoreline
	float foam_band = smoothstep(0.02, 0.22, wmask) * (1.0 - smoothstep(0.22, 0.48, wmask));
	float foam_w = 0.55 + 0.45 * sin(v_world_pos.x * 0.09 + v_world_pos.z * 0.09 - TIME * 1.5);
	water_col = mix(water_col, vec3(0.76, 0.85, 0.89), foam_band * foam_w * 0.36);

	vec3 col = mix(water_col, sky_reflect_color, clamp(fresnel * 0.64, 0.0, 0.64));

	// Crisp wind-broken sun glitter path (never washes out into giant white smudge)
	vec3 refl = reflect(-view_dir_w, world_n);
	float sun_spec = pow(max(dot(refl, sdir), 0.0), 220.0);
	col += vec3(1.0, 0.94, 0.84) * sun_spec * 0.62;

	// Seamless Rayleigh + Mie horizon merge
	float sun_dot = max(dot(-view_dir_w, sdir), 0.0);
	vec3 scatter_col = mix(haze_color, sun_haze_color, pow(sun_dot, 6.5) * 0.30);
	float haze_d = max(0.0, cam_dist - 3200.0);
	float haze = 1.0 - exp(-haze_d * haze_density);
	col = mix(col, scatter_col, clamp(haze, 0.0, 0.94));

	ALBEDO = col;
	ROUGHNESS = mix(0.06, 0.19, clamp(cam_dist / 22000.0, 0.0, 1.0));
	METALLIC = 0.05;
	SPECULAR = 0.90;
}
