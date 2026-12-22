class_name CombatScreen
extends Control
## Presentation for one Combat. It never changes rules: it calls play_card()/
## end_turn(), then replays the new entries of combat.events one by one as
## animations (input is blocked meanwhile), and only then rebuilds the board.
## Views show the HP/Ward carried by each event, so bars drop with each hit.

signal finished(won: bool)
## After every program, end turn or cheat has finished animating (the tutorial coach listens).
signal acted

## Seconds per step; tests and the screenshot tool can set this to 0.
var step_scale := 1.0
## Hand cards are drawn larger than in menus so their text is easy to read:
## as big as possible (up to HAND_ZOOM) while the hand still fits with little overlap.
const HAND_ZOOM := 1.35
const HAND_OVERLAP := 8.0
## A daemon tile at full size (FighterView unit default).
const UNIT_WIDTH := 176.0
var combat: Combat
var run: RunState
var _selected := -1
## Cards picked for the selected program's Dump / recover (Combat.pick_request), and for which hand slot.
var _picks: Array = []
var _picks_for := -1
var _event_cursor := 0
var _implant_views: Dictionary = {}
var _implant_tracker := ImplantTracker.new()
var _busy := false

var _floor_label: Label
var _pile_btns := {}
var _enemies_row: HBoxContainer
var _enemy_slot: Control
var _units_row: HBoxContainer
var _player_view: FighterView
var _energy: Control
var _hint: Label
var _action_label: Label
var _hand_row: HBoxContainer
var _end_btn: Button
## Hive Link: "Shut down" arms a tap on one of your daemons to crash it on purpose.
var _crash_btn: Button
var _crash_mode := false
## Takes back the last program while it revealed nothing (Combat.undo): for misclicks.
var _undo_btn: Button
var _fx: Control
var _sparks: CombatFx
var _arena: ShaderMaterial
var _vignette: ShaderMaterial
var _hurt := 0.0
var _danger := 0.0
## Colour of the program being run, for its hits.
var _hit_color := Color.WHITE
var _views := {}  # fighter id -> FighterView
## Multi-hit playback: "source>target" of the last damage event and how many hits in a row it has taken.
var _combo_key := ""
var _combo_n := 0


func setup(c: Combat, r: RunState) -> CombatScreen:
	combat = c
	c.undo_on = true
	run = r
	return self


func is_busy() -> bool:
	return _busy


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var col := VBoxContainer.new()
	col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	col.add_theme_constant_override("separation", 10)
	add_child(col)
	UiKit.safe_offsets(col)
	resized.connect(func() -> void: UiKit.safe_offsets(col))

	# The Menu button sits in the top right corner: keep the line clear of it.
	var top := UiKit.hbox(0)
	_floor_label = UiKit.label("", 14, Palette.TEXT_DIM)
	_floor_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_floor_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_floor_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top.add_child(_floor_label)
	var clear := Control.new()
	clear.custom_minimum_size.x = 104 if run != null else 0
	top.add_child(clear)
	col.add_child(top)
	if not combat.talismans.is_empty():
		var trow := TalismanView.strip(col)
		for t in combat.talismans:
			var tv := TalismanView.new().setup(t["id"], combat.db)
			tv.tracker = _implant_tracker
			_implant_views[t["id"]] = tv
			tv.pressed.connect(func(_id: String) -> void: tv.inspect())
			trow.add_child(tv)
	var board := PanelContainer.new()
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var glass := StyleBoxFlat.new()
	glass.bg_color = Color(Palette.PANEL_BG, 0.34)
	glass.border_color = Color(Palette.ENERGY, 0.35)
	glass.set_border_width_all(1)
	glass.set_corner_radius_all(maxi(Palette.RADIUS, 8))
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		glass.set_content_margin(side, 8)
	board.add_theme_stylebox_override("panel", glass)
	col.add_child(board)
	if int(Palette.BACKDROP["style"]) != 1:
		board.add_child(_make_arena())

	var field := UiKit.vbox(8)
	field.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.add_child(field)
	_action_label = UiKit.label("", 16, Palette.ENERGY)
	field.add_child(_action_label)
	# Enemy tiles grow into the free board height (see _fit_enemies). The daemon row keeps its
	# height when empty, so summoning a daemon never shrinks the enemies mid-fight.
	_enemy_slot = Control.new()
	_enemy_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_enemy_slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_enemy_slot.custom_minimum_size.y = 290
	field.add_child(_enemy_slot)
	_enemies_row = _row(8)
	_enemies_row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_enemy_slot.add_child(_enemies_row)
	_enemy_slot.resized.connect(_fit_enemies)
	_units_row = _row(8)
	_units_row.custom_minimum_size.y = 172
	field.add_child(_units_row)
	_player_view = FighterView.new().setup(combat.player, combat, "player")
	_player_view.inspected.connect(_inspect_fighter)
	_player_view.pressed.connect(_on_ally_pressed)
	field.add_child(_player_view)

	var bar := HBoxContainer.new()
	bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.add_theme_constant_override("separation", 8)
	_energy = Control.new()
	_energy.custom_minimum_size = Vector2(64, 64)
	_energy.tooltip_text = "RAM"
	_energy.draw.connect(_draw_energy)
	bar.add_child(_energy)
	_hint = UiKit.label("", 15, Palette.TEXT_DIM)
	_hint.custom_minimum_size.x = 0
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bar.add_child(_hint)
	_crash_btn = UiKit.button("Shut down", _on_crash_pressed, Vector2(118, 56), 15)
	_crash_btn.tooltip_text = "Shut down one of your daemons"
	_crash_btn.visible = combat.manual_crash
	bar.add_child(_crash_btn)
	_undo_btn = UiKit.button("Undo", _on_undo, Vector2(96, 56), 16)
	_undo_btn.tooltip_text = "Take back your last program. Only until it draws a card, rolls something random or shows you something new."
	bar.add_child(_undo_btn)
	_end_btn = Button.new()
	_end_btn.text = "End turn"
	_end_btn.custom_minimum_size = Vector2(150, 56)
	_end_btn.pressed.connect(_on_end_turn)
	UiKit.primary(_end_btn)
	UiKit.press_feel(_end_btn)
	bar.add_child(_end_btn)
	col.add_child(bar)

	_hand_row = _row(6)
	_hand_row.custom_minimum_size.y = CardView.SIZE.y * HAND_ZOOM + 20
	col.add_child(_hand_row)

	# Pile viewers sit under the hand, in thumb reach.
	var piles := UiKit.hbox(8)
	piles.alignment = BoxContainer.ALIGNMENT_CENTER
	for p in ["draw", "discard", "exhaust", "deck"]:
		var b := UiKit.button("", _show_pile.bind(p), Vector2(100, 46), 15)
		b.pivot_offset = Vector2(100, 46) / 2
		_pile_btns[p] = b
		piles.add_child(b)
	piles.add_child(UiKit.button("Log", _show_log, Vector2(64, 46), 15))
	piles.add_child(UiKit.button("?", func() -> void: Rules.open(self, "Turn flow"), Vector2(52, 46), 20))
	col.add_child(piles)

	_fx = Control.new()
	_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_fx)
	_fx.draw.connect(_draw_target_line)
	_sparks = CombatFx.new()
	add_child(_sparks)
	var edge := ColorRect.new()
	edge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette = ShaderMaterial.new()
	_vignette.shader = preload("res://shaders/vignette.gdshader")
	_vignette.set_shader_parameter("tint", Palette.HP)
	edge.material = _vignette
	add_child(edge)

	for event in combat.events:
		_present_implant_event(event, false)
	for id in _implant_tracker.counts:
		if _implant_views.has(id) and step_scale > 0.0:
			_implant_views[id].activate()
	_event_cursor = combat.events.size()
	_rebuild()
	_deal_in(_all_drawn(combat.hand.size()))


