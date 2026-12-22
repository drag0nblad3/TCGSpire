shader_type canvas_item;
// Red edge light over a fight: `hurt` jumps on each hit you take, `low` pulses while your HP is low.
uniform vec4 tint : source_color = vec4(1.0, 0.17, 0.42, 1.0);
uniform float hurt = 0.0;
uniform float low = 0.0;

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float d = pow(abs(p.x), 3.0) * 0.8 + pow(abs(p.y), 5.0) * 0.8;
	float beat = 0.55 + 0.45 * sin(TIME * 3.4);
	COLOR = vec4(tint.rgb, clamp(d * (hurt * 0.75 + low * 0.38 * beat), 0.0, 0.8));
}
