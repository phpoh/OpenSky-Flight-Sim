shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert, specular_schlick_ggx;

uniform sampler2D satellite_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D airport_hd_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D hk_downtown_hd_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D sz_bay_hd_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D sz_futian_hd_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D szx_airport_hd_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D dem_normal_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D detail_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap, repeat_enable;

uniform float terrain_size = 72000.0;
uniform vec2 terrain_offset = vec2(-14000.0, -12000.0);
uniform vec2 hd1_center = vec2(200.0, -500.0);
uniform float hd1_span = 6800.0;
uniform vec2 hd2_center = vec2(7600.0, -23800.0);
uniform float hd2_span = 9600.0;
uniform vec2 hd3_center = vec2(-21500.0, -7600.0);
uniform float hd3_span = 9600.0;
uniform vec2 hd4_center = vec2(-20500.0, -22000.0);
uniform float hd4_span = 9600.0;
uniform vec2 hd5_center = vec2(-39200.0, 900.0);
uniform float hd5_span = 7200.0;

uniform vec3 sun_dir = vec3(0.613, 0.719, 0.326);
uniform vec3 haze_color : source_color = vec3(0.58, 0.72, 0.87);
uniform vec3 sun_haze_color : source_color = vec3(0.95, 0.89, 0.79);
uniform float haze_density = 0.000018;
uniform float detail_dist_scale = 1.0;
uniform float simple_ground = 0.0;
uniform float city_night_glow = 0.0;

varying vec3 v_world_pos;
varying vec3 v_wnormal;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnormal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

vec3 blend_patch(vec3 base_sat, sampler2D patch_tex, vec2 wp, vec2 center, float span) {
	vec2 uv = (wp - center + vec2(span * 0.5)) / span;
	float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
	float w = smoothstep(0.0, 0.075, edge);
	if (w > 0.001) {
		vec3 pcol = texture(patch_tex, clamp(uv, vec2(0.0), vec2(1.0))).rgb;
		return mix(base_sat, pcol, w);
	}
	return base_sat;
}