## Finger down on the hand: the card under it rises and glows. Sliding along the hand moves the
## highlight card to card (each eases in and out). Watching _input leaves taps and long-presses
## to the cards themselves; release clears the highlight. A slide never plays a card.
var _touch_down := false
var _touched: CardView


func _input(event: InputEvent) -> void:
	# The press itself arrives through a card's touch_started (so overlays above the hand block it).
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_touch_down = false
		_touch_card(null)
	elif event is InputEventMouseMotion and _touch_down:
		_touch_card(_hand_card_at(event.position))


func _on_card_touched(cv: CardView) -> void:
	_touch_down = true
	_touch_card(cv)


func _touch_card(cv: CardView) -> void:
	if cv == _touched:
		return
	if is_instance_valid(_touched):
		_touched.set_touched(false, 0.16 * step_scale)
	_touched = cv
	if cv != null:
		cv.set_touched(true, 0.12 * step_scale)
	_refresh_preview()


## The hand card under a screen point. Overlapping cards: the later (drawn on top) one wins.
func _hand_card_at(point: Vector2) -> CardView:
	if _hand_row == null or not is_visible_in_tree():
		return null
	var kids := _hand_row.get_children()
	for i in range(kids.size() - 1, -1, -1):
		var cv := kids[i] as CardView
		if cv != null and cv.visible and cv.modulate.a > 0.5 and cv.get_global_rect().has_point(point):
			return cv
	return null


## The place behind the enemies: by layer, lit in the colour of the crew you're fighting.
func _make_arena() -> Control:
	var rect := ColorRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_arena = ShaderMaterial.new()
	_arena.shader = preload("res://shaders/arena.gdshader")
	var crew := ""
	for e in combat.enemies:
		crew = str(combat.db.enemies.get(e.def_id, {}).get("faction", crew)) if combat.db != null else ""
	var light := Palette.faction(crew) if crew != "" else Color(Palette.BACKDROP["glow"])
	_arena.set_shader_parameter("place", clampi((run.act if run != null else 1) - 1, 0, 2))
	_arena.set_shader_parameter("accent", light)
	_arena.set_shader_parameter("accent2", Palette.BACKDROP["glow2"])
	_arena.set_shader_parameter("dark", Palette.BACKDROP["bottom"])
	rect.material = _arena
	rect.resized.connect(func() -> void: _arena.set_shader_parameter("extent", rect.size))
	return rect


## Battery saver keeps the arena still.
func set_still(on: bool) -> void:
	if _arena != null:
		_arena.set_shader_parameter("speed", 0.0 if on else 1.0)


## Centre of a fighter's art, in global coordinates (where hits land).
func _body(v: FighterView) -> Vector2:
	return v.global_position + Vector2(v.size.x * 0.5, v.size.y * (0.42 if v.kind == "enemy" else 0.5))


func _process(dt: float) -> void:
	if _fx != null:
		_fx.queue_redraw()
	if _vignette == null:
		return
	_hurt = maxf(0.0, _hurt - dt * 2.2)
	var hp := _player_view.hp()
	var low := hp > 0 and hp <= combat.player.max_hp * 0.25
	_vignette.set_shader_parameter("hurt", _hurt)
	_vignette.set_shader_parameter("low", 1.0 if low else 0.0)
	_danger = move_toward(_danger, 1.0 if _player_view.danger or combat.phase == Combat.Phase.ENEMY else 0.0, dt * 2.5)
	if _arena != null:
		_arena.set_shader_parameter("danger", _danger)
	# Nothing left to run: End turn breathes, so the next step is obvious.
	var spent := not _busy and not _end_btn.disabled and _selected < 0 and not _can_play_any
	var glow := 1.0 + (0.22 * (0.5 + 0.5 * sin(Time.get_ticks_msec() / 1000.0 * 4.5)) if spent else 0.0)
	_end_btn.self_modulate = Color(glow, glow, glow)


var _can_play_any := true
## Previews worked out since the board last changed: hand index -> rows.
var _previews := {}
var _was_lethal := false


