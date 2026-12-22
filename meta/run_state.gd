class_name RunState
extends RefCounted
## One roguelike run: deck, HP, gold, talismans, map position and heat level.
## Built from the base deck plus a few cards the player picks from their
## collection. All randomness forks from the run seed, so a run replays exactly.

var db: CardDB
var seed_value := 0
var rng: GameRng
var deck: Array = []
var hp := 0
var max_hp := 0
var gold := 0
var floor_num := 0
var heat := 0
var talismans: Array = []
## Saved map-trigger counts; recent pulses are presentation-only and consumed once.
var implant_activations: Dictionary = {}
var implant_recent: Array = []
var map: RunMap
var node_id := -1
var jumps_used := 0  # jump charges spent this act
## What implants did on the last jump (shown by the UI, not saved).
var jump_lines: Array = []
var path: Array = []
var combats_won := 0
var elites_won := 0
var boss_won := false
var act := 1
var acts_cleared := 0
## Heat mod "double_cross": the client turns on you for the final act.
var double_crossed := false
var over := false
## Deep Stack (endless): `deep_ok` is set at run start when the profile has unlocked it. After the
## final Core the run waits (`deep_pending`) for descend() or jack_out(); `deep` counts layers entered.
var deep_ok := false
var deep := 0
var deep_pending := false
## Deep Stack Cores breached; each still pays a crew pack (Profile.run_pack_list).
var deep_cores := 0
var card_plays: Dictionary = {}
var remove_cost := 0
var outcome_counter := 0
var reward_rerolls_left := 0
var event_rerolls_left := 0
## Talisman ids this player hasn't unlocked yet (excluded from rolls).
var locked_talismans: Array = []
## Subroutines (run perks) loaded this run, in order.
var perks: Array = []
## Permanent progress copied from the profile at start: rig perk ranks and
## firmware cards (card id -> firmware level; every copy joins the deck with scaled numbers).
var rig: Dictionary = {}
var firmware: Dictionary = {}
## Card id -> mod id baked into its firmware (every copy arrives with that mod).
var firmware_mods: Dictionary = {}
var mods_installed := 0
## The job: client faction ("" = freelance) and the crews it runs against.
## Targets are banned (picks and offers) and their enemies show up on the map.
var job := ""
var banned: Array = []
## Records: counters from every fight (Records.tally_combat), the job's bonus clause ids,
## and the daily breach date ("" = a normal run).
var tally: Dictionary = {}
var clauses: Array = []
## ICE database counts gathered this run (enemy id -> {seen, crashed, lost}); Profile folds them in at run end.
var ice: Dictionary = {}
## Events met this run, "deep:act:floor" -> id (pick_event avoids repeats until every fitting event was seen).
var events_seen: Dictionary = {}
var daily := ""
## Weekly challenge: its week key ("" = not one) and modifier ids (data/weekly.json).
## A weekly run copies no rig ranks and no firmware: every program plays at base level.
var weekly := ""
var weekly_mods: Array = []