void fragment() {
	vec2 sat_uv = UV;
	vec4 sat4 = texture(satellite_tex, sat_uv);
	vec3 sat = sat4.rgb;
	// Water mask baked into global satellite alpha channel (0 extra fetch!)
	float wmask = (simple_ground < 0.5) ? sat4.a : 1.0;

	// Zero-cost outside-region branching for all 5 ultra-HD Greater Bay Area satellite patches
	if (detail_dist_scale > 0.08) {
		vec2 wp = v_world_pos.xz;
		sat = blend_patch(sat, airport_hd_tex, wp, hd1_center, hd1_span);
		sat = blend_patch(sat, hk_downtown_hd_tex, wp, hd2_center, hd2_span);
		sat = blend_patch(sat, sz_bay_hd_tex, wp, hd3_center, hd3_span);
		sat = blend_patch(sat, sz_futian_hd_tex, wp, hd4_center, hd4_span);
		sat = blend_patch(sat, szx_airport_hd_tex, wp, hd5_center, hd5_span);
	}

	// Natural real-footage aerial film color grade (balanced contrast, authentic coastal tones)
	sat = pow(max(sat, vec3(0.0001)), vec3(1.10));
	float sat_lum = dot(sat, vec3(0.299, 0.587, 0.114));
	sat = mix(vec3(sat_lum), sat, 1.12);
	sat *= 1.08;

	// World-space normal from 2048x2048 real 16-bit DEM
	vec3 world_n;
	if (simple_ground > 0.5) {
		world_n = normalize(v_wnormal);
	} else {
		vec3 dem_n_enc = texture(dem_normal_tex, sat_uv).rgb;
		world_n = normalize(dem_n_enc * 2.0 - 1.0);
	}
	float slope = clamp(1.0 - world_n.y, 0.0, 1.0);

	vec3 to_pos = v_world_pos - CAMERA_POSITION_WORLD;
	float cam_dist = length(to_pos);
	vec3 view_ray = to_pos / max(cam_dist, 0.001);

	float close_grass = 1.0 - smoothstep(40.0, 520.0, cam_dist);

	vec2 uv_fine = v_world_pos.xz / 14.0;
	vec3 det_fine = vec3(0.34);
	if (cam_dist < 900.0 * detail_dist_scale) {
		det_fine = texture(detail_albedo, uv_fine).rgb;
	}
	float lum_fine = dot(det_fine, vec3(0.299, 0.587, 0.114));
	float micro = 1.0 + (lum_fine - 0.34) * 0.36 * close_grass;
	vec3 col = sat * clamp(micro, 0.70, 1.32);

	// Close-range PBR grass micro-grain only on actual vegetated pixels (never tint concrete/roads green!)
	float is_greenish = smoothstep(0.01, 0.07, sat.g - sat.b);
	vec3 grass_pbr = det_fine * vec3(0.88, 0.96, 0.80);
	col = mix(col, mix(col, grass_pbr * (0.50 + sat_lum * 1.05), 0.52), close_grass * is_greenish * 0.78);

	// Natural granite cliff outcrops on steep Hong Kong / Lantau / Shenzhen mountain slopes
	float cliff = smoothstep(0.24, 0.52, slope);
	vec3 rock_tint = vec3(0.36, 0.35, 0.33) * (0.76 + 0.48 * lum_fine);
	col = mix(col, mix(col, rock_tint, 0.38), cliff);

	// Subtle coastal seawall darkening right at waterline
	float shore = (1.0 - smoothstep(0.0, 2.5, v_world_pos.y)) * (1.0 - wmask);
	col *= mix(1.0, 0.84, shore * 0.50);

	// Subtle mountain valley depth AO
	float valley_ao = mix(0.90, 1.04, smoothstep(0.0, 420.0, v_world_pos.y));
	col *= valley_ao;

	// Combine DEM normal + close micro-normal + zero-fetch photographic Sobel/derivative micro-relief
	vec3 dn_fine_raw = vec3(0.5, 0.5, 1.0);
	if (cam_dist < 900.0 * detail_dist_scale) {
		dn_fine_raw = texture(detail_normal, uv_fine).rgb;
	}
	vec3 dn_fine = dn_fine_raw * 2.0 - 1.0;
	vec3 pert = (dn_fine * close_grass * 0.52) * 0.45;
	// Close-range photographic micro-relief (0 extra texture taps!) gives roads, concrete aprons & coastal ridges tactile sunlit depth
	float relief_w = (1.0 - smoothstep(300.0, 2400.0, cam_dist)) * (1.0 - wmask) * (1.0 - simple_ground);
	float gx = clamp(dFdx(sat_lum) * 3.8, -0.35, 0.35);
	float gz = clamp(dFdy(sat_lum) * 3.8, -0.35, 0.35);
	vec3 final_world_n = normalize(vec3(world_n.x + pert.x - gx * relief_w * 0.34, world_n.y, world_n.z + pert.y - gz * relief_w * 0.34));
	NORMAL = normalize((VIEW_MATRIX * vec4(final_world_n, 0.0)).xyz);

	// Dusk / night warm urban street-grid glow over flat concrete city districts
	vec3 city_em = vec3(0.0);
	if (city_night_glow > 0.01) {
		float maxc = max(max(sat.r, sat.g), sat.b);
		float minc = min(min(sat.r, sat.g), sat.b);
		float urban_like = (1.0 - wmask) * smoothstep(0.24, 0.42, sat_lum) * (1.0 - smoothstep(0.06, 0.16, maxc - minc)) * (1.0 - smoothstep(0.08, 0.22, slope));
		float grid_spark = 0.55 + 0.45 * sin(v_world_pos.x * 0.14) * sin(v_world_pos.z * 0.14);
		city_em = vec3(1.0, 0.74, 0.40) * urban_like * grid_spark * city_night_glow * 0.55;
	}

	// Authentic coastal Rayleigh + Mie aerial perspective across 72km Greater Bay Area
	float sun_dot = max(dot(view_ray, normalize(sun_dir)), 0.0);
	float mie = pow(sun_dot, 6.0) * 0.36;
	vec3 scatter_col = mix(haze_color, sun_haze_color, mie);
	float haze_dist = max(0.0, cam_dist - 2200.0);
	float alt_atten = exp(-max(v_world_pos.y, 0.0) * 0.00055);
	float haze = 1.0 - exp(-haze_dist * haze_density * (0.45 + 0.55 * alt_atten));
	col = mix(col, scatter_col, clamp(haze * 0.84, 0.0, 0.84));
	city_em *= (1.0 - clamp(haze * 0.65, 0.0, 0.65));

	ALBEDO = col;
	EMISSION = city_em;
	ROUGHNESS = mix(0.92, 0.78, cliff + shore * 0.35);
	METALLIC = 0.0;
	SPECULAR = mix(0.22, 0.38, shore);
}
