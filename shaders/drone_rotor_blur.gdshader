shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

void fragment() {
	vec2 center = UV * 2.0 - 1.0;
	float radius = length(center);
	float inside = smoothstep(0.13, 0.27, radius) * (1.0 - smoothstep(0.94, 1.0, radius));
	float angle = atan(center.y, center.x + 0.00001);
	float blades = pow(0.5 + 0.5 * cos(2.0 * angle - 2.5 * radius), 3.0);
	float tip = smoothstep(0.77, 0.83, radius) * (1.0 - smoothstep(0.89, 0.96, radius));
	vec3 carbon = mix(vec3(0.04, 0.06, 0.08), vec3(0.43, 0.49, 0.54), blades);
	ALBEDO = mix(carbon, vec3(1.0, 0.42, 0.10), tip);
	ALPHA = inside * (0.16 + 0.34 * blades + 0.34 * tip);
}
