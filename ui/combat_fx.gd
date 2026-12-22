class_name CombatFx
extends Control
## Short-lived combat effects drawn in one pass over the board: sparks, shards, rings, slashes and
## bolts. Purely visual. Positions are global; every effect fades by itself and the node sleeps
## (no redraw) when nothing is alive.

const MAX := 260
enum { SPARK, SHARD, BIT, RING, SLASH, BOLT }

var _live: Array[Dictionary] = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if int(Palette.BACKDROP["style"]) != 1:  # light glows on dark skins; parchment needs plain ink
		var add := CanvasItemMaterial.new()
		add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		material = add
	set_process(false)


func alive() -> int:
	return _live.size()


func _add(p: Dictionary) -> void:
	if _live.size() >= MAX:
		_live.pop_front()
	p["age"] = 0.0
	_live.append(p)
	set_process(true)


func _burst(kind: int, at: Vector2, col: Color, count: int, force: float, life: float, size_px: float, gravity: float = 500.0) -> void:
	for i in count:
		var dir := Vector2.from_angle(randf() * TAU)
		_add({"kind": kind, "at": at + dir * randf() * 12.0, "v": dir * force * randf_range(0.35, 1.0), "g": gravity, "col": col,
			"life": life * randf_range(0.6, 1.0), "size": size_px * randf_range(0.6, 1.3), "spin": randf_range(-9.0, 9.0), "rot": randf() * TAU})


## A hit landing: a cut across the target plus sparks, both growing with the damage.
func hit(at: Vector2, damage: int, col: Color) -> void:
	var power := clampf(damage / 20.0, 0.25, 1.6)
	var tilt := randf_range(-0.9, -0.3) if randf() < 0.5 else randf_range(0.3, 0.9)
	_add({"kind": SLASH, "at": at, "dir": Vector2.from_angle(tilt), "size": 46.0 + 60.0 * power, "col": col, "life": 0.22})
	_burst(SPARK, at, col.lightened(0.35), int(7 + 12 * power), 260.0 + 260.0 * power, 0.45, 2.5)
	if power > 0.65:
		_add({"kind": RING, "at": at, "size": 70.0 + 50.0 * power, "col": col, "life": 0.35})


## Firewall taking a hit; `broken` = it is gone.
func block(at: Vector2, broken: bool) -> void:
	_burst(SHARD, at, Palette.WARD, 16 if broken else 6, 380.0 if broken else 210.0, 0.6, 9.0 if broken else 6.0)
	_add({"kind": RING, "at": at, "size": 90.0 if broken else 56.0, "col": Palette.WARD, "life": 0.3})


## A process shutting down: the body breaks into bits that lift away.
func crash(area: Rect2, col: Color) -> void:
	for i in 46:
		var at := area.position + Vector2(randf(), randf()) * area.size
		_add({"kind": BIT, "at": at, "v": (at - area.get_center()) * randf_range(0.6, 2.2) + Vector2(0, -60), "g": -160.0, "col": col if i % 4 else Color.WHITE,
			"life": randf_range(0.4, 0.95), "size": randf_range(3.0, 9.0), "spin": 0.0, "rot": 0.0})
	_add({"kind": RING, "at": area.get_center(), "size": area.size.x * 0.7, "col": col, "life": 0.5})


## Something good: motes rising off the target.
func lift(at: Vector2, col: Color, count: int = 9) -> void:
	for i in count:
		_add({"kind": BIT, "at": at + Vector2(randf_range(-60, 60), randf_range(-8, 26)), "v": Vector2(0, randf_range(-150, -60)), "g": 0.0, "col": col,
			"life": randf_range(0.4, 0.8), "size": randf_range(2.5, 5.0), "spin": 0.0, "rot": 0.0})


## An attack travelling from its source to its target.
func bolt(from: Vector2, to: Vector2, col: Color) -> void:
	_add({"kind": BOLT, "at": from, "to": to, "col": col, "life": 0.2, "size": 5.0})


func _process(dt: float) -> void:
	var keep: Array[Dictionary] = []
	for p in _live:
		p["age"] += dt
		if p["age"] >= p["life"]:
			continue
		if p.has("v"):
			p["v"] = (p["v"] as Vector2) * exp(-2.6 * dt) + Vector2(0, p["g"] * dt)
			p["at"] += p["v"] * dt
			p["rot"] += p["spin"] * dt
		keep.append(p)
	_live = keep
	queue_redraw()
	if _live.is_empty():
		set_process(false)


func _draw() -> void:
	draw_set_transform(-global_position)
	for p in _live:
		var u: float = p["age"] / p["life"]
		var col := Color(p["col"], 1.0 - u * u)
		var at: Vector2 = p["at"]
		var s: float = p["size"]
		match int(p["kind"]):
			SPARK:
				draw_line(at, at - (p["v"] as Vector2) * 0.045, col, s * (1.0 - u * 0.6), true)
			SHARD:
				var a: float = p["rot"]
				draw_colored_polygon(PackedVector2Array([at + Vector2.from_angle(a) * s, at + Vector2.from_angle(a + 2.3) * s * 0.7, at + Vector2.from_angle(a + 4.1) * s * 0.9]), Color(col, col.a * 0.75))
			BIT:
				draw_rect(Rect2(at - Vector2(s, s) * 0.5, Vector2(s, s) * (1.0 - u * 0.5)), col)
			RING:
				draw_arc(at, s * (0.25 + 0.75 * ease(u, 0.35)), 0, TAU, 40, Color(col, (1.0 - u) * 0.8), 5.0 * (1.0 - u) + 0.5, true)
			SLASH:
				var d: Vector2 = p["dir"]
				var head := ease(minf(u * 2.0, 1.0), 0.4)
				var tail := ease(maxf(u * 2.0 - 1.0, 0.0), 0.6)
				var a1 := at + d * s * (tail * 2.0 - 1.0)
				var b1 := at + d * s * (head * 2.0 - 1.0)
				var n := d.orthogonal() * 7.0 * (1.0 - u)
				if a1.distance_to(b1) > 2.0:
					draw_colored_polygon(PackedVector2Array([a1, (a1 + b1) * 0.5 + n, b1, (a1 + b1) * 0.5 - n]), col)
					draw_line(a1, b1, Color(1, 1, 1, col.a * 0.9), 2.0, true)
			BOLT:
				var to: Vector2 = p["to"]
				var h := at.lerp(to, ease(minf(u * 1.4, 1.0), 0.6))
				var tl := at.lerp(to, ease(maxf(u * 1.4 - 0.4, 0.0), 0.6))
				draw_line(tl, h, Color(col, 0.35), s * 3.0, true)
				draw_line(tl, h, col.lightened(0.4), s, true)
				draw_circle(h, s * 1.3, col.lightened(0.5))
