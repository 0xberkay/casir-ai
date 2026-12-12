// ÇAŞIR-AI terrain: 6-layer PBR blend (Poly Haven CC0 textures in Texture2DArrays).
// Layers: 0 sparse_grass (lush), 1 grass_ground (mixed steppe), 2 brown_mud_dry (soil),
//         3 rocky_trail_02 (gravel), 4 rock_boulder_dry (rock), 5 withered_grass (straw).
// Surface map: R lush, G dry (split 1/5 by noise), B soil, A gravel; rock from slope.
// Feature map: R rock outcrop (taşlık / cut banks), G wet ground (dere kenarı), B under water.
// Trail map (4 px/m): animal-trail wear -> bare, compacted soil.
// Feature A: forest-floor litter under tree crowns (pine needles / leaf litter).
// Height-based blending (disp channel) + dual-scale rotated sampling to hide tiling.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2DArray albedo_arr : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_arr : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray rad_arr : filter_linear_mipmap_anisotropic, repeat_enable; // R rough, G ao, B disp
uniform sampler2D surface_map : filter_linear, repeat_disable;
uniform vec2 map_origin = vec2(-250.0);
uniform vec2 map_size = vec2(501.0);
uniform bool use_surface_map = true;
uniform sampler2D feature_map : filter_linear, repeat_disable, hint_default_black;
uniform vec3 wet_tint = vec3(0.58, 0.58, 0.55);
uniform sampler2D trail_map : filter_linear_mipmap, repeat_disable, hint_default_black;
uniform vec3 trail_tint = vec3(0.86, 0.82, 0.76);
uniform vec3 litter_tint = vec3(0.74, 0.58, 0.44);

uniform vec4 tile_a = vec4(3.0, 3.5, 3.0, 3.0); // metres per repeat, layers 0-3
uniform float tile_rock = 5.0;
uniform float tile_straw = 3.0;
uniform vec3 straw_tint = vec3(0.75, 0.73, 0.57);
uniform vec3 rock_tint = vec3(0.72, 0.68, 0.62);
uniform float rock_start = 0.895;  // normal.y where rock begins (~26.5 deg; relief gain steepened slopes)
uniform float rock_end = 0.80;     // full rock (~37 deg)
uniform float blend_sharpness = 0.32;
uniform float tile_mult = 1.0;       // backdrop uses larger repeats
uniform float normal_strength = 1.0;
uniform float macro_strength = 0.18;
uniform vec3 lush_tint = vec3(0.87, 1.15, 0.83);
uniform vec3 dry_tint = vec3(0.94, 0.99, 0.89);

varying vec3 wpos;
varying vec3 wnrm;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm2(vec2 p) { return vnoise(p) * 0.6 + vnoise(p * 2.13 + 7.1) * 0.3 + vnoise(p * 4.7 - 3.3) * 0.1; }

// Distance to the boundary between the two nearest warped soil polygons.
float crack_edge(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 closest = vec2(10.0);
	vec2 second = vec2(10.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 delta = vec2(float(x), float(y));
			vec2 cell = i + delta;
			vec2 sample_pos = delta + 0.15 + 0.70 * vec2(hash(cell), hash(cell + 39.71)) - f;
			float d = dot(sample_pos, sample_pos);
			if (d < dot(closest, closest)) {
				second = closest;
				closest = sample_pos;
			} else if (d < dot(second, second)) {
				second = sample_pos;
			}
		}
	}
	return dot(0.5 * (closest + second), normalize(second - closest));
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Two decorrelated samples of one layer, mixed by a low-frequency noise.
void sample_layer(float layer, float tile, vec2 xz, float mixv, out vec3 alb, out vec3 nrm, out vec3 rad) {
	tile *= tile_mult;
	vec2 uv1 = xz / tile;
	const float c = 0.8253, s = 0.5646; // ~34 deg
	vec2 uv2 = mat2(vec2(c, -s), vec2(s, c)) * (xz / (tile * 2.7)) + vec2(0.37, 0.71);
	vec3 a1 = texture(albedo_arr, vec3(uv1, layer)).rgb;
	vec3 a2 = texture(albedo_arr, vec3(uv2, layer)).rgb;
	vec3 n1 = texture(normal_arr, vec3(uv1, layer)).rgb;
	vec3 n2 = texture(normal_arr, vec3(uv2, layer)).rgb;
	vec3 r1 = texture(rad_arr, vec3(uv1, layer)).rgb;
	vec3 r2 = texture(rad_arr, vec3(uv2, layer)).rgb;
	// rotate the second normal back into tangent frame
	vec2 nn2 = n2.xy * 2.0 - 1.0;
	nn2 = mat2(vec2(c, s), vec2(-s, c)) * nn2;
	n2 = vec3(nn2 * 0.5 + 0.5, n2.z);
	alb = mix(a1, a2, mixv);
	nrm = mix(n1, n2, mixv);
	rad = mix(r1, r2, mixv);
}

