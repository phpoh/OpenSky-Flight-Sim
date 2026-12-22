shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

uniform sampler2D cloud_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 sun_top_color : source_color = vec3(1.0, 0.985, 0.955);
uniform vec3 shade_bot_color : source_color = vec3(0.64, 0.73, 0.84);
uniform vec3 haze_color : source_color = vec3(0.60, 0.74, 0.90);
uniform float opacity = 0.68;

varying vec3 v_world_pos;
varying vec4 v_color;

void vertex() {
	// Camera-facing billboard preserving instance scale (works cleanly with MultiMesh)
	vec3 scale_v = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	vec3 world_center = MODEL_MATRIX[3].xyz;
	mat4 bb = mat4(
		vec4(INV_VIEW_MATRIX[0].xyz * scale_v.x, 0.0),
		vec4(INV_VIEW_MATRIX[1].xyz * scale_v.y, 0.0),
		vec4(INV_VIEW_MATRIX[2].xyz * scale_v.z, 0.0),
		vec4(world_center, 1.0)
	);
	v_world_pos = (bb * vec4(VERTEX, 1.0)).xyz;
	v_color = COLOR;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(v_world_pos, 1.0);
}

void fragment() {
	vec4 tex = texture(cloud_tex, UV);
	float cam_dist = length(CAMERA_POSITION_WORLD - v_world_pos);
	// Softly fade when flying right inside a puff (no hard billboard popping!) and at far horizon
	float near_fade = smoothstep(140.0, 620.0, cam_dist);
	float far_fade = 1.0 - smoothstep(12500.0, 22000.0, cam_dist);

	// Vertical cumulus self-shading: warm sunlit cloud crown, cool misty flat cloud base
	float crown = smoothstep(0.92, 0.12, UV.y);
	vec3 col = mix(shade_bot_color, sun_top_color, crown) * v_color.rgb;
	float haze = 1.0 - exp(-max(0.0, cam_dist - 4000.0) * 0.000045);
	col = mix(col, haze_color, clamp(haze * 0.65, 0.0, 0.65));

	ALBEDO = col;
	ALPHA = tex.a * opacity * near_fade * far_fade;
}