## Shows what the selected program (or the one under your finger) would do to each enemy.
func _refresh_preview() -> void:
	var idx := _selected
	if idx < 0 and is_instance_valid(_touched) and _touched.get_parent() == _hand_row:
		idx = combat.hand.find(_touched.card)
	var rows := {}
	if not _busy and idx >= 0:
		if not _previews.has(idx):
			_previews[idx] = CombatPreview.for_board(combat, idx)
		rows = _previews[idx]
	for v in _enemies_row.get_children():
		if v is FighterView:
			(v as FighterView).preview = rows.get((v as FighterView).fighter.id, {})


func _draw_target_line() -> void:
	for view: FighterView in _enemies_row.get_children():
		view.aimed = false
	if _busy or _selected < 0 or _selected >= _hand_row.get_child_count():
		return
	var destination: FighterView
	for view: FighterView in _enemies_row.get_children():
		if view.targetable and view.get_global_rect().has_point(get_global_mouse_position()):
			destination = view
			break
	if destination == null:
		return
	destination.aimed = true
	var card_view: CardView = _hand_row.get_child(_selected)
	var start := card_view.global_position + Vector2(card_view.size.x * 0.5, -18) - _fx.global_position
	var end := destination.global_position + Vector2(destination.size.x * 0.5, destination.size.y - 8) - _fx.global_position
	var points := PackedVector2Array()
	var bend := Vector2(start.x, end.y + (start.y - end.y) * 0.3)
	for i in 25:
		var t := float(i) / 24.0
		points.append(start.lerp(bend, t).lerp(bend.lerp(end, t), t))
	_fx.draw_polyline(points, Color(Palette.ENERGY, 0.16), 9.0, true)
	_fx.draw_polyline(points, Palette.ENERGY, 2.5, true)
	_fx.draw_circle(end, 5.0, Palette.ENERGY)


func _rebuild() -> void:
	var lingering := {}
	for id in _views:
		var old: FighterView = _views[id]
		if is_instance_valid(old):
			lingering[id] = [old.flash, old.firewall_flash, old.virus_flash, old.trail]
	# Where each hand card sits now, so the rebuilt hand can glide from there (see _settle_hand).
	var hand_was := _hand_spots()
	for n in _enemies_row.get_children() + _units_row.get_children() + _hand_row.get_children():
		n.get_parent().remove_child(n)
		n.queue_free()
	_player_view.shown_hp = -1
	_player_view.shown_ward = -1
	_player_view.frozen_intents = null
	_views = {combat.player.id: _player_view}
	for i in combat.enemies.size():
		var e: Fighter = combat.enemies[i]
		if e.is_dead():
			continue
		_add_enemy_view(e, i)
	for u in combat.units:
		_add_unit_view(u)
	# Only keep the daemon row's space when this fight can have daemons; otherwise the enemies get it.
	_units_row.custom_minimum_size.y = 172 if _daemons_possible() else 0
	for id in lingering:
		if _views.has(id):
			var view: FighterView = _views[id]
			view.flash = lingering[id][0]
			view.firewall_flash = lingering[id][1]
			view.virus_flash = lingering[id][2]
			view.trail = lingering[id][3]
	var zoom := _hand_zoom(combat.hand.size())
	for i in combat.hand.size():
		var cv := CardView.new().setup(combat.hand[i], zoom)
		cv.playable = combat.can_play(i)
		cv.selected = i == _selected
		cv.pressed.connect(_on_card_pressed.bind(i))
		cv.touch_started.connect(_on_card_touched)
		_hand_row.add_child(cv)
	# Overlap cards just enough that the whole hand fits on screen (every card stays tappable).
	var n := combat.hand.size()
	var avail := _layout_width() - 20
	var sep := 6 if n <= 1 else mini(6, int((avail - n * CardView.SIZE.x * zoom) / (n - 1)))
	_hand_row.add_theme_constant_override("separation", sep)
	if step_scale > 0.0 and not hand_was.is_empty():
		_queue_settle(hand_was)
	_energy.queue_redraw()
	_floor_label.text = ("Layer %d · Node %d   ·   %d creds   ·   Turn %d" % [run.act, run.floor_num, run.gold, combat.turn]) if run else "Practice fight   ·   Turn %d" % combat.turn
	if run and run.act_start_eased():
		_floor_label.text += "   ·   Soft entry: enemies %d%% HP, %d%% dmg" % [roundi(run.act_start_mult("enemy_hp_pct") * 100.0 - 100.0), roundi(run.act_start_mult("enemy_dmg_pct") * 100.0 - 100.0)]
	_pile_btns["draw"].text = "Draw %d" % combat.draw_pile.size()
	_pile_btns["discard"].text = "Discard %d" % combat.discard_pile.size()
	_pile_btns["exhaust"].text = "Wiped %d" % combat.exhaust_pile.size()
	_pile_btns["deck"].text = "Deck %d" % _all_cards().size()
	var inc := combat.incoming_damage()
	# A jammed intent hides its damage, so the total (and the lethal warning) can't be shown either.
	var jam: bool = combat.living(combat.enemies).any(func(en: Fighter) -> bool: return BossRules.jammed(combat, en))
	if jam:
		inc = 0
	if _crash_mode and not combat.can_shutdown():
		_crash_mode = false
	_player_view.targetable = _ally_mode()
	if _crash_mode:
		_hint.text = "Shut down\nTap one of your daemons"
	elif _ally_mode():
		_hint.text = "%s\nTap yourself or a daemon" % combat.hand[_selected].display_name()
	elif _selected >= 0:
		_hint.text = "%s\nTap a highlighted enemy" % combat.hand[_selected].display_name()
	else:
		_hint.text = ("Incoming ? (signal jammed)" if jam else ("Incoming %d damage" % inc if inc > 0 else "No attacks incoming")) + ("  ·  Firewall %d" % combat.player.ward if combat.player.ward > 0 else "")
	# Lethal: what's coming beats your HP and Firewall together. Red hint, red pulse on you
	# and on every enemy lining up an attack.
	var lethal := combat.phase == Combat.Phase.PLAYER and inc > 0 and inc >= combat.player.hp + combat.player.ward and combat.player.hp > 0
	_player_view.danger = lethal
	for ev in _enemies_row.get_children():
		if ev is FighterView:
			(ev as FighterView).danger = lethal and combat.intent_damage((ev as FighterView).fighter) > 0
	if lethal and _selected < 0:
		_hint.text = ("LETHAL: %d incoming vs %d HP + %d Firewall" % [inc, combat.player.hp, combat.player.ward]) if combat.player.ward > 0 else ("LETHAL: %d incoming vs %d HP" % [inc, combat.player.hp])
	_hint.add_theme_color_override("font_color", Palette.HP if lethal and _selected < 0 else Palette.TEXT_DIM)
	if combat.hand.any(func(card: CardInstance) -> bool: return card.effects().any(func(e: Dictionary) -> bool: return e.get("op") == "sequence")):
		var recent: Array = combat.played_types.slice(-2)
		_hint.text += "\nSequence: " + (" → ".join(recent.map(func(t: String) -> String: return Lexicon.type_name(t))) if not recent.is_empty() else "—")
	var ready: Array[String] = []
	for card in combat.hand:
		for effect in card.effects():
			if effect.get("op") == "handshake" and effect.get("card") in combat.played_ids and card.display_name() not in ready:
				ready.append(card.display_name())
	if not ready.is_empty():
		_hint.text += "\nHandshake: " + ", ".join(ready)
	_action_label.text = "Choose a target" if _selected >= 0 else ("Your turn" if combat.phase == Combat.Phase.PLAYER else "Enemy turn")
	_end_btn.disabled = combat.phase != Combat.Phase.PLAYER or _busy
	_crash_btn.visible = combat.manual_crash
	_crash_btn.disabled = _busy or not combat.can_shutdown()
	_crash_btn.text = "Cancel" if _crash_mode else "Shut down"
	_undo_btn.disabled = _busy or not combat.can_undo()
	_undo_btn.tooltip_text = "Undo unavailable after a reveal, random roll, or end turn." if _undo_btn.disabled else "Undo your last program or daemon shutdown."
	if _crash_mode:
		_action_label.text = "Choose a daemon"
	_can_play_any = range(combat.hand.size()).any(func(i: int) -> bool: return combat.can_play(i))
	if lethal and not _was_lethal and step_scale > 0.0:
		GameAudio.play("lethal")
	_was_lethal = lethal
	_previews = {}
	_refresh_preview()


