// ÇAŞIR-AI tree foliage cards (twig / clump atlas from tools/make_tree_textures.py).
// Normals are bent away from the crown in the mesh, so cards shade like a volume; back faces keep them.
// COLOR.r per-card tint, COLOR.g wind weight, COLOR.b wind phase. Per-instance variation from world position.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D leaf_atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 tint = vec3(1.0);
uniform vec3 tint_var = vec3(0.92, 1.0, 0.85);   // second colour mixed per tree / per card
uniform vec3 backlight_color = vec3(0.32, 0.38, 0.18);
uniform float alpha_cut = 0.42;
uniform float wind_strength = 0.12;
uniform float roughness = 0.75;

varying vec3 cvar;
varying float ao_h;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void vertex() {
	vec3 org = MODEL_MATRIX[3].xyz;
	float iv = hash(org.xz);
	float w = COLOR.g;
	float ph = COLOR.b * 6.28 + iv * 12.0;
	VERTEX += vec3(sin(TIME * 1.3 + ph), sin(TIME * 2.1 + ph * 0.7) * 0.4, cos(TIME * 1.1 + ph)) * w * wind_strength;
	cvar = mix(vec3(1.0), tint_var, clamp(iv * 0.7 + COLOR.r * 0.5, 0.0, 1.0)) * (0.86 + 0.22 * COLOR.r);
	ao_h = w;
}

void fragment() {
	vec4 tex = texture(leaf_atlas, UV);
	// keep distant (mipmapped) cards from thinning out
	float lod = textureQueryLod(leaf_atlas, UV).x;
	float a = tex.a * (1.0 + max(lod, 0.0) * 0.28);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;  // undo the automatic back-face flip: we want crown-bent normals both sides
	}
	ALBEDO = tex.rgb * tint * cvar;
	ALPHA = a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	ROUGHNESS = roughness;
	SPECULAR = 0.35;
	BACKLIGHT = backlight_color;
	AO = mix(0.55, 1.0, clamp(ao_h * 1.5, 0.0, 1.0));  // inner/lower crown darker
	AO_LIGHT_AFFECT = 0.4;
}