void fragment() {
	vec2 xz = wpos.xz;
	vec4 w;
	if (use_surface_map) {
		vec2 suv = (xz - map_origin + 0.5) / map_size;
		w = texture(surface_map, suv);
	} else {
		// backdrop: altitude + noise driven
		float n = fbm2(xz * 0.004);
		float alt = smoothstep(80.0, 420.0, wpos.y + n * 90.0);
		w = vec4((1.0 - alt) * (0.32 + 0.94 * n), 0.45 + 0.22 * (1.0 - n), 0.13 + 0.26 * alt, 0.3 * alt);
	}
	// break up map pixel edges
	float bn = fbm2(xz * 0.35) - 0.5;
	float bn2 = fbm2(xz * 1.7 + 5.0) - 0.5;
	w = max(w + vec4(bn, -bn, bn * 0.6 + bn2 * 0.5, -bn * 0.6 - bn2 * 0.3) * 0.3, vec4(0.0));
	float trail = 0.0;
	if (use_surface_map) {
		trail = texture(trail_map, (xz - map_origin + 0.5) / map_size).r;
		if (trail > 0.004) {
			// ragged tread edges, tufts surviving in the middle
			trail = clamp(trail * (1.15 + (fbm2(xz * 2.6 + 9.0) - 0.5) * 1.1), 0.0, 1.0);
			w = mix(w, vec4(0.0, 0.08, 1.0, 0.2), trail);
		}
		vec4 f2 = texture(feature_map, (xz - map_origin + 0.5) / map_size);
		if (f2.a > 0.004) {
			w = mix(w, vec4(0.05, 0.75, 0.45, 0.02), f2.a * 0.85);
		}
	}
	float rock = smoothstep(rock_start, rock_end, normalize(wnrm).y);
	vec4 feat = vec4(0.0);
	if (use_surface_map) {
		feat = texture(feature_map, (xz - map_origin + 0.5) / map_size);
		if (feat.r > 0.004) {
			// outcrop edges broken up so slabs don't follow the 1 m map grid
			float on = fbm2(xz * 0.9 + 17.0) - 0.5;
			rock = max(rock, smoothstep(0.25, 0.6, feat.r + on * 0.35));
		}
	}
	if (!use_surface_map) rock = smoothstep(0.80, 0.62, normalize(wnrm).y) * 0.6 + smoothstep(420.0, 750.0, wpos.y) * 0.35;
	// Late-spring regrowth on moist slopes, with broken bare patches through last year's thatch.
	float pasture = fbm2(xz * 0.038 + vec2(23.0, -5.0));
	float spring = smoothstep(0.39, 0.72, pasture + feat.g * 0.63);
	float exposure = smoothstep(0.35, 0.68, 0.67 * fbm2(xz * 0.18 + 32.0)
		+ 0.33 * fbm2(xz * 1.06 + 5.0)) * (1.0 - feat.g);
	float regrowth = w.y * spring * 0.57 * (1.0 - rock);
	float bare_patch = (w.y - regrowth) * exposure * 0.50;
	w.x += regrowth;
	w.y -= regrowth + bare_patch;
	w.z += bare_patch;
	float tot = max(w.x + w.y + w.z + w.w, 1e-3);
	w = w / tot * (1.0 - rock);

	float dist = length(CAMERA_POSITION_WORLD - wpos);
	float mixv = clamp(fbm2(xz * 0.07) * 1.6 - 0.3, 0.0, 1.0);
	mixv = mix(mixv, 0.6, smoothstep(40.0, 160.0, dist)); // far: favour the larger scale

	float straw_mix = smoothstep(0.35, 0.65, fbm2(xz * 0.025 + 31.0));
	float ws[6] = float[6](w.x, w.y * (1.0 - straw_mix), w.z, w.w, rock, w.y * straw_mix);
	float tiles[6] = float[6](tile_a.x, tile_a.y, tile_a.z, tile_a.w, tile_rock, tile_straw);
	vec3 A[6]; vec3 N[6]; vec3 R[6];
	float hmax = -1.0;
	float hs[6];
	for (int i = 0; i < 6; i++) {
		if (ws[i] > 0.02) {
			sample_layer(float(i), tiles[i], xz, mixv, A[i], N[i], R[i]);
			hs[i] = ws[i] + R[i].b * 0.5;
		} else {
			A[i] = vec3(0.0); N[i] = vec3(0.5, 0.5, 1.0); R[i] = vec3(1.0, 1.0, 0.0);
			hs[i] = -1.0;
		}
		hmax = max(hmax, hs[i]);
	}
	A[5] *= straw_tint;
	A[4] *= rock_tint;
	vec3 alb = vec3(0.0), nrm = vec3(0.0), rad = vec3(0.0);
	float wsum = 0.0;
	for (int i = 0; i < 6; i++) {
		float b = max(hs[i] - (hmax - blend_sharpness), 0.0);
		alb += A[i] * b; nrm += N[i] * b; rad += R[i] * b; wsum += b;
	}
	alb /= wsum; nrm /= wsum; rad /= wsum;
	// tints + macro variation
	alb *= mix(vec3(1.0), lush_tint, w.x) * mix(vec3(1.0), dry_tint, w.y);
	float macro = fbm2(xz * 0.012) - 0.5;
	alb *= 1.0 + macro * macro_strength * 2.0;
	alb = mix(alb, alb * vec3(1.03, 1.0, 0.9), clamp(fbm2(xz * 0.03 + 11.0) - 0.4, 0.0, 1.0));

	alb *= mix(vec3(1.0), trail_tint, trail);
	if (feat.a > 0.004) {
		// needle / leaf litter: straw + soil layers, warmer and darker under the canopy
		float lit = clamp(feat.a * (1.0 + (fbm2(xz * 0.8 + 41.0) - 0.5) * 0.7), 0.0, 1.0);
		alb *= mix(vec3(1.0), litter_tint, lit);
	}
	// wet stream banks / bed: darker, glossier
	if (feat.g > 0.004) {
		float wet = clamp(feat.g * (0.85 + (fbm2(xz * 1.3 + 3.0) - 0.5) * 0.6), 0.0, 1.0);
		alb *= mix(vec3(1.0), wet_tint, wet);
		alb = mix(alb, alb * vec3(0.85, 0.9, 0.82), feat.b);
		rad.r = mix(rad.r, 0.32, wet * 0.75);
	}

	// Baked ground textures carry the larger grain. Add fine, irregular cracks to dry
	// exposed patches and let shallow rills follow the downhill normal on slopes.
	if (use_surface_map && dist < 37.0) {
		float local_fade = 1.0 - smoothstep(18.0, 37.0, dist);
		float soil = smoothstep(0.12, 0.55, w.z + w.w * 0.20) * (1.0 - feat.g);
		float crack = 0.0;
		if (soil > 0.015) {
			vec2 warp = vec2(vnoise(xz * 14.1), vnoise(xz * 14.1 + 19.8));
			float patch = smoothstep(0.38, 0.72, fbm2(xz * 1.75 + 13.0));
			float edge = crack_edge(xz * (6.6 + patch * 1.2) + warp * 0.21);
			crack = (1.0 - smoothstep(0.012, max(0.047, fwidth(edge) * 1.5), edge)) * patch * soil;
		}
		vec2 downhill = normalize(wnrm.xz + vec2(0.0001));
		vec2 across = vec2(downhill.y, -downhill.x);
		float trench = vnoise(vec2(dot(xz, across) * 3.5, dot(xz, downhill) * 0.44) + vec2(bn2 * 0.42));
		float slope = 1.0 - smoothstep(0.94, 0.99, normalize(wnrm).y);
		float rill = smoothstep(0.73, 0.91, trench) * slope * soil * fbm2(xz * 0.81 + 6.1);
		float depth = clamp((crack * 0.57 + rill * 0.42) * local_fade, 0.0, 0.63);
		alb *= 1.0 - depth;
		rad.g *= 1.0 - depth * 0.62;
	}
	ALBEDO = alb;
	ROUGHNESS = clamp(rad.r, 0.2, 1.0);
	AO = rad.g;
	AO_LIGHT_AFFECT = 0.3;
	SPECULAR = 0.35;
	NORMAL_MAP = nrm;
	NORMAL_MAP_DEPTH = normal_strength * mix(1.0, 0.5, smoothstep(60.0, 250.0, dist));
}