const ENEMY_TILE_MAX := 340.0


func _daemons_possible() -> bool:
	if not combat.units.is_empty():
		return true
	for pile in [combat.hand, combat.draw_pile, combat.discard_pile]:
		for c: CardInstance in pile:
			if c.def.type == "unit":
				return true
	return false


func _layout_width() -> float:
	return get_viewport_rect().size.x if is_inside_tree() else float(ProjectSettings.get("display/window/size/viewport_width"))


func _hand_zoom(n: int) -> float:
	var avail := _layout_width() - 20
	if n <= 0:
		return HAND_ZOOM
	return clampf((avail + (n - 1) * HAND_OVERLAP) / (n * CardView.SIZE.x), 0.85, HAND_ZOOM)


func _add_enemy_view(e: Fighter, i: int) -> FighterView:
	var v := FighterView.new().setup(e, combat, "enemy")
	v.targetable = _selected >= 0 and not _ally_mode()
	v.pressed.connect(_on_enemy_pressed.bind(i))
	v.inspected.connect(_inspect_fighter)
	_enemies_row.add_child(v)
	_views[e.id] = v
	_fit_enemies()
	return v


## Size enemy tiles to the board: the width splits the row (reinforcements can take it to five,
## every tile stays on-screen) and the height grows into the free space so the art fills it.
func _fit_enemies() -> void:
	if _enemies_row == null:
		return
	var tiles := _enemies_row.get_children()
	var enemy_count := tiles.size()
	if enemy_count == 0:
		return
	var width := minf(ENEMY_TILE_MAX, (_layout_width() - 38 - 8 * (enemy_count - 1)) / enemy_count)
	var room := _enemy_slot.size.y
	var tallest := 0.0
	for tile: FighterView in tiles:
		var solo_boss: bool = not tile.boss_profile.is_empty() and enemy_count == 1
		tile.size_flags_vertical = Control.SIZE_SHRINK_END  # they stand on the arena floor
		tile.set_enemy_width(minf(432.0, _layout_width() - 38.0) if solo_boss else width, room)
		tallest = maxf(tallest, tile.base_height())
	_enemy_slot.custom_minimum_size.y = tallest


## The enemy a title card names: the Core itself (not its desks or pylons), else the first in line.
func lead_name() -> String:
	for v: FighterView in _enemies_row.get_children():
		if not v.boss_profile.is_empty():
			return v.fighter.name
	return combat.enemies[0].name


