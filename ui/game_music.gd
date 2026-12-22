class_name GameMusic
extends Node
## Two voices crossfade between original compressed loops. Same-mood navigation
## keeps the current playhead; backgrounding pauses both voices.
const PLAYLISTS := {
	"menu": ["menu", "menu_afterhours", "menu_glass"],
	"map": ["map", "map_rain", "map_drift"],
	"combat": ["combat", "combat_voltage", "combat_ghost"],
	"boss": ["boss", "boss_lockdown", "boss_blackout"],
}
const BUS := "Music"
## Low-pass cutoff: wide open in play, muffled behind the pause menu and settings.
const OPEN_HZ := 18000.0
const MUFFLED_HZ := 900.0
static var instance: GameMusic
var volume := 0.4
var muted := false
var desired := "menu"
var current := ""
var _cache: Dictionary = {}
var _voices: Array[AudioStreamPlayer] = []
var _gains := [0.0, 0.0]
var _active := 0
var _background := false
var _duck_left := 0.0
var _duck := 1.0
var _open := 1.0
var _positions: Dictionary = {}
var _track := ""
var _elapsed := 0.0
var _rotation_after := 0.0

func _ready() -> void:
	instance = self
	GameAudio.ensure_buses()
	for i in 2:
		var player := AudioStreamPlayer.new()
		player.bus = BUS
		add_child(player)
		_voices.append(player)

func _exit_tree() -> void:
	if instance == self:
		instance = null

static func mood(value: String) -> void:
	if is_instance_valid(instance) and PLAYLISTS.has(value):
		instance.desired = value

## Drops the music under a big sound for `seconds`, then lets it swell back.
func duck(seconds: float) -> void:
	_duck_left = maxf(_duck_left, seconds)


## An overlay that pauses the action (menu, settings) muffles the music behind it.
func _muffled() -> bool:
	return is_inside_tree() and get_tree().get_first_node_in_group("muffles_music") != null


func configure(settings: Dictionary) -> void:
	volume = clampf(float(settings.get("music_volume", 0.4)), 0.0, 1.0)
	muted = bool(settings.get("music_muted", false))
	if muted or volume == 0.0:
		for player in _voices:
			player.stop()
		_gains = [0.0, 0.0]
		current = ""

func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_background = true
	elif what in [NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN]:
		_background = false
	if what not in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN]:
		return
	for player in _voices:
		if is_instance_valid(player):
			player.stream_paused = _background

func _process(delta: float) -> void:
	if DisplayServer.get_name() != "headless":
		_advance(delta)

func _advance(delta: float) -> void:
	if muted or volume == 0.0 or _background:
		return
	if desired != current:
		_start_next(desired)
	elif _rotation_after > 0.0:
		_elapsed += delta
		if _elapsed >= _rotation_after:
			_start_next(desired)

	_duck_left = maxf(0.0, _duck_left - delta)
	_duck = move_toward(_duck, 0.3 if _duck_left > 0.0 else 1.0, delta * (6.0 if _duck_left > 0.0 else 0.9))
	var open := 0.0 if _muffled() else 1.0
	if _open != open:
		_open = move_toward(_open, open, delta * 4.0)
		var low := AudioServer.get_bus_effect(AudioServer.get_bus_index(BUS), 0) as AudioEffectLowPassFilter
		if low != null:
			low.cutoff_hz = MUFFLED_HZ * pow(OPEN_HZ / MUFFLED_HZ, _open)
	for i in 2:
		_gains[i] = move_toward(_gains[i], 1.0 if i == _active else 0.0, delta / 1.2)
		_voices[i].volume_db = linear_to_db(maxf(0.0001, sqrt(_gains[i]) * _duck * pow(volume, 1.3) * 1.5))
		if i != _active and _gains[i] == 0.0:
			_voices[i].stop()

func _start_next(mode: String) -> void:
	var playlist: Array = PLAYLISTS[mode]
	var position := (int(_positions.get(mode, -1)) + 1) % playlist.size()
	var track: String = playlist[position]
	if not _cache.has(track):
		var stream := load("res://assets/music/%s.ogg" % track) as AudioStreamOggVorbis
		if stream == null:
			return
		stream.loop = true
		_cache[track] = stream
	_positions[mode] = position
	_active = 1 - _active
	var player := _voices[_active]
	player.stop()
	player.stream = _cache[track]
	_gains[_active] = 0.0
	player.volume_db = -80.0
	player.play()
	current = mode
	_track = track
	_elapsed = 0.0
	# Two complete phrases before rotating. The incoming downbeat starts at
	# the loop boundary, with a short overlap to avoid abrupt ambience changes.
	_rotation_after = player.stream.get_length() * 2.0