## picks: card ids chosen from the player's collection (must own each one).
## job: client faction id (see Jobs). targets: crews the job runs against
## (default: the client's rivals); their cards are dropped from picks.
## challenge: a Weekly.challenge() dict for a weekly run (no rig, no firmware, its modifiers on).
static func start(db_in: CardDB, profile: Profile, picks: Array, seed_in: int, heat_in: int = 0, job_in: String = "", targets: Array = [], challenge: Dictionary = {}) -> RunState:
	var r := RunState.new()
	r.db = db_in
	r.seed_value = seed_in
	r.rng = GameRng.new(seed_in)
	r.heat = heat_in
	r.job = job_in
	r.banned = targets.duplicate() if not targets.is_empty() else Jobs.banned(db_in, job_in)
	if challenge.is_empty():
		r.rig = profile.rig.duplicate()
		r.firmware = profile.firmware.duplicate()
		r.firmware_mods = profile.firmware_mods.duplicate()
	else:
		r.weekly = str(challenge["week"])
		r.weekly_mods = challenge.get("mods", []).duplicate()
	r.reward_rerolls_left = int(r.perk_mod("reward_rerolls"))
	r.event_rerolls_left = int(r.perk_mod("event_rerolls"))
	r.max_hp = int(db_in.balance.get("player", {}).get("max_hp", 60)) + int(r.heat_mod("max_hp", 0)) + int(r.perk_mod("max_hp"))
	r.hp = r.max_hp
	r.gold = int(db_in.balance.get("start_gold", 50)) + int(r.perk_mod("start_gold"))
	r.remove_cost = int(db_in.balance.get("shop", {}).get("remove_base", 50))
	for raw in profile.base_deck(db_in):
		var bid := str(raw)
		r.deck.append(r.make_card(bid.trim_suffix("+"), bid.ends_with("+")))
	var allowed := profile.starter_picks(db_in)
	var problem := Jobs.check(db_in, job_in, picks.slice(0, allowed), r.banned)
	if problem != "":
		push_warning("Job '%s': %s (extra picks dropped)" % [job_in, problem])
	var used := {}
	for id in Jobs.fit(db_in, job_in, picks.slice(0, allowed), r.banned):
		used[id] = int(used.get(id, 0)) + 1
		if used[id] > profile.deck_copies(db_in, id):
			push_error("Run pick '%s' exceeds owned copies" % id)
			continue
		r.deck.append(r.make_card(id))
	var curse := str(r.heat_mod("start_curse", ""))
	if curse != "":
		r.deck.append(db_in.instance(curse))
	for tid in db_in.talismans:
		if int(db_in.talismans[tid].get("unlock_level", 1)) > profile.level():
			r.locked_talismans.append(tid)
	r.map = RunMap.generate(db_in, r.rng.fork("map:1"), 1, r.banned)
	var start_t := str(db_in.balance.get("start_talisman", ""))
	if start_t != "":
		r.add_talisman(start_t)
	for i in int(r.perk_mod("start_implants")):
		r.add_talisman(r.roll_talisman("common", r.rng.fork("rig_implant:%d" % i), false))
	var n_mods := int(r.perk_mod("start_mods"))
	if n_mods > 0:
		RunOutcomes.apply(r, {"op": "mod", "amount": n_mods, "rarity": "common"})
	for i in int(r.perk_mod("start_perks")):
		RunOutcomes.apply(r, {"op": "perk"})
	for m in Weekly.mods_of(db_in, r.weekly_mods):
		for o in m.get("pickup", []):
			RunOutcomes.apply(r, o)
	return r


## Default picks for a quick start: first owned non-starter cards. With a job,
## the client's cards come first and banned factions are skipped.
static func default_picks(db_in: CardDB, profile: Profile, job_in: String = "", targets: Array = []) -> Array:
	var n := profile.starter_picks(db_in)
	var ban := targets if not targets.is_empty() else Jobs.banned(db_in, job_in)
	var out: Array = []
	if job_in != "":
		var need := Jobs.required(db_in, job_in, n)
		for id in profile.collection.owned_ids():
			var c := db_in.card(id)
			if c == null or not c.is_of(job_in) or c.banned_by(ban) or c.rarity == "starter":
				continue
			for k in profile.deck_copies(db_in, id):
				if out.size() < need:
					out.append(id)
	for id in db_in.balance.get("default_picks", []):
		var c := db_in.card(id)
		if c != null and not c.banned_by(ban) and profile.deck_copies(db_in, id) > out.count(id) and out.size() < n:
			out.append(id)
	for id in profile.collection.owned_ids():
		if out.size() >= n:
			break
		if id in out:
			continue
		var c := db_in.card(id)
		if c != null and c.rarity != "starter" and not c.banned_by(ban):
			out.append(id)
	return Jobs.fit(db_in, job_in, out.slice(0, n), ban)


# --- heat ---------------------------------------------------------------------

## Combined value of a heat modifier across all active heat levels.
## Numbers add (multipliers stored as +0.1 = +10%); strings take the last value.
func heat_mod(key: String, default: Variant) -> Variant:
	var levels: Array = db.balance.get("heat", [])
	var v: Variant = default
	for i in mini(heat, levels.size()):
		var mods: Dictionary = levels[i].get("mods", {})
		if mods.has(key):
			v = (float(v) + float(mods[key])) if (default is int or default is float) else mods[key]
	if default is int or default is float:
		for m in Weekly.mods_of(db, weekly_mods):
			v = float(v) + float(m.get("heat", {}).get(key, 0.0))
	return v


## Heat stat boosts compound: each level's pct multiplies the ones below it.
func heat_mult(key: String) -> float:
	var levels: Array = db.balance.get("heat", [])
	var v := 1.0
	for i in mini(heat, levels.size()):
		v *= 1.0 + float(levels[i].get("mods", {}).get(key, 0.0))
	v = pow(v, heat_act_share(db, act))
	for m in Weekly.mods_of(db, weekly_mods):
		v *= 1.0 + float(m.get("heat", {}).get(key, 0.0))
	return v