## Title card for a Core or a black sentry: slides across the board and leaves. Never blocks input.
func show_title(kicker: String, title: String, col: Color) -> void:
	var card := Control.new()
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx.add_child(card)
	var k := [0.0]
	var fs := 40
	while fs > 20 and Palette.display().get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > _layout_width() - 60.0:
		fs -= 2
	card.draw.connect(func() -> void:
		var w := card.size.x
		var y := card.size.y * 0.27
		var u: float = k[0]
		var open := ease(clampf(u * 6.0, 0, 1), 0.3) * ease(clampf((1.0 - u) * 6.0, 0, 1), 0.3)
		card.draw_rect(Rect2(0, y - 66 * open, w, 132 * open), Color(Palette.CARD_BG, 0.9))
		for side in [-1.0, 1.0]:
			card.draw_line(Vector2(w * 0.5 - w * 0.5 * open, y + side * 66 * open), Vector2(w * 0.5 + w * 0.5 * open, y + side * 66 * open), col, 3.0)
		if open > 0.6:
			var slide := (0.5 - u) * 36.0
			var a := (open - 0.6) / 0.4
			card.draw_string(Palette.font(), Vector2(-slide, y - 26), kicker, HORIZONTAL_ALIGNMENT_CENTER, w, 20, Color(col, a))
			card.draw_string(Palette.display(), Vector2(slide - 3, y + 26), title, HORIZONTAL_ALIGNMENT_CENTER, w, fs, Color(col, 0.5 * a))
			card.draw_string(Palette.display(), Vector2(slide, y + 26), title, HORIZONTAL_ALIGNMENT_CENTER, w, fs, Color(Palette.TEXT, a)))
	var tw := card.create_tween()
	tw.tween_method(func(x: float) -> void:
		k[0] = x
		card.queue_redraw(), 0.0, 1.0, 1.7 * step_scale)
	tw.tween_callback(card.queue_free)


## Reveal the opening boss portrait and report its accent to the shared backdrop.
func reveal_boss() -> Color:
	for portrait: FighterView in _enemies_row.get_children():
		if portrait.boss_profile.is_empty():
			continue
		portrait.modulate.a = 0.20
		portrait.offset.y = -22.0
		var reveal := portrait.create_tween().set_parallel()
		reveal.tween_property(portrait, "modulate:a", 1.0, 0.45)
		reveal.tween_property(portrait, "offset", Vector2.ZERO, 0.55).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		return portrait.boss_accent
	return Color.TRANSPARENT


func _add_unit_view(u: Fighter) -> FighterView:
	var v := FighterView.new().setup(u, combat, "unit")
	v.targetable = _ally_mode() or _crash_mode
	v.pressed.connect(_on_ally_pressed)
	v.inspected.connect(_inspect_fighter)
	_units_row.add_child(v)
	_views[u.id] = v
	_fit_units()
	return v


## Daemon tiles shrink to share the row once there are more than fit (Server Farm's 4th slot).
func _fit_units() -> void:
	var tiles := _units_row.get_children()
	var n := tiles.size()
	if n == 0:
		return
	var width := minf(UNIT_WIDTH, (_layout_width() - 38.0 - 8.0 * (n - 1)) / n)
	for tile: FighterView in tiles:
		tile.custom_minimum_size.x = width


func _draw_energy() -> void:
	var c := _energy.size / 2
	var col := Palette.ENERGY if combat.energy > 0 else Color(Palette.ENERGY, 0.55)
	_energy.draw_circle(c, 30, Color(col, 0.26))
	_energy.draw_circle(c, 26, Palette.CARD_BG)
	_energy.draw_arc(c, 26, 0, TAU, 32, col, 2, true)
	_energy.draw_string(Palette.display(), c + Vector2(-30, 1), "%d/%d" % [combat.energy, combat.max_energy], HORIZONTAL_ALIGNMENT_CENTER, 60, 19, col)
	_energy.draw_string(Palette.font(), c + Vector2(-30, 16), "RAM", HORIZONTAL_ALIGNMENT_CENTER, 60, 12, Palette.TEXT)


func _all_cards() -> Array:
	if run != null:
		return run.deck
	return combat.draw_pile + combat.hand + combat.discard_pile + combat.exhaust_pile


func _show_pile(which: String) -> void:
	var cards: Array
	var title := ""
	match which:
		"draw":
			cards = combat.draw_pile.duplicate()
			# Sorted, so peeking never reveals the draw order.
			cards.sort_custom(func(a: CardInstance, b: CardInstance) -> bool: return a.display_name() < b.display_name())
			title = "Draw pile (%d) · shown in random order" % cards.size()
		"discard":
			cards = combat.discard_pile.duplicate()
			title = "Discard pile (%d)" % cards.size()
		"exhaust":
			cards = combat.exhaust_pile.duplicate()
			title = "Wiped this fight (%d)" % cards.size()
		_:
			cards = _all_cards()
			title = "Your deck (%d)" % cards.size()
	get_tree().root.add_child(DeckOverlay.new().setup(title, cards, "Close", func(_i: int) -> void: pass))


func _inspect_fighter(v: FighterView) -> void:
	if v == null:
		return
	FighterInspector.show_for(self, v)


# --- input ----------------------------------------------------------------------

func _on_card_pressed(_view: CardView, idx: int) -> void:
	if _busy or combat.phase != Combat.Phase.PLAYER:
		return
	_crash_mode = false
	if _selected == idx:
		_selected = -1
		_rebuild()
		return
	if not combat.can_play(idx):
		GameAudio.play("error")
		var c: CardInstance = combat.hand[idx]
		if c.has_keyword("unplayable"):
			UiKit.toast(self, "%s can't be played." % c.display_name())
		elif c.cost() > combat.energy:
			UiKit.toast(self, "Not enough RAM (%d needed)." % c.cost())
		elif combat.dump_need(c) > combat.hand.size() - 1:
			UiKit.toast(self, "Needs %d other card%s in hand to Dump." % [combat.dump_need(c), "" if combat.dump_need(c) == 1 else "s"])
		return
	_picks = []
	_picks_for = -1
	var req := combat.pick_request(idx)
	if not req.is_empty():
		GameAudio.play("select")
		_pick_cards(idx, req, [])
		return
	_continue_play(idx)


