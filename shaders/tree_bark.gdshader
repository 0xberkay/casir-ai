// ÇAŞIR-AI tree bark (procedural trees, scripts/environment/tree_builder.gd).
// COLOR.r blends lower -> upper bark (e.g. sarıçam grey plates -> orange flakes), COLOR.g = wind weight.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_lower : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_lower : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D albedo_upper : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_upper : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 tint = vec3(1.0);
uniform float wind_strength = 0.06;

varying float upper;
varying float inst_var;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void vertex() {
	vec3 org = MODEL_MATRIX[3].xyz;
	inst_var = hash(org.xz);
	float w = COLOR.g * COLOR.g;
	float ph = inst_var * 6.28;
	VERTEX.xz += vec2(sin(TIME * 0.9 + ph), cos(TIME * 0.7 + ph * 1.3)) * w * wind_strength;
	upper = COLOR.r;
}

void fragment() {
	vec3 a = texture(albedo_lower, UV).rgb;
	vec3 n = texture(normal_lower, UV).rgb;
	if (upper > 0.01) {
		vec3 a2 = texture(albedo_upper, UV).rgb;
		vec3 n2 = texture(normal_upper, UV).rgb;
		float m = smoothstep(0.0, 1.0, upper + (a.r - 0.3) * 0.6);
		a = mix(a, a2, m);
		n = mix(n, n2, m);
	}
	ALBEDO = a * tint * (0.88 + 0.24 * inst_var);
	NORMAL_MAP = n;
	NORMAL_MAP_DEPTH = 1.4;
	ROUGHNESS = 0.92;
	SPECULAR = 0.3;
}