## How much of the heat scaling this act takes (an exponent on the multiplier): your deck starts
## small whatever the heat, so the first acts ramp up to the full number.
static func heat_act_share(db_in: CardDB, act_in: int) -> float:
	var table: Array = db_in.balance.get("heat_act_share", [])
	return 1.0 if table.is_empty() else float(table[clampi(act_in - 1, 0, table.size() - 1)])


## Sum of a perk modifier over this run's subroutines and the rig (x rank).
func perk_mod(key: String) -> float:
	var v := 0.0
	for pid in perks:
		v += float(db.perks.get(pid, {}).get("mods", {}).get(key, 0.0))
	for pid in rig:
		v += Perks.mod_at(db.perks.get(pid, {}), key, int(rig[pid]))
	for tid in talismans:
		v += float(db.talismans.get(tid, {}).get("mods", {}).get(key, 0.0))
	for m in Weekly.mods_of(db, weekly_mods):
		v += float(m.get("mods", {}).get(key, 0.0))
	return v


## Act-start easing: on the first `act_start_ease.floors` floors of each act, enemy HP
## and damage get these pcts on top of everything else (multiplied after the clamps).
func act_start_eased() -> bool:
	var ease: Dictionary = db.balance.get("act_start_ease", {})
	var node := current_node()
	return not node.is_empty() and int(node["row"]) < int(ease.get("floors", 0))


func act_start_mult(key: String) -> float:
	if not act_start_eased():
		return 1.0
	return maxf(1.0 + float(db.balance.get("act_start_ease", {}).get(key, 0.0)), 0.0)


func combat_opts() -> Dictionary:
	return {
		"max_hp": max_hp,
		"talismans": talismans,
		"perks": perks.map(func(pid: String) -> Dictionary: return db.perks[pid]) \
			+ rig.keys().filter(func(pid: String) -> bool: return int(rig[pid]) > 0 and db.perks.get(pid, {}).has("triggers")).map(func(pid: String) -> Dictionary: return db.perks[pid]) \
			+ Weekly.mods_of(db, weekly_mods),
		"extra_energy": int(perk_mod("max_energy")),
		"extra_hand": int(perk_mod("hand_size")),
		"extra_slots": int(perk_mod("board_slots")),
		"daemon_hp": int(perk_mod("daemon_hp")),
		"start_ward": int(perk_mod("start_ward")),
		"turn_ward": int(perk_mod("turn_ward")),
		"ward_retention": perk_mod("ward_retention"),
		"daemon_death_damage": int(perk_mod("daemon_death_damage")),
		"manual_crash": perk_mod("manual_crash") > 0,
		"daemon_heal": int(perk_mod("daemon_heal")),
		"daemon_ward": int(perk_mod("daemon_ward")),
		"second_wind": int(perk_mod("second_wind")),
		"enemy_hp_mult": maxf(heat_mult("enemy_hp_pct") * (1.0 + perk_mod("enemy_hp_pct")), 0.5) * act_start_mult("enemy_hp_pct") * deep_mult("enemy_hp_pct"),
		"enemy_might": int(heat_mod("enemy_might", 0)),
		"enemy_dmg_mult": maxf(heat_mult("enemy_dmg_pct") * (1.0 + perk_mod("enemy_dmg_pct")), 0.5) * act_start_mult("enemy_dmg_pct") * deep_mult("enemy_dmg_pct"),
	}


## Deep Stack scaling: each layer below the final Core compounds balance.deep_stack pcts.
func deep_mult(key: String) -> float:
	return pow(1.0 + float(db.balance.get("deep_stack", {}).get(key, 0.0)), deep)


## Leaves the Stack with the win after the final Core (or any Deep Stack Core).
func jack_out() -> void:
	deep_pending = false
	over = true


## Goes one layer deeper: a fresh last-act map with tougher sentries. No packs or rep down here.
func descend() -> void:
	if not deep_pending:
		return
	deep_pending = false
	deep += 1
	node_id = -1
	path = []
	jumps_used = 0
	map = RunMap.generate(db, rng.fork("map:deep:%d" % deep), act, banned, "")
	hp = mini(max_hp, hp + int((max_hp - hp) * float(db.balance.get("act_heal_pct", 0.5))))


# --- map ----------------------------------------------------------------------

func available_nodes() -> Array:
	if over or deep_pending:
		return []
	if node_id < 0:
		return map.start_nodes()
	return map.node(node_id)["next"] + jump_moves()


## Jumps are an earned ability: subroutines/rig perks with the "jumps" mod give
## charges per layer (act). A jump spends one to go diagonally up to the next
## floor through walls, onto a node with no normal link (vaults included). You play
## the node you land on.
func jump_moves() -> Array:
	if over or node_id < 0 or jumps_left() <= 0:
		return []
	return map.jump_targets(node_id)