## Dump / recover: pick cards one at a time in an overlay, then target and run the program.
func _pick_cards(idx: int, req: Dictionary, chosen: Array) -> void:
	var left: Array = req["cards"].filter(func(k: CardInstance) -> bool: return not chosen.has(k))
	var need := int(req["amount"])
	var title := ""
	if req["kind"] == "dump":
		title = "Dump: pick a card to discard (%d of %d)" % [chosen.size() + 1, need] if need > 1 else "Dump: pick a card to discard"
	else:
		var from := "Wiped programs" if req.get("from", "") == "wiped" else "discard pile"
		title = "Pick from your %s: it goes %s" % [from, "on top of your draw pile" if req.get("into", "") == "top" else "back into your draw pile"]
	var on_pick := func(i: int) -> void:
		if i < 0 or not is_inside_tree():
			return
		var next: Array = chosen + [left[i]]
		if next.size() < need and left.size() > 1:
			_pick_cards(idx, req, next)
			return
		_picks = next
		_picks_for = idx
		_continue_play(idx)
	var overlay := DeckOverlay.new().setup(title, left, "Cancel", on_pick, true)
	overlay.low = true
	get_tree().root.add_child(overlay)


## Targeting (if the program needs one), then run it with any picks made.
func _continue_play(idx: int) -> void:
	var card: CardInstance = combat.hand[idx]
	if (combat.needs_target(card) and combat.living(combat.enemies).size() > 1) or (combat.needs_ally(card) and not combat.units.is_empty()):
		GameAudio.play("select")
		_selected = idx
		_rebuild()
		return
	var chosen := _take_picks(idx)
	_act(func() -> void: combat.play_card(idx, -1, chosen), idx)


func _take_picks(idx: int) -> Array:
	var out: Array = _picks if _picks_for == idx else []
	_picks = []
	_picks_for = -1
	return out


## True while the selected program wants you or one of your daemons as its target.
func _ally_mode() -> bool:
	return _selected >= 0 and _selected < combat.hand.size() and combat.needs_ally(combat.hand[_selected])


func _on_crash_pressed() -> void:
	if _busy or not combat.can_shutdown():
		return
	_selected = -1
	# One daemon up: no need to pick.
	if not _crash_mode and combat.units.size() == 1:
		_act(func() -> void: combat.shutdown_daemon(0), -1, "Shutting down")
		return
	_crash_mode = not _crash_mode
	GameAudio.play("select")
	_rebuild()


func _on_ally_pressed(view: FighterView) -> void:
	if _busy:
		return
	if _crash_mode:
		var ui := combat.units.find(view.fighter)
		if ui < 0:
			return
		_crash_mode = false
		_act(func() -> void: combat.shutdown_daemon(ui), -1, "Shutting down")
		return
	if not _ally_mode():
		_inspect_fighter(view)
		return
	var idx := _selected
	var ally_idx := ([combat.player] + combat.units).find(view.fighter)
	_selected = -1
	var chosen := _take_picks(idx)
	_act(func() -> void: combat.play_card(idx, ally_idx, chosen), idx)


func _on_enemy_pressed(view: FighterView, enemy_idx: int) -> void:
	if _busy:
		return
	if _selected < 0 or _ally_mode():
		_inspect_fighter(view)
		return
	var idx := _selected
	_selected = -1
	var chosen := _take_picks(idx)
	_act(func() -> void: combat.play_card(idx, enemy_idx, chosen), idx)


func _on_end_turn() -> void:
	if _busy:
		return
	_selected = -1
	_crash_mode = false
	_act(func() -> void: combat.end_turn())


func _on_undo() -> void:
	if _busy or not combat.undo():
		return
	_selected = -1
	_picks = []
	_picks_for = -1
	_crash_mode = false
	_event_cursor = combat.events.size()
	# Implant badges count presented events: recount them from the cut-back log.
	_implant_tracker = ImplantTracker.new()
	for event in combat.events:
		_implant_tracker.consume(event)
	for tv in _implant_views.values():
		tv.tracker = _implant_tracker
		tv.queue_redraw()
	_rebuild()
	UiKit.toast(self, "Undone", 1.2)


func cheat_full_heal() -> void:
	if _busy or combat.is_over():
		return
	Effects.resolve(combat, {"op": "heal", "amount": combat.player.max_hp, "to": "self"}, combat.player, combat.player)
	run.hp = combat.player.hp
	_event_cursor = combat.events.size()
	_rebuild()


func cheat_win() -> void:
	if _busy or combat.is_over():
		return
	_selected = -1
	_act(combat.cheat_win, -1, "Winning fight")


func _act(f: Callable, hand_idx: int = -1, action: String = "Enemy turn") -> void:
	_busy = true
	_previews = {}
	_action_label.text = "Running program" if hand_idx >= 0 else action
	_end_btn.disabled = true
	_crash_btn.disabled = true
	_undo_btn.disabled = true
	for v in _views.values():
		v.freeze()
		v.targetable = false
		v.preview = {}
	var played: CardView = _hand_row.get_child(hand_idx) if hand_idx >= 0 and hand_idx < _hand_row.get_child_count() else null
	_hint.text = played.card.display_name() if played != null else ""
	f.call()
	_energy.queue_redraw()
	var draws := await _play_events(played)
	_busy = false
	_rebuild()
	_deal_in(draws)
	acted.emit()
	if combat.is_over():
		_end_btn.disabled = true
		await _wait(0.6)
		finished.emit(combat.phase == Combat.Phase.WON)


# --- playback -------------------------------------------------------------------

## Waits on a tween owned by this screen, so a freed screen simply never resumes.
func _wait(t: float) -> void:
	if t * step_scale <= 0.0:
		return
	var tw := create_tween()
	tw.tween_interval(t * step_scale)
	await tw.finished


## Replays new log entries. Returns one entry per card that reached the hand, in order:
## true if it came off the draw pile, false if it was made on the spot (to deal them in).
## Add new event types here, not in Combat.
func _play_events(played: CardView) -> Array:
	return await CombatPlayback.play(self, played)


func _show_log() -> void:
	get_tree().root.add_child(CombatLogOverlay.new().setup(combat))


## "black_hat+#1" -> "Black Hat"
func _card_label(key: String) -> String:
	return Lexicon.card_name(key.split("#")[0].trim_suffix("+"))


