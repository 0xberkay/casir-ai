shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_mask : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D roughness_tex : filter_linear_mipmap, repeat_enable;
uniform float wind_strength = 0.9;

varying float surface_dryness;

void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float phase = dot(p.xz, vec2(0.22, 0.31));
	float height = max(VERTEX.y, 0.0);
	float gust = 0.57 * sin(TIME * 1.65 + phase) + 0.28 * sin(TIME * 3.1 + phase * 1.7);
	vec3 direction = transpose(mat3(MODEL_MATRIX)) * vec3(0.83, 0.0, 0.55);
	VERTEX += normalize(direction) * gust * pow(height, 1.55) * 0.065 * wind_strength;
	surface_dryness = INSTANCE_CUSTOM.r;
}

void fragment() {
	vec4 surface = texture(albedo_mask, UV);
	ALBEDO = surface.rgb * COLOR.rgb * mix(vec3(1.0), vec3(1.12, 1.03, 0.79), surface_dryness);
	ROUGHNESS = texture(roughness_tex, UV).g;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 0.38;
	SPECULAR = 0.24;
	BACKLIGHT = ALBEDO * 0.23;
	ALPHA = surface.a;
	ALPHA_SCISSOR_THRESHOLD = 0.47;
}
