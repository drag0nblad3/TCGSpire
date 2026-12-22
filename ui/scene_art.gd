class_name SceneArt
extends Control
## Small animated illustrations for the quiet screens, drawn in code from the skin's colours:
## "hub" (the arcology skyline behind the title), "rest", "event", "treasure", "perk", "win", "flatline".

var scene := ""
var tint := Color.WHITE
## Seeds the emblem in "event".
var emblem := ""
var framed := true


func setup(scene_in: String, tint_in: Color, height: float = 190.0, emblem_in: String = "") -> SceneArt:
	scene = scene_in
	tint = tint_in
	emblem = emblem_in
	framed = scene != "hub"
	custom_minimum_size = Vector2(0 if scene == "hub" else 560, height)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL if scene == "hub" else Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	return self


func _process(_dt: float) -> void:
	if is_visible_in_tree():
		queue_redraw()


## Same number for the same (i, salt), 0..1.
static func _h(i: int, salt: int) -> float:
	return float(absi(hash(Vector2i(i, salt))) % 1000) / 999.0


func _draw() -> void:
	var t := Time.get_ticks_msec() / 1000.0
	var w := size.x
	var h := size.y
	if framed:
		var plate := StyleBoxFlat.new()
		plate.bg_color = Color(Palette.CARD_BG, 0.92)
		plate.set_corner_radius_all(maxi(Palette.RADIUS, 6))
		draw_style_box(plate, Rect2(Vector2.ZERO, size))
	match scene:
		"hub":
			_glow(Vector2(w * 0.5, h * 0.92), h * 1.05, tint, 0.16)
			_skyline(t, h, 0.34, 0.86, 26, 11, 0.55)
			_skyline(t, h, 0.10, 0.50, 17, 4, 0.95)
			_spire(Vector2(w * 0.5, h), h * 0.97, t)
			for i in 5:  # traffic
				var y := h * (0.42 + 0.09 * i)
				var x := fposmod(t * (26.0 + 17.0 * i) * (1 if i % 2 else -1) + i * 190.0, w + 60.0) - 30.0
				draw_line(Vector2(x, y), Vector2(x + 13, y), Color(Palette.ENEMY if i % 2 else tint, 0.8), 2.0)
		"rest": _rest(t, w, h)
		"event":
			_glow(Vector2(w * 0.5, h * 0.5), h * 0.9, tint, 0.14)
			_skyline(t, h, 0.08, 0.34, 20, 7, 0.9)
			for i in 4:
				var k := fposmod(t * 0.35 + i * 0.25, 1.0)
				draw_arc(Vector2(w * 0.5, h * 0.47), 50.0 + k * w * 0.42, 0, TAU, 72, Color(tint, 0.38 * (1.0 - k)), 2.0, true)
			Sigil.draw(self, Vector2(w * 0.5, h * 0.47), h * 0.33, emblem, tint, t)
			_wave(t, h * 0.90, w, 5.0, Color(tint, 0.6))
		"treasure":
			var c := Vector2(w * 0.5, h * 0.62)
			for i in 14:
				var a := -PI + PI * (i + 0.5) / 14.0 + sin(t * 0.4) * 0.05
				draw_colored_polygon(PackedVector2Array([c, c + Vector2.from_angle(a - 0.05) * h * 1.2, c + Vector2.from_angle(a + 0.05) * h * 1.2]), Color(tint, 0.05 + 0.05 * sin(t * 1.7 + i * 1.9) ** 2))
			_glow(c, h * 0.6, tint, 0.3)
			_box(Rect2(c.x - 78, c.y, 156, h * 0.28))
			draw_colored_polygon(PackedVector2Array([c + Vector2(-78, -2), c + Vector2(-96, -34), c + Vector2(96, -34), c + Vector2(78, -2)]), Palette.BUTTON.darkened(0.2))
			draw_polyline(PackedVector2Array([c + Vector2(-78, -2), c + Vector2(-96, -34), c + Vector2(96, -34), c + Vector2(78, -2)]), tint, 2.0, true)
			for i in 9:
				var k := fposmod(t * 0.4 + _h(i, 3), 1.0)
				draw_rect(Rect2(c + Vector2((_h(i, 1) - 0.5) * 130.0, -k * h * 0.6), Vector2(4, 4)), Color(tint, 1.0 - k))
		"perk":
			var c := Vector2(w * 0.5, h * 0.5)
			_glow(c, h * 0.8, tint, 0.18)
			for side in [-1.0, 1.0]:
				for i in 6:
					var y := c.y + (i - 2.5) * 19.0
					var bend: float = c.x + side * (76.0 + 22.0 * absf(i - 2.5))
					var pts := PackedVector2Array([Vector2(c.x + side * 48.0, y), Vector2(bend, y), Vector2(bend + side * 26.0, y + (i - 2.5) * 8.0), Vector2(c.x + side * w * 0.5, y + (i - 2.5) * 8.0)])
					draw_polyline(pts, Color(tint, 0.35), 2.0, true)
					var k := fposmod(t * 0.5 + _h(i, int(side) + 5), 1.0)
					var x := lerpf(c.x + side * w * 0.5, bend + side * 26.0, k)
					draw_circle(Vector2(x, y + (i - 2.5) * 8.0), 3.5, Color(tint.lightened(0.4), 1.0 - k * 0.3))
			_box(Rect2(c - Vector2(48, 58), Vector2(96, 116)))
			Sigil.draw(self, c, 32.0, "subroutine", tint, t)
		"win":
			_glow(Vector2(w * 0.5, h * 0.75), h * 1.2, tint, 0.34)
			for i in 16:
				var a := -PI + PI * i / 15.0
				var at := Vector2(w * 0.5, h * 0.8)
				draw_line(at, at + Vector2.from_angle(a) * w, Color(tint, 0.05 + 0.05 * sin(t + i * 2.0) ** 2), 9.0)
			_skyline(t, h, 0.12, 0.46, 20, 9, 1.0)
			_spire(Vector2(w * 0.5, h), h * 0.92, t)
		"flatline":
			for x in range(0, int(w), 28):
				draw_line(Vector2(x, 0), Vector2(x, h), Color(tint, 0.07))
			for y in range(0, int(h), 28):
				draw_line(Vector2(0, y), Vector2(w, y), Color(tint, 0.07))
			# Two last beats, then nothing. The sweep keeps running along the flat part.
			var pts := PackedVector2Array()
			for i in 141:
				var u := i / 140.0
				var y := 0.0
				for beat in [0.14, 0.34]:
					var d: float = (u - beat) * 60.0
					y += (-exp(-d * d) * 1.0 + 0.45 * exp(-(d - 1.6) * (d - 1.6))) * (1.0 if beat < 0.2 else 0.55)
				pts.append(Vector2(u * w, h * 0.56 + y * h * 0.38))
			draw_polyline(pts, Color(tint, 0.25), 7.0, true)
			draw_polyline(pts, tint, 2.5, true)
			var head := clampf(fposmod(t * 0.3, 1.25), 0.0, 1.0)
			draw_circle(pts[int(head * 140)], 6.0, tint.lightened(0.5))
	if framed:
		var frame := StyleBoxFlat.new()
		frame.draw_center = false
		frame.border_color = Color(tint, 0.55)
		frame.set_border_width_all(2)
		frame.set_corner_radius_all(maxi(Palette.RADIUS, 6))
		draw_style_box(frame, Rect2(Vector2.ZERO, size))