func _all_drawn(n: int) -> Array:
	var out := []
	out.resize(n)
	out.fill(true)
	return out


func _find(arr: Array, id: String) -> Fighter:
	for f in arr:
		if f.id == id:
			return f
	return null


func _fly_card(cv: CardView, target: Variant) -> void:
	_glide_after_change()
	var start := cv.global_position
	cv.get_parent().remove_child(cv)
	_fx.add_child(cv)
	cv.global_position = start
	cv.selected = false
	var dest := size / 2 - cv.size / 2 + Vector2(0, -80)
	if target is FighterView and is_instance_valid(target) and target != _player_view:
		dest = target.global_position - global_position + target.size / 2 - cv.size / 2
	var tw := cv.create_tween().set_parallel()
	tw.tween_property(cv, "position", dest, 0.25 * step_scale).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(cv, "scale", Vector2(0.55, 0.55), 0.25 * step_scale)
	# Then it drops into the pile it went to (Wiped for powers and Wipe programs), so it is clear where it went.
	var pile := "exhaust" if combat.exhaust_pile.has(cv.card) else ("discard" if combat.discard_pile.has(cv.card) else "")
	if pile == "":
		tw.chain().tween_property(cv, "modulate:a", 0.0, 0.15 * step_scale)
		tw.chain().tween_callback(cv.queue_free)
		return
	tw.chain().tween_interval(0.06 * step_scale)
	_to_pile(tw.chain(), cv, pile)


## Where each hand card sits now (centre and zoom), keyed by card, for _settle_hand.
func _hand_spots() -> Dictionary:
	var out := {}
	for cv: CardView in _hand_row.get_children():
		out[cv.card] = [cv.global_position + cv.size * 0.5, cv.zoom]
	return out


## Call just before cards leave the hand row: the cards left behind slide over to close the gap.
## Glides the hand into place after its next layout. Only one glide waits at a time: the
## first snapshot holds where the cards were before this change, so later ones are dropped.
func _queue_settle(spots: Dictionary) -> void:
	for c in _hand_row.sort_children.get_connections():
		if (c["callable"] as Callable).get_method() == "_settle_hand":
			return
	_hand_row.sort_children.connect(_settle_hand.bind(spots), CONNECT_ONE_SHOT)


func _glide_after_change() -> void:
	if step_scale > 0.0:
		_queue_settle(_hand_spots())


## Where a pile's button sits on screen (centre, global coordinates).
func _pile_point(which: String) -> Vector2:
	var b: Control = _pile_btns[which]
	return b.global_position + b.size * 0.5


## Pulls a hand card out of the row and slides it into a pile's button after `delay` seconds.
func _send_to_pile(cv: CardView, which: String, delay: float) -> void:
	var start := cv.global_position
	cv.get_parent().remove_child(cv)
	_fx.add_child(cv)
	cv.global_position = start
	cv.selected = false
	var tw := cv.create_tween()
	if delay > 0.0:
		tw.tween_interval(delay * step_scale)
	_to_pile(tw, cv, which)


## Appends the shrink-and-slide into a pile's button to `tw`, then frees the card and nudges the button.
func _to_pile(tw: Tween, cv: CardView, which: String) -> void:
	var dest := _pile_point(which) - cv.size * 0.5
	var t := 0.2 * step_scale
	tw.set_parallel()
	tw.tween_property(cv, "global_position", dest, t).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(cv, "scale", Vector2(0.22, 0.22), t).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_property(cv, "modulate:a", 0.35, t).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(func() -> void:
		_bump_pile(which)
		cv.queue_free())


## A small pop on a pile's button when a card lands in (or leaves) it.
func _bump_pile(which: String) -> void:
	var b: Control = _pile_btns[which]
	if step_scale <= 0.0 or not is_instance_valid(b):
		return
	b.scale = Vector2(1.1, 1.1)
	b.create_tween().tween_property(b, "scale", Vector2.ONE, 0.14 * step_scale).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _recoil(v: FighterView, amount: int) -> void:
	if amount <= 0:
		return
	var dir := -1.0 if v.kind == "enemy" else 1.0
	var tw := v.create_tween()
	tw.tween_property(v, "offset", Vector2(randf_range(-6, 6), dir * 10), 0.05 * step_scale)
	tw.tween_property(v, "offset", Vector2.ZERO, 0.12 * step_scale)


func _pop_in(v: Control) -> void:
	v.modulate.a = 0.0
	v.pivot_offset = v.custom_minimum_size / 2
	v.scale = Vector2(0.4, 0.4)
	var tw := v.create_tween().set_parallel()
	tw.tween_property(v, "modulate:a", 1.0, 0.2 * step_scale)
	tw.tween_property(v, "scale", Vector2.ONE, 0.25 * step_scale).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## After a rebuild the hand's cards have new spots and maybe a new size. Each one glides from
## where (and as big as) it was into place, so the hand closes up instead of snapping.
func _settle_hand(was: Dictionary) -> void:
	for cv: CardView in _hand_row.get_children():
		if not was.has(cv.card):
			continue
		var from: Vector2 = was[cv.card][0]
		var ratio: float = float(was[cv.card][1]) / maxf(cv.zoom, 0.01)
		if from.distance_to(cv.global_position + cv.size * 0.5) < 1.0 and absf(ratio - 1.0) < 0.01:
			continue
		_glide(cv, from, ratio, 0.0, 0.22, false)


