shader_type spatial;
render_mode unshaded, fog_disabled, shadows_disabled, specular_disabled, cull_disabled;

uniform vec4 mask_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform bool cutout = false;
uniform bool compensate_tree_mips = false;
uniform float alpha_cut = 0.3;
uniform sampler2D coverage : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tree_coverage : source_color, filter_linear_mipmap_anisotropic, repeat_disable;

void fragment() {
	if (cutout) {
		float opacity;
		if (compensate_tree_mips) {
			opacity = texture(tree_coverage, UV).a;
			opacity *= 1.0 + max(textureQueryLod(tree_coverage, UV).x, 0.0) * 0.28;
		} else {
			opacity = texture(coverage, UV).a;
		}
		if (opacity < alpha_cut) {
			discard;
		}
	}
	ALBEDO = mask_color.rgb;
}
