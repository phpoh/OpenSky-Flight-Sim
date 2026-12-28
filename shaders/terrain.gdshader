shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert, specular_schlick_ggx;

uniform sampler2D satellite_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D airport_hd_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D harbour_hd_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec2 hd2_center = vec2(1837.7, -1657.7);
uniform float hd2_span = 4800.0;
uniform sampler2D nw_hd_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec2 hd3_center = vec2(-11057.0, -10867.0);
uniform float hd3_span = 4800.0;
uniform sampler2D dem_normal_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D water_mask_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D detail_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap, repeat_enable;

uniform float terrain_size = 26000.0;
uniform float hd_span = 4800.0;
uniform vec3 sun_dir = vec3(0.613, 0.719, 0.326);
uniform vec3 haze_color : source_color = vec3(0.54, 0.70, 0.88);
uniform vec3 sun_haze_color : source_color = vec3(0.95, 0.88, 0.76);
uniform float haze_density = 0.000028;
uniform float detail_dist_scale = 1.0;  // 自适应质量调节器：缩放全部细节采样距离门控
uniform float simple_ground = 0.0;      // 调节器最深档：跳过 DEM 法线/水掩码采样，改用网格法线

varying vec3 v_world_pos;
varying vec3 v_wnormal;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnormal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	vec2 sat_uv = UV;
	vec4 sat4 = texture(satellite_tex, sat_uv);
	vec3 sat = sat4.rgb;
	// 水掩码已烘焙进卫星图 alpha 通道（数值与原独立采样一致）
	float wmask = (simple_ground < 0.5) ? sat4.a : 1.0;

	// Blend ultra-HD 2.2 m/px zoom-16 satellite imagery over the central 4.8 km Hong Kong Airport island
	vec2 hd_uv = (v_world_pos.xz + vec2(hd_span * 0.5)) / hd_span;
	float hd_edge = min(min(hd_uv.x, 1.0 - hd_uv.x), min(hd_uv.y, 1.0 - hd_uv.y));
	float hd_w = smoothstep(0.0, 0.08, hd_edge);
	if (hd_w > 0.001 && detail_dist_scale > 0.10) {
		vec3 hd_col = texture(airport_hd_tex, clamp(hd_uv, vec2(0.0), vec2(1.0))).rgb;
		sat = mix(sat, hd_col, hd_w);
	}

	// 东涌/大屿山东北岸高清区（2.3m/px）：区域外零成本跳过
	vec2 hd2_uv = (v_world_pos.xz - hd2_center + vec2(hd2_span * 0.5)) / hd2_span;
	float hd2_edge = min(min(hd2_uv.x, 1.0 - hd2_uv.x), min(hd2_uv.y, 1.0 - hd2_uv.y));
	float hd2_w = smoothstep(0.0, 0.08, hd2_edge);
	if (hd2_w > 0.001 && detail_dist_scale > 0.10) {
		vec3 hd2_col = texture(harbour_hd_tex, clamp(hd2_uv, vec2(0.0), vec2(1.0))).rgb;
		sat = mix(sat, hd2_col, hd2_w);
	}

	// 西北城区（深港湾/南山）高清区：区域外零成本跳过
	vec2 hd3_uv = (v_world_pos.xz - hd3_center + vec2(hd3_span * 0.5)) / hd3_span;
	float hd3_edge = min(min(hd3_uv.x, 1.0 - hd3_uv.x), min(hd3_uv.y, 1.0 - hd3_uv.y));
	float hd3_w = smoothstep(0.0, 0.08, hd3_edge);
	if (hd3_w > 0.001 && detail_dist_scale > 0.10) {
		vec3 hd3_col = texture(nw_hd_tex, clamp(hd3_uv, vec2(0.0), vec2(1.0))).rgb;
		sat = mix(sat, hd3_col, hd3_w);
	}

	// De-haze and restore crisp photographic dynamic range & tropical foliage depth
	sat = pow(max(sat, vec3(0.0001)), vec3(1.16));
	float sat_lum = dot(sat, vec3(0.299, 0.587, 0.114));
	sat = mix(vec3(sat_lum), sat, 1.26);
	sat *= 1.16;

	// World-space normal from 2048x2048 real 16-bit DEM（简单模式直接用网格法线，跳过采样）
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

	float close_grass = 1.0 - smoothstep(35.0, 480.0, cam_dist);

	// 2-scale PBR ground/canopy detail (fine 14m, mid 78m)；macro 240m 层已烘焙进卫星图（零运行时采样）
	vec2 uv_fine = v_world_pos.xz / 14.0;
	vec2 uv_mid = v_world_pos.xz / 78.0;
	// 距离门控采样：权重为零的细节层直接跳过（中立值 0.34 使 micro 项归零，与原加权结果一致）
	vec3 det_fine = vec3(0.34);
	if (cam_dist < 900.0 * detail_dist_scale) {
		det_fine = texture(detail_albedo, uv_fine).rgb;
	}
	float lum_fine = dot(det_fine, vec3(0.299, 0.587, 0.114));

	// mid(78m) 层已烘焙进卫星图（远距靠 mip 平均淡出，等效原 near_fade）：micro 只剩近景细纹项
	float micro = 1.0
		+ (lum_fine - 0.34) * 0.42 * close_grass;
	vec3 col = sat * clamp(micro, 0.64, 1.38);

	// Close-range PBR grass grain beside runway
	vec3 grass_pbr = det_fine * vec3(0.95, 1.02, 0.88);
	float is_greenish = smoothstep(-0.02, 0.05, sat.g - sat.b);
	col = mix(col, mix(col, grass_pbr * (0.55 + sat_lum * 1.1), 0.58), close_grass * (0.35 + 0.55 * is_greenish));

	// Rugged granite cliffs on steep Lantau ridges
	float cliff = smoothstep(0.20, 0.48, slope);
	vec3 rock_tint = vec3(0.35, 0.34, 0.31) * (0.74 + 0.52 * lum_fine);
	col = mix(col, mix(col, rock_tint, 0.44), cliff);

	// Wet seawall / shoreline edge
	float shore = (1.0 - smoothstep(0.0, 3.0, v_world_pos.y)) * (1.0 - wmask);
	col *= mix(1.0, 0.78, shore * 0.62);

	// Mountain valley depth AO
	float valley_ao = mix(0.85, 1.05, smoothstep(0.0, 440.0, v_world_pos.y));
	col *= valley_ao;

	// Combine 2048^2 DEM normal（macro+mid 扰动已烘焙进 DEM 图）+ close micro-normal（同样距离门控，中立编码 (0.5,0.5,1.0) 解码后为零扰动）
	vec3 dn_fine_raw = vec3(0.5, 0.5, 1.0);
	if (cam_dist < 900.0 * detail_dist_scale) {
		dn_fine_raw = texture(detail_normal, uv_fine).rgb;
	}
	vec3 dn_fine = dn_fine_raw * 2.0 - 1.0;
	vec3 pert = (dn_fine * close_grass * 0.60) * 0.52;
	vec3 final_world_n = normalize(vec3(world_n.x + pert.x, world_n.y, world_n.z + pert.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(final_world_n, 0.0)).xyz);

	// Physically-inspired Rayleigh + Mie solar forward-scattering aerial perspective
	float sun_dot = max(dot(view_ray, normalize(sun_dir)), 0.0);
	float mie = pow(sun_dot, 5.0) * 0.55;
	vec3 scatter_col = mix(haze_color, sun_haze_color, mie);
	float haze_dist = max(0.0, cam_dist - 1400.0);
	float alt_atten = exp(-max(v_world_pos.y, 0.0) * 0.00052);
	float haze = 1.0 - exp(-haze_dist * haze_density * (0.48 + 0.52 * alt_atten));
	col = mix(col, scatter_col, clamp(haze * 0.80, 0.0, 0.80));

	ALBEDO = col;
	ROUGHNESS = mix(0.92, 0.76, cliff + shore * 0.4);
	METALLIC = 0.0;
	SPECULAR = mix(0.24, 0.42, shore);
}