## Newly drawn cards (the last ones in hand, one entry each in `drawn`) slide out of the Draw
## pile's button into their spots, one after another. Cards made on the spot pop in where they sit.
func _deal_in(drawn: Array) -> void:
	if drawn.is_empty() or step_scale <= 0.0:
		return
	var kids := _hand_row.get_children()
	var first := maxi(kids.size() - drawn.size(), 0)
	for i in range(first, kids.size()):
		var cv: CardView = kids[i]
		var delay := (i - first) * 0.07
		if drawn[mini(i - first, drawn.size() - 1)]:
			_glide(cv, _pile_point("draw"), 0.22, delay, 0.24, true, "draw")
		else:
			cv.modulate.a = 0.0
			cv.scale = Vector2(0.7, 0.7)
			var tw := cv.create_tween()
			tw.tween_interval(delay * step_scale)
			tw.set_parallel()
			tw.tween_property(cv, "modulate:a", 1.0, 0.15 * step_scale)
			tw.tween_property(cv, "scale", Vector2.ONE, 0.2 * step_scale).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Moves a stand-in copy of a hand card from `from` (centre, global) at `from_scale` to wherever the
## real card sits, then shows the real one. Following the live spot keeps it right even if the row
## lays itself out again mid-move; the real card stays put and tappable throughout.
func _glide(cv: CardView, from: Vector2, from_scale: float, delay: float, dur: float, fade_in: bool, pile: String = "") -> void:
	var ghost := CardView.new().setup(cv.card, cv.zoom)
	ghost.playable = cv.playable
	ghost.selected = cv.selected
	ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx.add_child(ghost)
	ghost.scale = Vector2(from_scale, from_scale)
	ghost.global_position = from - ghost.size * 0.5
	ghost.modulate.a = 0.0 if fade_in else 1.0
	cv.modulate.a = 0.0
	# Hold the card by id, not by reference: the hand can be rebuilt mid-glide, and a lambda that
	# captured a freed node logs an engine error on every tween step.
	var cv_id := cv.get_instance_id()
	var follow := func(t: float) -> void:
		var cv_now := instance_from_id(cv_id) as CardView
		if cv_now == null or not cv_now.is_inside_tree():
			return
		var k := ease(t, 0.4)  # fast start, soft landing
		ghost.global_position = from.lerp(cv_now.global_position + cv_now.size * 0.5, k) - ghost.size * 0.5
		var sc := lerpf(from_scale, 1.0, k)
		ghost.scale = Vector2(sc, sc)
		if fade_in:
			ghost.modulate.a = minf(t * 3.0, 1.0)
	var tw := ghost.create_tween()
	if delay > 0.0:
		tw.tween_interval(delay * step_scale)
	if pile != "":
		tw.tween_callback(_bump_pile.bind(pile))
	tw.tween_method(follow, 0.0, 1.0, dur * step_scale)
	tw.tween_callback(func() -> void:
		var cv_end := instance_from_id(cv_id) as CardView
		if cv_end != null:
			cv_end.modulate.a = 1.0
		ghost.queue_free())


func _banner(text: String, col: Color) -> void:
	var l := UiKit.label(text, 40, col)
	l.add_theme_font_override("font", Palette.display())
	l.add_theme_color_override("font_outline_color", Palette.CARD_BG)
	l.add_theme_constant_override("outline_size", 8)
	_fx.add_child(l)
	l.size = Vector2(size.x, 60)
	l.position = Vector2(0, size.y * 0.42)
	l.modulate.a = 0.0
	var tw := l.create_tween()
	tw.tween_property(l, "modulate:a", 1.0, 0.12 * step_scale)
	tw.tween_interval(0.3 * step_scale)
	tw.tween_property(l, "modulate:a", 0.0, 0.15 * step_scale)
	tw.tween_callback(l.queue_free)
	await _wait(0.45)


func _float_text(v: Control, text: String, col: Color, dy: float = 0.0, chip: bool = false, font_size: int = 22) -> void:
	if v == null or not is_instance_valid(v):
		return
	var l := UiKit.label(text, font_size, col)
	l.add_theme_font_override("font", Palette.display())
	l.add_theme_color_override("font_outline_color", Palette.CARD_BG)
	l.add_theme_constant_override("outline_size", 6)
	if chip:
		var panel := StyleBoxFlat.new()
		panel.bg_color = Color(Palette.CARD_BG, 0.97)
		panel.border_color = col
		panel.set_border_width_all(1)
		panel.set_corner_radius_all(6)
		panel.content_margin_left = 8
		panel.content_margin_right = 8
		l.add_theme_stylebox_override("normal", panel)
	l.z_index = 10
	_fx.add_child(l)
	l.size = l.get_combined_minimum_size() if chip else Vector2(v.size.x + 80, 30)
	var left := clampf(v.global_position.x + (v.size.x - l.size.x) * 0.5, 4.0, maxf(4.0, size.x - l.size.x - 4.0))
	l.global_position = Vector2(left, v.global_position.y + v.size.y * 0.35 + dy)
	l.modulate.a = 0.0
	var tw := l.create_tween()
	tw.tween_property(l, "modulate:a", 1.0, 0.05)
	tw.parallel().tween_property(l, "position:y", l.position.y - 50, 0.8).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(l, "modulate:a", 0.0, 0.25)
	tw.tween_callback(l.queue_free)


func _shake(amount: float) -> void:
	if not Palette.shake:
		return
	var tw := create_tween()
	for i in 4:
		tw.tween_property(self, "position", Vector2(randf_range(-amount, amount), randf_range(-amount, amount)), 0.03)
	tw.tween_property(self, "position", Vector2.ZERO, 0.03)


func _row(sep: int) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.alignment = BoxContainer.ALIGNMENT_CENTER
	r.add_theme_constant_override("separation", sep)
	return r


func _spacer() -> Control:
	var s := Control.new()
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return s

func _present_implant_event(event: Dictionary, animate: bool = true) -> void:
	var had_daemons := not _implant_tracker.daemons.is_empty()
	_implant_tracker.consume(event)
	if animate and not had_daemons and not _implant_tracker.daemons.is_empty():
		for view in _implant_views.values():
			if view.definition.get("flags_while_daemon", false):
				view.activate()
	var id := str(event.get("id", ""))
	if animate and event.get("t", "") == "talisman" and _implant_views.has(id):
		_implant_views[id].activate()
	for view in _implant_views.values():
		view.queue_redraw()