## A bunk, a lamp and a humming rig by a window on the city.
func _rest(t: float, w: float, h: float) -> void:
	var win := Rect2(w * 0.5, h * 0.12, w * 0.42, h * 0.5)
	draw_rect(win, Color(Palette.ENEMY, 0.10))
	for i in 11:
		var bh := win.size.y * (0.25 + 0.6 * _h(i, 21))
		var bx := win.position.x + win.size.x * i / 11.0
		draw_rect(Rect2(bx, win.end.y - bh, win.size.x / 11.0 - 2.0, bh), Color(Palette.CARD_BG).lerp(Palette.ENEMY, 0.16))
		for k in 5:
			if _h(i * 7 + k, 22) > 0.55:
				draw_rect(Rect2(bx + 4 + 9 * (k % 2), win.end.y - bh + 7 + k * 9, 4, 4), Color(Palette.ENERGY if k % 2 else Palette.ENEMY, 0.7))
	for i in 16:  # rain on the glass
		var k := fposmod(t * (0.7 + 0.5 * _h(i, 23)) + _h(i, 24), 1.0)
		var x := win.position.x + win.size.x * _h(i, 25)
		draw_line(Vector2(x, win.position.y + k * (win.size.y - 12)), Vector2(x, win.position.y + k * (win.size.y - 12) + 11), Color(Palette.TEXT, 0.22), 1.0)
	draw_rect(win, Color(Palette.TEXT, 0.35), false, 3.0)
	draw_line(Vector2(win.get_center().x, win.position.y), Vector2(win.get_center().x, win.end.y), Color(Palette.TEXT, 0.35), 3.0)
	var lamp := Vector2(w * 0.30, h * 0.20)
	var lit := 0.17 + 0.012 * sin(t * 7.0) * sin(t * 2.3)
	draw_colored_polygon(PackedVector2Array([lamp + Vector2(-14, 0), lamp + Vector2(14, 0), Vector2(w * 0.47, h * 0.88), Vector2(w * 0.13, h * 0.88)]), Color(tint, lit))
	draw_line(Vector2(lamp.x, 0), lamp, Color(Palette.TEXT, 0.5), 2.0)
	draw_colored_polygon(PackedVector2Array([lamp + Vector2(-9, -11), lamp + Vector2(9, -11), lamp + Vector2(20, 3), lamp + Vector2(-20, 3)]), tint)
	draw_rect(Rect2(0, h * 0.88, w, h * 0.12), Palette.BUTTON.darkened(0.3))
	draw_line(Vector2(0, h * 0.88), Vector2(w, h * 0.88), Color(tint, 0.5), 2.0)
	draw_rect(Rect2(w * 0.13, h * 0.72, w * 0.34, h * 0.09), Palette.BUTTON.lightened(0.18))
	draw_rect(Rect2(w * 0.14, h * 0.64, w * 0.07, h * 0.08), Palette.TEXT.darkened(0.25))
	draw_colored_polygon(PackedVector2Array([Vector2(w * 0.25, h * 0.72), Vector2(w * 0.30, h * 0.66), Vector2(w * 0.44, h * 0.68), Vector2(w * 0.47, h * 0.72)]), Color(tint).darkened(0.45))
	for x in [0.15, 0.45]:
		draw_line(Vector2(w * x, h * 0.81), Vector2(w * x, h * 0.88), Palette.TEXT_DIM, 4.0)
	var rig := Rect2(w * 0.60, h * 0.66, w * 0.20, h * 0.22)
	_box(rig)
	for i in 8:
		var on := sin(t * (1.5 + i * 0.7) + i) > -0.2
		draw_rect(Rect2(rig.position + Vector2(10 + (i % 4) * 12, 9 + (i / 4) * 13), Vector2(6, 4)), tint if on else Color(tint, 0.2))
	var fan := rig.position + Vector2(rig.size.x - 24, rig.size.y * 0.5)
	draw_arc(fan, 14, 0, TAU, 24, Color(tint, 0.7), 2.0, true)
	for i in 3:
		draw_line(fan, fan + Vector2.from_angle(t * 6.0 + i * TAU / 3.0) * 12.0, tint, 3.0, true)