func jumps_total() -> int:
	return int(perk_mod("jumps"))


func jumps_left() -> int:
	return maxi(0, jumps_total() - jumps_used)


## True if path[i] was reached by a jump.
func was_jump(i: int) -> bool:
	return i > 0 and i < path.size() and int(path[i]) not in map.node(path[i - 1])["next"]


func current_node() -> Dictionary:
	return {} if node_id < 0 else map.node(node_id)


func enter(id: int) -> Dictionary:
	if id not in available_nodes():
		push_error("Node %d not reachable" % id)
		return {}
	var jumped: bool = id in jump_moves()
	if jumped:
		jumps_used += 1
	node_id = id
	path.append(id)
	var node := map.node(id)
	floor_num = (act - 1) * map.rows.size() + int(node["row"]) + 1
	jump_lines = Talismans.fire_run(self, "jump") if jumped else []
	if str(node.get("type", "")) == "rest":
		jump_lines.append_array(Talismans.fire_run(self, "rest"))
	return node


# --- combat -------------------------------------------------------------------

func start_combat(encounter_id: String) -> Combat:
	var c := Combat.create(db, deck, encounter_id, rng.fork("combat:%d" % floor_num), hp, combat_opts())
	return c


## Returns rewards: {"gold": int, "cards": [ids], "talisman": id or ""}.
func finish_combat(c: Combat) -> Dictionary:
	hp = c.player.hp
	c.sync_origins()
	Records.tally_combat(self, c)
	Records.tally_ice(self, c)
	for id in c.play_counts():
		card_plays[id] = int(card_plays.get(id, 0)) + c.play_counts()[id]
	var rewards := {"gold": 0, "cards": [], "talisman": ""}
	if c.phase != Combat.Phase.WON:
		over = true
		return rewards
	combats_won += 1
	var kind := str(db.encounters.get(c.encounter_id, {}).get("kind", "normal"))
	var g: Array = db.balance.get("gold", {}).get(kind, [10, 20])
	rewards["gold"] = int(rng.fork("gold:%d" % floor_num).range_i(int(g[0]), int(g[1])) * (1.0 + perk_mod("gold_pct")))
	gold += rewards["gold"]
	var mend := int(perk_mod("combat_heal"))
	if mend > 0:
		var before_hp := hp
		hp = mini(max_hp, hp + mend)
		rewards["healed"] = hp - before_hp
	rewards["cards"] = reward_choices(kind)
	rewards["up"] = rewards["cards"].filter(func(id: String) -> bool: return offer_upgraded(id, kind))
	rewards["kind"] = kind
	if kind == "elite" or (kind == "boss" and (act < total_acts() or deep_ok)):
		rewards["perks"] = perk_choices(int(db.balance.get("perk_choices", 3)) + int(perk_mod("perk_choices")), rng.fork("perks:%d" % floor_num))
	if current_node().get("type", "") == "vault":
		rewards["vault"] = open_vault()
	if kind == "elite":
		elites_won += 1
		rewards["talisman"] = roll_talisman("", rng.fork("elite_t:%d" % floor_num))
	if kind == "boss":
		if deep == 0:
			acts_cleared += 1
		else:
			deep_cores += 1
		rewards["talisman"] = roll_talisman("boss", rng.fork("boss_t:%d" % (act + deep)))
		if act < total_acts():
			_next_act()
			rewards["act_started"] = act
		else:
			boss_won = true
			if deep_ok:
				deep_pending = true
			else:
				over = true
	return rewards


## The crew whose packs this run's Cores pay: the client hiring you (Street when freelance).
func client_crew() -> String:
	return job if Lexicon.FACTION.has(job) else "neutral"


func total_acts() -> int:
	return int(db.balance.get("acts", 1))


func _next_act() -> void:
	act += 1
	node_id = -1
	path = []
	jumps_used = 0
	var boss_faction := ""
	if act == total_acts() and job != "" and float(heat_mod("double_cross", 0.0)) > 0.0 and job not in banned:
		# The client sells you out: their crew joins the targets, their programs
		# stop showing up, and the final Core is theirs.
		double_crossed = true
		banned.append(job)
		boss_faction = job
	map = RunMap.generate(db, rng.fork("map:%d" % act), act, banned, boss_faction)
	var before := hp
	hp = mini(max_hp, hp + int((max_hp - hp) * float(db.balance.get("act_heal_pct", 0.5))))
	if hp < before:
		hp = before


