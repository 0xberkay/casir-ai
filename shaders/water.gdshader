// ÇAŞIR-AI stream water (dere). Ribbon mesh from TerrainFeatures.build_water_mesh():
//   UV.x across the stream 0..1, UV.y metres downstream, UV2.x ribbon width (m), COLOR.a end fade.
// Refraction of the opaque scene + depth-based absorption, procedural flowing ripples,
// sky reflections via the environment radiance (low roughness), thin foam at the banks.
shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 scatter_color = vec3(0.16, 0.20, 0.15);
uniform vec3 absorption = vec3(1.9, 1.15, 0.95); // per metre of water seen through (red goes first)
uniform float flow_speed = 0.55;   // m/s along the stream
uniform float ripple_strength = 0.35;
uniform float refraction = 0.035;
uniform float foam_amount = 0.5;

varying vec2 ribbon;     // (across in metres, along in metres)
varying float fade;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

// ripple height field in ribbon space, advected downstream
float ripples(vec2 p, float t) {
	float h = vnoise(p * vec2(2.2, 1.1) - vec2(0.0, t * flow_speed * 1.1)) * 0.55;
	h += vnoise(p * vec2(4.7, 3.1) + vec2(1.7, -t * flow_speed * 1.6)) * 0.3;
	h += vnoise(p * vec2(9.3, 7.9) + vec2(-3.1, -t * flow_speed * 2.3)) * 0.15;
	return h;
}

void vertex() {
	ribbon = vec2((UV.x - 0.5) * UV2.x, UV.y);
	fade = COLOR.a;
}

void fragment() {
	float t = TIME;
	vec2 p = ribbon;
	float e = 0.04;
	float h0 = ripples(p, t);
	float hx = ripples(p + vec2(e, 0.0), t) - h0;
	float hy = ripples(p + vec2(0.0, e), t) - h0;
	vec3 n_ts = normalize(vec3(-hx / e * ripple_strength * 0.1, -hy / e * ripple_strength * 0.1, 1.0));
	NORMAL_MAP = n_ts * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;

	// water thickness along the view ray (scene depth behind minus water surface depth)
	float raw = texture(depth_tex, SCREEN_UV).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	vec4 vp = INV_PROJECTION_MATRIX * ndc;
	float scene_d = -vp.z / vp.w;
	float water_d = -VERTEX.z;
	float thick = max(scene_d - water_d, 0.0);

	// refracted background (skip offsets that would sample something in front of the water)
	vec2 ofs = n_ts.xy * refraction * clamp(thick, 0.0, 1.0);
	vec2 ruv = SCREEN_UV + ofs;
	float raw2 = texture(depth_tex, ruv).r;
	vec4 vp2 = INV_PROJECTION_MATRIX * vec4(ruv * 2.0 - 1.0, raw2, 1.0);
	if (-vp2.z / vp2.w < water_d) {
		ruv = SCREEN_UV;
	} else {
		thick = max(-vp2.z / vp2.w - water_d, 0.0);
	}
	vec3 bg = textureLod(screen_tex, ruv, 0.0).rgb;
	vec3 trans = exp(-absorption * thick);

	// foam: thin broken line where the water meets the bank, plus a little on ripple crests
	float shore = 1.0 - smoothstep(0.0, 0.12, thick);
	float fn = vnoise(p * vec2(6.0, 3.0) - vec2(0.0, t * flow_speed * 1.4));
	float foam = clamp(shore * smoothstep(0.35, 0.75, fn) + smoothstep(0.82, 0.95, h0) * 0.25, 0.0, 1.0) * foam_amount;

	ALBEDO = mix(scatter_color * (1.0 - trans), vec3(0.85, 0.86, 0.82), foam);
	EMISSION = bg * trans * (1.0 - foam);
	ROUGHNESS = mix(0.04, 0.6, foam);
	METALLIC = 0.0;
	SPECULAR = 0.5;
	// soft contact with the banks and the spring / map-edge ends
	ALPHA = smoothstep(0.0, 0.06, thick) * fade;
}
