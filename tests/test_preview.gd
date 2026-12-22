extends TestCase
## CombatPreview: the numbers on the enemy tiles must match what the program then does, must not
## touch the fight, and must not give away anything random.

const DECK := ["jab", "jab", "jab", "brace", "brace", "brace", "kindle", "undertow", "ember_whelp", "tidewall"]


func _started(encounter: String = "mites", seed_in: int = 1) -> Combat:
	var c := make_combat(DECK, encounter, seed_in)
	c.undo_on = true
	c.start()
	c.energy = 10
	return c


func _state(c: Combat) -> String:
	return "%s | %s | hand %s | draw %s | rng %d | events %d | actions %d" % [c.summary(), c.energy, c.hand.map(func(k: CardInstance) -> int: return k.get_instance_id()),
		c.draw_pile.map(func(k: CardInstance) -> int: return k.get_instance_id()), c.rng.get_state(), c.events.size(), c.actions.size()]


func test_preview_leaves_the_fight_untouched() -> void:
	var c := _started()
	c.play_card(give(c, "jab"), 0)
	var before := _state(c)
	var foes: Array = c.enemies.duplicate()
	for i in c.hand.size():
		CombatPreview.for_board(c, i)
	eq(_state(c), before, "state")
	for i in foes.size():
		check(c.enemies[i] == foes[i], "same enemy objects (views point at them)")
	check(c.can_undo(), "the last real play can still be undone")


func test_every_card_previews_what_it_does() -> void:
	# Every program in the game on a real board: if there is a preview, running it must match.
	var shown := 0
	for id in db.ids_where(func(d: CardDef) -> bool: return d.rarity != "curse"):
		var c := _started("wisp_court", 3)
		c.enemies[0].ward = 3
		c.enemies[0].add_status("vulnerable", 1)
		c.player.add_status("might", 2)
		var idx := give(c, id)
		if not c.can_play(idx):
			continue
		var target := 0 if c.needs_target(c.hand[idx]) else -1
		var rows := CombatPreview.of(c, idx, target)
		var had: Array = c.enemies.map(func(e: Fighter) -> Array: return [e.id, e.hp])
		var at := c.events.size()
		c.play_card(idx, target)
		var revealed := c.events.slice(at).any(func(e: Dictionary) -> bool: return e["t"] in CombatUndo.REVEALS)
		for pair in had:
			var now: int = c.enemies.filter(func(e: Fighter) -> bool: return e.id == pair[0])[0].hp
			if rows.has(pair[0]):
				shown += 1
				if not revealed:
					eq(int(rows[pair[0]]["hp"]), now, "%s on %s" % [id, pair[0]])
					eq(bool(rows[pair[0]]["kill"]), now <= 0, id + " kill flag")
	check(shown > 60, "most attacks have a preview (%d)" % shown)


func test_kill_is_flagged_per_target() -> void:
	var c := _started()
	c.enemies[0].hp = 3
	var rows := CombatPreview.for_board(c, give(c, "jab"))
	eq(rows[c.enemies[0].id]["kill"], true, "a 3 HP enemy crashes")
	eq(rows[c.enemies[1].id]["kill"], false, "a healthy one doesn't")


func test_random_programs_show_nothing() -> void:
	var c := _started()
	for i in c.hand.size():
		c.rng.roll()
	for id in db.ids_where(func(d: CardDef) -> bool: return d.rarity != "curse"):
		var f := _started("wisp_court", 5)
		var idx := give(f, id)
		if not f.can_play(idx):
			continue
		var target := 0 if f.needs_target(f.hand[idx]) else -1
		var rows := CombatPreview.of(f, idx, target)
		var rng := f.rng.get_state()
		f.play_card(idx, target)
		if f.rng.get_state() != rng and f.pick_request(0).is_empty():
			check(rows.is_empty(), id + " rolls dice, so it must not preview")


func test_unplayable_has_no_preview() -> void:
	var c := _started()
	c.energy = 0
	eq(CombatPreview.for_board(c, give(c, "jab")), {})
	eq(CombatPreview.for_board(c, 99), {})