func reward_choices(kind: String = "normal") -> Array:
	return Packs.reward_choices(db, rng.fork("reward:%d" % floor_num), kind, int(perk_mod("reward_choices")) if kind != "shop" else 0, banned, [], OfferNudge.card_weigher(self))


func reroll_reward(kind: String, current: Array) -> Array:
	if over or reward_rerolls_left <= 0 or kind not in ["normal", "elite", "boss"] or current.is_empty():
		return []
	var roll := rng.fork("reward_reroll:%d:%d" % [floor_num, reward_rerolls_left])
	var choices := Packs.reward_choices(db, roll, kind, int(perk_mod("reward_choices")), banned, current, OfferNudge.card_weigher(self))
	if choices.size() != current.size():
		return []
	reward_rerolls_left -= 1
	return choices


## Creds paid for passing on a fight's program reward (balance.reward_skip_gold by fight kind).
func reward_skip_gold(kind: String) -> int:
	return int(db.balance.get("reward_skip_gold", {}).get(kind, 0))


## Skip a fight's program reward: pays its creds. Returns the amount.
func skip_reward(kind: String) -> int:
	var amount := 0 if over else reward_skip_gold(kind)
	gold += amount
	return amount


## New card for this run's deck (firmware cards arrive with their firmware level).
func make_card(id: String, upgraded: bool = false) -> CardInstance:
	var c := db.instance(id, upgraded, int(firmware.get(id, 0)))
	if c != null:
		c.fw_scale = db.firmware_scale()
	if c != null and firmware_mods.has(id) and CardMods.can_apply(db.mod(firmware_mods[id]), c):
		c.mod = db.mod(firmware_mods[id])
	return c


## up: the copy arrives one upgrade step ahead (see offer_upgraded).
func add_card(id: String, up: bool = false) -> void:
	deck.append(offer_card(id, up))


## The copy an offer hands over: make_card plus one level_up when up.
func offer_card(id: String, up: bool = false) -> CardInstance:
	var c := make_card(id)
	if up and c != null and c.can_level_up(deck_maxed(deck)):
		c.level_up()
	return c


## Chance (0-1) that a program offered by `kind` ("normal", "elite", "boss",
## "shop") arrives upgraded: balance.offer_upgrade, rising with act, deep layer and heat.
func offer_upgrade_chance(kind: String) -> float:
	var cfg: Dictionary = db.balance.get("offer_upgrade", {})
	var p := float(cfg.get("base", 0.0)) + float(cfg.get("per_act", 0.0)) * (act - 1 + deep) + float(cfg.get("per_heat", 0.0)) * heat
	p *= float(cfg.get("kind_mult", {}).get(kind, 1.0))
	return clampf(p, 0.0, float(cfg.get("max", 1.0)))


## True when this floor's `kind` offer of card id comes upgraded. Seeded per
## floor/kind/card, so a resumed reward or shop shows the same upgrades and the
## other offer streams stay untouched.
func offer_upgraded(id: String, kind: String) -> bool:
	if kind == "":
		kind = "normal"
	var c := make_card(id)
	if c == null or not c.can_level_up(deck_maxed(deck)):
		return false
	return rng.fork("offer_up:%s:%d:%s" % [kind, floor_num, id]).chance(offer_upgrade_chance(kind))


# --- perks (subroutines) ------------------------------------------------------

## Up to n distinct run perks you don't have yet.
func perk_choices(n: int, r: GameRng) -> Array:
	var pool := Perks.ids(db, "run").filter(func(id: String) -> bool: return id not in perks)
	r.shuffle(pool)
	return pool.slice(0, n)


## Loads a subroutine. Returns log lines for the UI (empty if it can't be loaded).
func add_perk(id: String) -> Array:
	if id == "" or id in perks or db.perks.get(id, {}).get("scope", "") != "run":
		return []
	perks.append(id)
	var lines: Array = ["Loaded %s" % db.perks[id]["name"]]
	for o in db.perks[id].get("pickup", []):
		var line := RunOutcomes.apply(self, o)
		if line != "":
			lines.append(line)
	return lines


# --- card mods ----------------------------------------------------------------

## rarity "" = weighted roll from balance.mod_weights.
func roll_mod(rarity: String, r: GameRng) -> String:
	if rarity == "":
		rarity = str(r.weighted(db.balance.get("mod_weights", {"common": 1})))
	var pool := db.mods.keys().filter(func(id: String) -> bool: return db.mods[id].get("rarity", "") == rarity)
	pool.sort()
	# Prefer mods some card in the deck can take, so a random mod is never wasted.
	var fits := func(id: String) -> bool: return not mod_targets(id).is_empty()
	var fitting := pool.filter(fits)
	if fitting.is_empty():
		# Nothing of that rarity fits: fall back to any mod that does.
		fitting = db.mods.keys().filter(fits)
		fitting.sort()
	if not fitting.is_empty():
		pool = fitting
	return str(r.pick(pool)) if not pool.is_empty() else ""


