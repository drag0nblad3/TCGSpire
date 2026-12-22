class_name GameAudio
extends Node
## Sound effects: pre-rendered stereo cues (assets/sfx, built by tools/compose_sfx.py) on their own
## bus, plus phone vibration for the big moments. Presentation only: never consumes gameplay RNG.
const DIR := "res://assets/sfx/%s.ogg"
const BUS := "SFX"
const VOICES := 12
const CUES := ["tap", "select", "error", "draw", "shuffle", "travel", "purchase", "upgrade", "delete", "reward", "boss",
	"virus", "energy", "implant", "loop", "hit", "hit_heavy", "block", "break", "ward", "heal", "glitch", "summon", "death",
	"explode", "turn", "enemy_turn", "lethal", "pack", "common", "uncommon", "rare", "mythic", "victory", "defeat",
	"street", "ember", "tide", "bloom", "void", "chrome", "noise"]
## Card factions whose cue has another name.
const ALIAS := {"neutral": "street", "joint": "street"}
## Attack hits this big get the heavy cue.
const HEAVY_HIT := 14
## Moments the music steps back for (seconds).
const DUCKS := {"boss": 1.8, "victory": 1.8, "defeat": 2.2, "mythic": 1.6, "rare": 0.8, "lethal": 0.6}
## Vibration length (ms) per cue.
const BUZZ := {"hit_heavy": 35, "boss": 90, "death": 20, "explode": 40, "lethal": 60, "mythic": 60, "defeat": 120, "error": 15}
static var instance: GameAudio
var muted := false
var volume := 0.6
var haptics := true
var _cache: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _last: Dictionary = {}
var _variation := 0
## Climbs with each hit of a multi-hit attack, so a flurry rises in pitch.
var _combo := 0


func _ready() -> void:
	instance = self
	ensure_buses()
	for cue in CUES:
		_cache[cue] = load(DIR % cue)
	for i in VOICES:
		var player := AudioStreamPlayer.new()
		player.bus = BUS
		add_child(player)
		_players.append(player)


func _exit_tree() -> void:
	if instance == self:
		instance = null


## Music and SFX buses, and a limiter on the master so stacked hits never clip.
static func ensure_buses() -> void:
	for bus in [BUS, GameMusic.BUS]:
		if AudioServer.get_bus_index(bus) < 0:
			AudioServer.add_bus()
			AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
			AudioServer.set_bus_send(AudioServer.bus_count - 1, "Master")
			if bus == GameMusic.BUS:
				var low := AudioEffectLowPassFilter.new()
				low.cutoff_hz = GameMusic.OPEN_HZ
				AudioServer.add_bus_effect(AudioServer.bus_count - 1, low)
	if AudioServer.get_bus_effect_count(0) == 0:
		var limiter := AudioEffectHardLimiter.new()
		limiter.ceiling_db = -0.8
		AudioServer.add_bus_effect(0, limiter)


func configure(settings: Dictionary) -> void:
	muted = bool(settings.get("sfx_muted", false))
	volume = clampf(float(settings.get("sfx_volume", 0.6)), 0.0, 1.0)
	haptics = not bool(settings.get("no_haptics", false))
	for player in _players:
		player.volume_db = level_db(volume)
		if muted or volume == 0.0:
			player.stop()


## Slider position to dB. Slightly curved so the lower half of the slider is useful; the top sits
## above unity and the master limiter catches stacked peaks.
static func level_db(v: float) -> float:
	return linear_to_db(maxf(pow(v, 1.3) * 1.6, 0.0001))


static func play(cue: String) -> void:
	if is_instance_valid(instance):
		instance._play(ALIAS.get(cue, cue))


## The cue for a combat event, with the pitch climb for multi-hit attacks.
static func play_event(e: Dictionary, combo: int = 0) -> void:
	if is_instance_valid(instance):
		instance._combo = combo
		instance._play(event_cue(e))
		instance._combo = 0


func _play(cue: String) -> void:
	if cue == "" or not _cache.has(cue) or DisplayServer.get_name() == "headless":
		return
	if haptics and BUZZ.has(cue):
		Input.vibrate_handheld(BUZZ[cue])
	if muted or volume <= 0.0:
		return
	var now := Time.get_ticks_msec()
	if now - int(_last.get(cue, -1000)) < 45:
		return
	_last[cue] = now
	if DUCKS.has(cue) and is_instance_valid(GameMusic.instance):
		GameMusic.instance.duck(DUCKS[cue])
	for player in _players:
		if not player.playing:
			player.stream = _cache[cue]
			player.volume_db = level_db(volume)
			# Small repeating detune so the same cue twice in a row doesn't sound copied.
			player.pitch_scale = (1.0 + float((_variation * 3) % 7 - 3) * 0.014) * pow(2.0, mini(_combo, 7) / 12.0)
			_variation += 1
			player.play()
			return


static func event_cue(e: Dictionary) -> String:
	match e.get("t", ""):
		"damage":
			if int(e.get("blocked", 0)) > 0:
				return "break" if int(e.get("ward", 0)) == 0 else "block"
			var amount := int(e.get("amount", 0))
			return "hit_heavy" if amount >= HEAVY_HIT else ("hit" if amount > 0 else "")
		"ward", "heal", "summon", "death": return str(e["t"])
		"draw": return "draw"
		"reshuffle": return "shuffle"
		"loop": return "loop"
		"talisman", "rule": return "implant"
		"energy", "refresh", "rally": return "energy"
		"spawn", "hatch", "phase": return "summon"
		"status": return "virus" if e.get("status", "") == "burn" else "glitch"
		"strip", "fuel", "devour": return "delete"
		"interrupt": return "glitch"
		"immune", "shield_up": return "block"
		"shield_down": return "break"
		"evolve": return "upgrade"
		"expire": return "death"
		"daemon_explosion": return "explode"
		"enemy_phase": return "enemy_turn"
		"turn_start": return "turn"
		"combat_end": return "victory" if e.get("won", false) else "defeat"
	return ""


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		for player in _players:
			player.stop()
