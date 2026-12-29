shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D emission_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 tint_color : source_color = vec3(1.0, 1.0, 1.0);
uniform float use_vertex_color = 1.0;
uniform float roughness_wall = 0.56;
uniform float roughness_glass = 0.14;
uniform float metallic_glass = 0.38;
uniform float glass_bias = 0.0;
uniform float ao_strength = 0.30;
uniform float has_roof_band = 1.0;
uniform float world_facade_uv = 0.0;
uniform float emission_energy = 0.0;

uniform vec3 sun_dir = vec3(0.613, 0.719, 0.326);
uniform vec3 haze_color : source_color = vec3(0.54, 0.70, 0.88);
uniform vec3 sun_haze_color : source_color = vec3(0.95, 0.88, 0.76);
uniform float haze_density = 0.000018;

varying vec3 v_world_pos;
varying vec3 v_world_norm;
varying float v_local_y;
varying vec3 v_inst_col;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_norm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_local_y = VERTEX.y;
	v_inst_col = mix(vec3(1.0), COLOR.rgb, use_vertex_color) * tint_color;
}

void fragment() {
	vec2 uv_s = UV;
	if (world_facade_uv > 0.5) {
		float horiz = (abs(v_world_norm.x) > abs(v_world_norm.z)) ? v_world_pos.z : v_world_pos.x;
		uv_s = vec2(horiz * 0.032, v_world_pos.y * 0.048);
	} else if (has_roof_band < 0.5) {
		// Remap unit-box UV.y [0..1] into the atlas facade region [0.19..1.0] so landmarks never show roof band on side walls!
		uv_s = vec2(UV.x, 0.19 + UV.y * 0.81);
	}
	vec3 tex = texture(albedo_tex, uv_s).rgb;
	vec3 em_tex = texture(emission_tex, uv_s).rgb;

	// Atlas layout: V < 0.175 is weathered gravel/concrete roof; V >= 0.175 is facade mullions + glass
	float is_roof = has_roof_band * (1.0 - smoothstep(0.165, 0.180, UV.y));
	// Detect glass panes from cool blue-cyan dominance over neutral warm walls
	float blue_dom = tex.b - max(tex.r, tex.g * 0.94);
	float is_glass = clamp((1.0 - is_roof) * smoothstep(-0.01 - glass_bias, 0.06 - glass_bias, blue_dom), 0.0, 1.0);

	vec3 col = tex * mix(v_inst_col, vec3(0.94, 0.94, 0.92), is_roof * 0.75);

	// Subtle street-canyon vertical ground ambient occlusion (darker near street level, sunlit near top)
	float street_ao = mix(1.0 - ao_strength, 1.03, smoothstep(0.0, 0.42, v_local_y));
	col *= mix(street_ao, 1.0, is_roof);

	// Crisp Fresnel sky reflection glint on glass curtain walls
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 3.6);
	vec3 sky_refl = mix(haze_color * 1.15, sun_haze_color, 0.25);
	col = mix(col, sky_refl, is_glass * fres * 0.46);

	// Exact same Rayleigh + Mie coastal aerial perspective as terrain.gdshader & water.gdshader!
	vec3 to_pos = v_world_pos - CAMERA_POSITION_WORLD;
	float cam_dist = length(to_pos);
	vec3 view_ray = to_pos / max(cam_dist, 0.001);
	float sun_dot = max(dot(view_ray, normalize(sun_dir)), 0.0);
	float mie = pow(sun_dot, 6.0) * 0.36;
	vec3 scatter_col = mix(haze_color, sun_haze_color, mie);
	float haze_dist = max(0.0, cam_dist - 2200.0);
	float alt_atten = exp(-max(v_world_pos.y, 0.0) * 0.00055);
	float haze = 1.0 - exp(-haze_dist * haze_density * (0.45 + 0.55 * alt_atten));
	float haze_clamped = clamp(haze * 0.84, 0.0, 0.84);
	col = mix(col, scatter_col, haze_clamped);

	vec3 em = em_tex * emission_energy * (1.0 - is_roof) * (1.0 - haze_clamped * 0.65);

	ALBEDO = col;
	EMISSION = em;
	ROUGHNESS = mix(mix(roughness_wall, roughness_glass, is_glass), 0.88, is_roof);
	METALLIC = mix(0.05, metallic_glass, is_glass) * (1.0 - is_roof);
	SPECULAR = mix(0.32, 0.68, is_glass) * (1.0 - is_roof * 0.5);
}