## Deck indices of cards that can take this mod.
func mod_targets(mod_id: String) -> Array:
	var m := db.mod(mod_id)
	var out: Array = []
	for i in deck.size():
		if CardMods.can_apply(m, deck[i]):
			out.append(i)
	return out


func install_mod(deck_idx: int, mod_id: String) -> bool:
	if deck_idx < 0 or deck_idx >= deck.size() or not CardMods.can_apply(db.mod(mod_id), deck[deck_idx]):
		return false
	deck[deck_idx].mod = db.mod(mod_id)
	mods_installed += 1
	return true


## Distinct mods offered at a safehouse ("tinker"); each fits at least one card.
func mod_choices(n: int, r: GameRng) -> Array:
	var out: Array = []
	for i in n * 6:
		if out.size() >= n:
			break
		var mid := roll_mod("", r)
		if mid != "" and mid not in out and not mod_targets(mid).is_empty():
			out.append(mid)
	return out


# --- talismans ----------------------------------------------------------------

func add_talisman(id: String) -> void:
	if id == "" or id in talismans or not db.talismans.has(id):
		return
	talismans.append(id)
	implant_recent.append(id)
	for o in db.talismans[id].get("pickup", []):
		RunOutcomes.apply(self, o)


## rarity "" = weighted roll from balance.talisman_weights.
## nudge false = plain odds (the shop's half-of-the-offer limit is used up).
func roll_talisman(rarity: String, r: GameRng, nudge: bool = true) -> String:
	if rarity == "":
		rarity = str(r.weighted(db.balance.get("talisman_weights", {"common": 1})))
	var pool: Array = []
	for id in db.talismans:
		var t: Dictionary = db.talismans[id]
		if t.get("rarity", "") == rarity and id not in talismans and id not in locked_talismans and str(t.get("faction", "")) not in banned:
			pool.append(id)
	pool.sort()
	if pool.is_empty() and rarity != "common":
		return roll_talisman("common", r, nudge)
	if not nudge:
		return str(r.pick(pool)) if not pool.is_empty() else ""
	# Hidden nudge toward implants that fit the deck or answer this act's boss.
	var have := OfferNudge.deck_tags(self)
	var wants := OfferNudge.boss_wants(self)
	var weigh := func(id: String) -> float: return OfferNudge.talisman_weight(self, id, have, wants)
	return str(OfferNudge.pick(r, pool, weigh)) if not pool.is_empty() else ""


# --- rest / shop / events -----------------------------------------------------

func rest_heal_amount() -> int:
	var pct := float(db.balance.get("rest_heal_pct", 0.3)) * (1.0 + float(heat_mod("rest_heal_pct", 0.0)) + perk_mod("rest_heal_pct"))
	return mini(max_hp - hp, int(max_hp * pct))


func rest_heal() -> int:
	var amt := rest_heal_amount()
	hp += amt
	return amt


## In-run upgrades climb the firmware ladder (v1, v2); the designed (+) upgrade
## of a v2 card only opens once the whole deck is at v2.
func upgrade_card(deck_idx: int) -> bool:
	if deck_idx < 0 or deck_idx >= deck.size():
		return false
	var card: CardInstance = deck[deck_idx]
	if not card.can_level_up(deck_maxed(deck)):
		return false
	card.level_up()
	return true


## True when no card in cards can still climb to v2.
static func deck_maxed(cards: Array) -> bool:
	return cards.all(func(c: CardInstance) -> bool: return c.def.rarity == "curse" or c.fw >= c.fw_scale.size() - 1)


## Cards an automatic upgrade may pick: the lowest level that can still climb.
static func upgrade_candidates(cards: Array) -> Array:
	var maxed := deck_maxed(cards)
	var ok := cards.filter(func(c: CardInstance) -> bool: return c.can_level_up(maxed))
	if ok.is_empty():
		return ok
	var low: int = ok.map(func(c: CardInstance) -> int: return c.fw).min()
	return ok.filter(func(c: CardInstance) -> bool: return c.fw == low)


