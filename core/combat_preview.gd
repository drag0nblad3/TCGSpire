class_name CombatPreview
extends RefCounted
## What a program would do to each enemy if you ran it now, for the preview on the enemy tiles.
## It really runs the program on a cloned board (the same snapshot Undo uses), so Boost, Firewall,
## Exposed, boss rules and implants are all counted, then puts the live board back untouched.
##
## It never tells you something you couldn't know: a program that rolls anything random has no
## preview, and nothing past the first reveal (a draw, a spawn, a boss phase) is counted.


## {enemy id: {"hp": HP it would have left, "ward": Firewall left, "lost": HP lost, "kill": bool}}
## for every living enemy the program changes. Empty when there is nothing honest to show.
static func of(c: Combat, hand_idx: int, target_idx: int = -1) -> Dictionary:
	if c.phase != Combat.Phase.PLAYER or not c.can_play(hand_idx) or not c.pick_request(hand_idx).is_empty():
		return {}
	var before := {}
	for en: Fighter in c.enemies:
		if not en.is_dead():
			before[en.id] = [en.hp, en.ward]
	# Keep the live objects, let the clones take the hit, then put the live ones back.
	var snap := CombatUndo.snapshot(c)
	var live := {}
	for n in snap["vars"]:
		live[n] = c.get(n)
	var undo_was := c.undo_snap
	var undo_on := c.undo_on
	CombatUndo.restore(c, snap)
	c.undo_on = false
	var ran := c.play_card(hand_idx, target_idx)
	var random := c.rng.get_state() != int(snap["rng"])
	var entries: Array = c.events.slice(int(snap["events"]))
	for n in live:
		c.set(n, live[n])
	c.undo_snap = undo_was
	c.undo_on = undo_on
	c.rng.set_state(int(snap["rng"]))
	c.events.resize(int(snap["events"]))
	if not ran or random:
		return {}
	var out := {}
	for e: Dictionary in entries:
		if str(e.get("t", "")) in CombatUndo.REVEALS:
			break
		var id := str(e.get("target", ""))
		if not before.has(id) or e["t"] not in ["damage", "ward", "heal", "sync"]:
			continue
		var row: Dictionary = out.get(id, {"hp": before[id][0], "ward": before[id][1]})
		row["hp"] = int(e.get("hp", row["hp"]))
		row["ward"] = int(e.get("ward", row["ward"]))
		out[id] = row
	for id in out:
		out[id]["lost"] = maxi(0, int(before[id][0]) - int(out[id]["hp"]))
		out[id]["kill"] = int(out[id]["hp"]) <= 0
	return out


## One preview per enemy tile: a targeted program is aimed at each enemy in turn.
static func for_board(c: Combat, hand_idx: int) -> Dictionary:
	if hand_idx < 0 or hand_idx >= c.hand.size():
		return {}
	if not c.needs_target(c.hand[hand_idx]):
		return of(c, hand_idx)
	var out := {}
	for i in c.enemies.size():
		if c.enemies[i].is_dead():
			continue
		var one := of(c, hand_idx, i)
		if one.has(c.enemies[i].id):
			out[c.enemies[i].id] = one[c.enemies[i].id]
	return out