func _box(r: Rect2) -> void:
	draw_rect(r, Palette.BUTTON.darkened(0.15))
	draw_rect(r, tint, false, 2.0)


func _glow(at: Vector2, radius: float, col: Color, strength: float) -> void:
	for i in 7:
		draw_circle(at, radius * (1.0 - i / 7.0), Color(col, strength / 7.0 * 1.6))


func _wave(t: float, y: float, w: float, amp: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 81:
		var u := i / 80.0
		pts.append(Vector2(u * w, y + sin(u * 38.0 + t * 5.0) * sin(u * 9.0 - t * 1.3) * amp))
	draw_polyline(pts, col, 2.0, true)


func _skyline(t: float, h: float, low: float, high: float, count: int, salt: int, solid: float) -> void:
	var step := size.x / count
	for i in count:
		var bh := h * lerpf(low, high, _h(i, salt))
		var r := Rect2(i * step, h - bh, step * 0.92, bh)
		draw_rect(r, Color(Palette.CARD_BG.lerp(tint, 0.10 if solid < 0.8 else 0.04), solid))
		draw_line(r.position, Vector2(r.end.x, r.position.y), Color(tint, 0.35 * solid), 1.5)
		for k in int(bh / 11.0):
			var v := _h(i * 31 + k, salt + 1)
			if v > 0.62:
				var blink := 0.35 + 0.65 * float(sin(t * 0.6 + v * 90.0) > -0.75)
				draw_rect(Rect2(r.position + Vector2(4 + (v * 997.0 - floorf(v * 997.0)) * maxf(1.0, step - 14.0), 6 + k * 11), Vector2(5, 4)), Color(Palette.ENEMY if v > 0.92 else tint, 0.6 * solid * blink))


## The arcology itself: a stepped spire with a beacon.
func _spire(foot: Vector2, height: float, t: float) -> void:
	var y := foot.y
	for i in 5:
		var half := 46.0 - i * 9.0
		var seg: float = height * [0.34, 0.24, 0.18, 0.13, 0.05][i]
		var r := Rect2(foot.x - half, y - seg, half * 2.0, seg)
		draw_rect(r, Palette.CARD_BG.lerp(tint, 0.07 + i * 0.02))
		draw_rect(r, Color(tint, 0.65), false, 1.5)
		for k in int(seg / 9.0):
			draw_line(Vector2(r.position.x + 7, y - 6 - k * 9), Vector2(r.end.x - 7, y - 6 - k * 9), Color(tint, 0.12 + 0.35 * float(_h(k + i * 9, 40) > 0.55)), 2.0)
		y -= seg
	var tip := Vector2(foot.x, y - height * 0.06)
	draw_line(Vector2(foot.x, y), tip, tint, 2.0)
	var pulse := 0.5 + 0.5 * sin(t * 2.6)
	draw_circle(tip, 9.0 + 5.0 * pulse, Color(Palette.HP, 0.18))
	draw_circle(tip, 3.5, Palette.HP.lightened(0.3 * pulse))