## {"cards": [{"id", "price"}], "talismans": [{"id", "price"}], "remove": price}
## A sealed vault (reached only by a jump, guarded by an elite): after the fight,
## a rare implant plus a stack of creds on top of the elite's rewards.
## Returns {"talisman": id or "", "gold": int, "lines": implant log lines}.
func open_vault() -> Dictionary:
	var cfg: Dictionary = db.balance.get("vault", {})
	var r := rng.fork("vault:%d" % floor_num)
	var tid := roll_talisman(str(cfg.get("talisman", "rare")), r)
	if tid == "":
		tid = roll_talisman("", r)
	if tid != "":
		add_talisman(tid)
	var g: Array = cfg.get("gold", [60, 90])
	var gold_won := r.range_i(int(g[0]), int(g[1]))
	gold += gold_won
	return {"talisman": tid, "gold": gold_won, "lines": Talismans.fire_run(self, "vault")}


func make_shop() -> Dictionary:
	var cfg: Dictionary = db.balance.get("shop", {})
	var r := rng.fork("shop:%d" % floor_num)
	var prices: Dictionary = cfg.get("card_price", {})
	var off := clampf(1.0 - perk_mod("shop_discount_pct"), 0.3, 1.0)
	var cards: Array = []
	for id in Packs.reward_choices(db, r, "shop", 0, banned, [], OfferNudge.card_weigher(self)):
		var c := db.card(id)
		cards.append({"id": id, "price": int((int(prices.get(c.rarity, 50)) + r.range_i(-5, 5)) * off), "up": offer_upgraded(id, "shop")})
	var tal: Array = []
	var room := OfferNudge.limit(db, 2)
	var have := OfferNudge.deck_tags(self)
	var wants := OfferNudge.boss_wants(self)
	for i in 2:
		var tid := roll_talisman("", r, room > 0)
		if OfferNudge.talisman_weight(self, tid, have, wants) > 1.0001:
			room -= 1
		if tid != "" and db.talismans[tid]["rarity"] != "boss" and tid not in tal.map(func(x: Dictionary) -> String: return x["id"]):
			var tp: Dictionary = cfg.get("talisman_price", {})
			tal.append({"id": tid, "price": int(int(tp.get(db.talismans[tid]["rarity"], 150)) * off)})
	var mods: Array = []
	var mp: Dictionary = cfg.get("mod_price", {})
	for mid in mod_choices(int(cfg.get("mod_count", 2)), r):
		mods.append({"id": mid, "price": int(int(mp.get(db.mods[mid]["rarity"], 60)) * off)})
	return {"cards": cards, "talismans": tal, "mods": mods, "remove": remove_price()}


## What deleting a program costs right now (rig perks can discount it).
func remove_price() -> int:
	var pct := clampf(perk_mod("remove_discount_pct"), 0.0, 1.0)
	return maxi(roundi((remove_cost - int(perk_mod("remove_discount"))) * (1.0 - pct)), 0)


## Buys a shop mod and installs it on deck[deck_idx].
func buy_mod(item: Dictionary, deck_idx: int) -> bool:
	if gold < int(item["price"]) or item.get("sold", false):
		return false
	if not install_mod(deck_idx, item["id"]):
		return false
	gold -= int(item["price"])
	item["sold"] = true
	return true


func buy(item: Dictionary, is_talisman: bool) -> bool:
	if gold < int(item["price"]) or item.get("sold", false):
		return false
	gold -= int(item["price"])
	item["sold"] = true
	if is_talisman:
		add_talisman(item["id"])
	else:
		add_card(item["id"], bool(item.get("up", false)))
	return true


func remove_card(deck_idx: int) -> bool:
	if gold < remove_price() or deck_idx < 0 or deck_idx >= deck.size():
		return false
	gold -= remove_price()
	deck.remove_at(deck_idx)
	remove_cost += int(db.balance.get("shop", {}).get("remove_step", 25))
	return true


## A random event that fits this act and job, preferring ones not seen yet this run.
## Event fields: "acts" (only these acts), "job" (only on a crew job, needs a target),
## text "{client}"/"{target}" (crew names), outcome "faction": "client" (the client crew).
func pick_event() -> Dictionary:
	var fits: Array = []
	for id in db.events:
		var ev: Dictionary = db.events[id]
		if ev.has("acts") and act not in ev["acts"]:
			continue
		if bool(ev.get("job", false)) and (not Lexicon.FACTION.has(job) or job == "neutral" or banned.is_empty()):
			continue
		fits.append(id)
	fits.sort()
	# Keyed by where it was met, so re-entering the same node (a resumed run) gets the same event.
	var here := "%d:%d:%d" % [deep, act, floor_num]
	if events_seen.has(here) and db.events.has(str(events_seen[here])):
		return _personal_event(db.events[str(events_seen[here])])
	var seen := events_seen.values()
	var fresh := fits.filter(func(id: String) -> bool: return id not in seen)
	var pool: Array = fresh if not fresh.is_empty() else fits
	var id: String = rng.fork("event:%d" % floor_num).pick(pool)
	events_seen[here] = id
	return _personal_event(db.events[id])


