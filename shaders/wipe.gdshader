shader_type canvas_item;
// Jacking in: the old screen breaks into blocks that burn off along a travelling edge.
uniform float progress = 0.0;
uniform vec4 cover : source_color = vec4(0.02, 0.03, 0.07, 1.0);
uniform vec4 edge : source_color = vec4(0.18, 0.95, 1.0, 1.0);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void fragment() {
	vec2 cell = floor(UV * vec2(12.0, 26.0));
	float when = hash(cell) * 0.55 + abs(cell.y / 26.0 - 0.45) * 0.75;
	float k = progress * 1.25 - when;
	float gone = step(0.0, k);
	float glow = exp(-abs(k) * 22.0);
	COLOR = vec4(mix(cover.rgb, edge.rgb, glow * 0.8), max((1.0 - gone) * cover.a, glow * 0.7 * gone * step(progress, 0.98)));
}
