shader_type canvas_item;
// The place a fight happens in, drawn behind the enemies: a far backdrop, haze at the horizon and
// a floor running toward you. place 0 = rainy skyline (layer 1), 1 = server hall (layer 2),
// 2 = the core shaft (layer 3 and below). `accent` is the enemy crew's colour.
uniform int place = 0;
uniform vec2 extent = vec2(700.0, 800.0);
uniform vec4 accent : source_color = vec4(0.18, 0.95, 1.0, 1.0);
uniform vec4 accent2 : source_color = vec4(1.0, 0.17, 0.84, 1.0);
uniform vec4 dark : source_color = vec4(0.02, 0.03, 0.07, 1.0);
uniform float horizon = 0.56;
uniform float speed = 1.0;  // 0 = still (battery saver)
uniform float danger = 0.0; // enemy turn / lethal: the light turns hostile

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

// One row of buildings: x cell = one block, height from its hash, lit windows. rgb = light, a = solid.
vec4 skyline(vec2 p, float cells, float low, float high, float seed, float t) {
	float x = p.x * cells + seed * 7.3;
	float id = floor(x);
	float h = low + (high - low) * hash(vec2(id, seed));
	float inset = smoothstep(0.0, 0.02, fract(x)) * smoothstep(1.0, 0.98, fract(x));
	float solid = step(p.y, h) * inset;
	vec2 w = vec2(fract(x) * 5.0, p.y * cells * 5.0);
	vec2 wid = floor(w);
	float pane = step(0.25, fract(w.x)) * step(fract(w.x), 0.75) * step(0.3, fract(w.y)) * step(fract(w.y), 0.7);
	float r = hash(wid + id * 13.0 + seed);
	float lit = step(0.72, r) * (0.55 + 0.45 * step(0.12, fract(r * 91.0 + t * 0.05)));
	float roof = smoothstep(0.012, 0.0, abs(p.y - h)) * inset;
	vec3 tint = mix(accent.rgb, accent2.rgb, step(0.8, hash(vec2(id, seed + 3.0))));
	return vec4(tint * (pane * lit * 0.55 + roof * 0.5) * solid, solid);
}

void fragment() {
	float t = TIME * speed;
	vec3 light = mix(accent.rgb, vec3(1.0, 0.12, 0.25), danger * 0.75);
	vec2 uv = UV;
	float aspect = extent.x / extent.y;
	float up = (horizon - uv.y) / aspect;          // height above the horizon, in widths
	vec3 col = dark.rgb;
	float haze = exp(-abs(up) * 5.0);
	if (up > 0.0) {
		col += light * 0.24 * exp(-up * 2.0);
		if (place == 0) {
			vec4 far = skyline(vec2(uv.x + 0.02 * sin(t * 0.03), up), 13.0, 0.16, 0.60, 1.0, t);
			col = mix(col, dark.rgb * 1.3 + light * 0.06 + far.rgb * 0.75, far.a);
			vec4 near = skyline(vec2(uv.x, up), 7.0, 0.04, 0.30, 5.0, t);
			col = mix(col, dark.rgb * 0.7 + near.rgb * 1.1, near.a);
			// Rain.
			vec2 rp = vec2(uv.x * 60.0 + up * 6.0, up * 5.0 + t * 2.6);
			float drop = step(0.965, hash(vec2(floor(rp.x), floor(rp.y)))) * smoothstep(0.5, 0.45, abs(fract(rp.x) - 0.5)) * fract(rp.y);
			col += light * drop * 0.16;
		} else if (place == 1) {
			// Racks: tall columns receding to the middle, LEDs ticking.
			float side = abs(uv.x - 0.5) * 2.0;
			float depth = 1.0 / (side + 0.12);
			float rack = depth * 3.0;
			float id = floor(rack);
			float top = 0.16 + side * 0.75;
			float solid = step(up, top) * step(0.12, fract(rack));
			vec2 led = vec2(fract(rack) * 7.0, up * 60.0 / (0.35 + side));
			float r = hash(floor(led) + vec2(id * 5.0, step(0.5, uv.x) * 31.0));
			float on = step(0.6, r) * step(0.4, fract(r * 57.0 + floor(t * (1.0 + 3.0 * r)) * 0.37));
			float dot_ = step(0.3, fract(led.x)) * step(fract(led.x), 0.7) * step(0.35, fract(led.y)) * step(fract(led.y), 0.65);
			vec3 tint = mix(light, accent2.rgb, step(0.9, r));
			col = mix(col, dark.rgb * (0.7 + 0.5 * side) + tint * dot_ * on * (0.25 + 0.5 * side), solid);
			col += light * smoothstep(0.01, 0.0, abs(up - top)) * 0.35;
			col += light * 0.22 * exp(-side * 9.0) * exp(-up * 3.0);
		} else {
			// The shaft: rings of light falling away around a white-hot thread.
			vec2 q = vec2((uv.x - 0.5) * 1.25, up - 0.42);
			float d = length(q);
			float a = atan(q.y, q.x);
			float ring = fract(log(d + 0.02) * 3.2 - t * 0.12);
			float seg = step(0.25, fract(a * 1.9099 + floor(log(d + 0.02) * 3.2 - t * 0.12) * 0.37 + t * 0.02));
			col += mix(light, accent2.rgb, 0.35 + 0.35 * sin(a * 2.0 + t * 0.2)) * smoothstep(0.09, 0.0, abs(ring - 0.5)) * seg * 0.4 * smoothstep(0.02, 0.25, d);
			col += light * 0.05 / (d * d * 14.0 + 0.1);
			col += light * exp(-abs(q.x) * 60.0) * 0.35;
		}
	} else {
		// Floor: perspective grid sliding toward you, mirror sheen under the horizon.
		float z = 0.10 / (-up + 0.012);
		vec2 g = vec2((uv.x - 0.5) * z * 9.0, z * 3.0 + t * 0.22);
		vec2 f = abs(fract(g) - 0.5);
		vec2 wide = fwidth(g) * 1.1;
		float line = max(smoothstep(0.5 - wide.x - 0.015, 0.5, f.x), smoothstep(0.5 - wide.y - 0.015, 0.5, f.y));
		float fade = smoothstep(9.0, 0.6, z);
		col += light * line * 0.38 * fade;
		float pulse = pow(0.5 + 0.5 * sin(g.y * 0.8 - t * 1.4), 24.0);
		col += accent2.rgb * line * pulse * 0.5 * fade;
		col += light * 0.10 * exp(up * 7.0);
	}
	col += light * haze * (0.20 + 0.12 * danger) + vec3(1.0) * exp(-abs(up) * 90.0) * 0.12;
	// Soft edges so the frame reads as a window, and less light where the cards and numbers sit.
	vec2 e = min(uv, 1.0 - uv) * extent;
	float edge = smoothstep(0.0, 34.0, min(e.x, e.y));
	COLOR = vec4(col * mix(0.55, 1.0, edge), 0.92);
}