func _personal_event(ev: Dictionary) -> Dictionary:
	var out: Dictionary = ev.duplicate(true)
	var target := str(banned[0]) if not banned.is_empty() else "neutral"
	for k in ["title", "text"]:
		out[k] = str(out.get(k, "")).replace("{client}", Lexicon.faction(client_crew())).replace("{target}", Lexicon.faction(target))
	for ch in out.get("choices", []):
		ch["label"] = str(ch.get("label", "")).replace("{client}", Lexicon.faction(client_crew())).replace("{target}", Lexicon.faction(target))
		for o in ch.get("outcomes", []):
			if str(o.get("faction", "")) == "client":
				o["faction"] = client_crew()
	return out


func reroll_event(current_id: String) -> Dictionary:
	if over or event_rerolls_left <= 0 or not db.events.has(current_id) or db.events.size() <= 1:
		return {}
	var ids := db.events.keys()
	ids.erase(current_id)
	ids.sort()
	var id: String = rng.fork("event_reroll:%d:%d" % [floor_num, event_rerolls_left]).pick(ids)
	event_rerolls_left -= 1
	return db.events[id]


func can_choose(choice: Dictionary) -> bool:
	var req: Dictionary = choice.get("requires", {})
	return gold >= int(req.get("gold", 0)) and hp > int(req.get("hp", 0))


## Applies an event choice. Returns log lines for the UI.
func choose(choice: Dictionary) -> Array:
	var lines: Array = []
	if not can_choose(choice):
		return lines
	for o in choice.get("outcomes", []):
		var line := RunOutcomes.apply(self, o)
		if line != "":
			lines.append(line)
	return lines


func summary() -> String:
	return "act %d floor %d hp %d/%d gold %d deck %d talismans %s perks %s" % [act, floor_num, hp, max_hp, gold, deck.size(), ",".join(talismans), ",".join(perks)]


# --- save / resume --------------------------------------------------------------

## Plain fields copied as-is by to_dict()/from_dict(). Everything random forks
## from seed_value, so restoring these replays the rest of the run exactly.
const SAVED := ["seed_value", "hp", "max_hp", "gold", "floor_num", "heat", "talismans", "node_id", "path", "jumps_used",
	"combats_won", "elites_won", "boss_won", "act", "acts_cleared", "double_crossed", "over", "card_plays",
	"remove_cost", "outcome_counter", "locked_talismans", "perks", "rig", "firmware", "firmware_mods",
	"mods_installed", "job", "banned", "tally", "clauses", "daily", "weekly", "weekly_mods", "implant_activations",
	"deep_ok", "deep", "deep_pending", "deep_cores", "ice", "events_seen"]


func to_dict() -> Dictionary:
	var d := {}
	for k in SAVED:
		var v: Variant = get(k)
		d[k] = v.duplicate(true) if v is Array or v is Dictionary else v
	var cards: Array = []
	for c: CardInstance in deck:
		cards.append({"id": c.def.id, "up": c.upgraded, "fw": c.fw, "foil": c.foil, "mod": str(c.mod.get("id", "")), "uses": c.uses})
	d["deck"] = cards
	d["map"] = {"nodes": map.nodes.duplicate(true), "rows": map.rows.duplicate(true), "act": map.act, "walls": map.walls.duplicate(true)}
	return d


static func from_dict(db_in: CardDB, d: Dictionary) -> RunState:
	var r := RunState.new()
	r.db = db_in
	for k in SAVED:
		if d.has(k):
			var v: Variant = d[k]
			r.set(k, v.duplicate(true) if v is Array or v is Dictionary else v)
	r.rng = GameRng.new(r.seed_value)
	for c in d.get("deck", []):
		var inst := db_in.instance(str(c["id"]), bool(c.get("up", false)), int(c.get("fw", 0)))
		if inst == null:
			continue
		inst.fw_scale = db_in.firmware_scale()
		inst.foil = bool(c.get("foil", false))
		inst.uses = int(c.get("uses", 0))
		if str(c.get("mod", "")) != "":
			inst.mod = db_in.mod(str(c["mod"]))
		r.deck.append(inst)
	var m := RunMap.new()
	m.nodes = d["map"]["nodes"].duplicate(true)
	m.rows = d["map"]["rows"].duplicate(true)
	m.act = int(d["map"]["act"])
	m.walls = d["map"].get("walls", []).duplicate(true)
	r.map = m
	return r
