// Grass tufts (Poly Haven CC0 geometry) drawn via MultiMesh.
// INSTANCE_CUSTOM: r = dryness 0..1, g = brightness tint, b = hue jitter, a = wind phase.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_green : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D albedo_dry : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D alpha_tex : hint_default_white, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform sampler2D rough_tex : hint_default_white, filter_linear_mipmap;
uniform float wind_strength = 0.05;
uniform vec2 wind_dir = vec2(0.8, 0.35);
uniform float wind_speed = 1.4;
uniform vec3 green_tint = vec3(0.92, 0.95, 0.85);

varying vec4 ic;

void vertex() {
	ic = INSTANCE_CUSTOM;
	float h = max(VERTEX.y, 0.0);
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * wind_speed + dot(wp.xz, vec2(0.21, 0.13)) + ic.a * 6.283;
	float gust = 0.6 + 0.4 * sin(TIME * 0.35 + wp.x * 0.02);
	float sway = (sin(t) + 0.35 * sin(t * 2.7 + 1.3)) * wind_strength * gust * h * h * 10.0;
	vec3 local_dir = normalize(inverse(mat3(MODEL_MATRIX)) * vec3(wind_dir.x, 0.0, wind_dir.y));
	VERTEX.xz += local_dir.xz * sway;
}

void fragment() {
	vec4 gt = texture(albedo_green, UV);
	ALPHA = texture(alpha_tex, UV).r;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	ALPHA_ANTIALIASING_EDGE = 0.25;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(textureSize(alpha_tex, 0));
	vec3 g = gt.rgb * green_tint;
	vec3 d = texture(albedo_dry, UV).rgb;
	vec3 c = mix(g, d, smoothstep(0.0, 1.0, ic.r));
	c *= 0.82 + 0.36 * ic.g;
	c = mix(c, c * vec3(1.06, 1.0, 0.86), ic.b);
	ALBEDO = c;
	vec4 r = texture(rough_tex, UV);
	ROUGHNESS = clamp(r.g, 0.4, 1.0);
	AO = r.r;
	AO_LIGHT_AFFECT = 0.4;
	SPECULAR = 0.3;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	BACKLIGHT = c * 0.35;
}
