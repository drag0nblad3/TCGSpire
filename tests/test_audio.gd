extends TestCase

func test_every_cue_ships_as_a_short_stereo_sound() -> void:
	for cue in GameAudio.CUES:
		var stream := load(GameAudio.DIR % cue) as AudioStreamOggVorbis
		check(stream != null, cue + " is missing (python tools/compose_sfx.py)")
		if stream != null:
			check(stream.get_length() > 0.04 and stream.get_length() < 3.5, cue + " length")
			check(not stream.loop, cue + " must not loop")


func test_every_event_and_crew_has_a_cue() -> void:
	for t in ["ward", "heal", "summon", "death", "draw", "reshuffle", "loop", "talisman", "energy", "spawn", "strip", "interrupt",
			"immune", "shield_down", "evolve", "expire", "daemon_explosion", "enemy_phase", "turn_start", "combat_end", "status"]:
		check(GameAudio.event_cue({"t": t}) in GameAudio.CUES, t + " cue exists")
	for f in ["neutral", "ember", "tide", "bloom", "void", "chrome", "noise"]:
		check(GameAudio.ALIAS.get(f, f) in GameAudio.CUES, f + " crew cue exists")
	for cue in GameAudio.BUZZ.keys() + GameAudio.DUCKS.keys():
		check(cue in GameAudio.CUES, cue + " is a cue")
	eq(GameAudio.event_cue({"t": "damage", "amount": 6}), "hit")
	eq(GameAudio.event_cue({"t": "damage", "amount": GameAudio.HEAVY_HIT}), "hit_heavy")

func test_combat_audio_uses_actual_outcome() -> void:
	eq(GameAudio.event_cue({"t": "damage", "blocked": 4, "ward": 2}), "block")
	eq(GameAudio.event_cue({"t": "damage", "blocked": 4, "ward": 0}), "break")
	eq(GameAudio.event_cue({"t": "damage", "amount": 0}), "")
	eq(GameAudio.event_cue({"t": "combat_end", "won": false}), "defeat")
	eq(GameAudio.event_cue({"t": "combat_end", "won": true}), "victory")

func test_volume_settings_clamped_and_saved() -> void:
	var audio := GameAudio.new()
	audio.configure({"sfx_volume": 4, "sfx_muted": true})
	eq(audio.volume, 1.0)
	eq(audio.muted, true)
	var profile := Profile.new()
	profile.settings = {"sfx_volume": 0.4, "sfx_muted": true}
	var restored := Profile.from_dict(profile.to_dict())
	eq(restored.settings, profile.settings)
	audio.free()

func test_music_controls_are_independent() -> void:
	var music := GameMusic.new()
	music.configure({"sfx_muted": true, "music_volume": 0.2})
	eq(music.muted, false)
	eq(music.volume, 0.2)
	music.configure({"music_muted": true, "music_volume": -1})
	eq(music.muted, true)
	eq(music.volume, 0.0)
	music.free()

func test_additional_combat_cues() -> void:
	eq(GameAudio.event_cue({"t": "draw"}), "draw")
	eq(GameAudio.event_cue({"t": "status", "status": "burn"}), "virus")
	eq(GameAudio.event_cue({"t": "reshuffle"}), "shuffle")
	eq(GameAudio.event_cue({"t": "talisman"}), "implant")

func test_music_playlists_are_complete_and_distinct() -> void:
	var seen: Dictionary = {}
	for mood in GameMusic.PLAYLISTS:
		var tracks: Array = GameMusic.PLAYLISTS[mood]
		eq(tracks.size(), 3, mood + " variety")
		for track in tracks:
			check(not seen.has(track), "no duplicated compositions")
			seen[track] = true
			var stream := load("res://assets/music/%s.ogg" % track) as AudioStreamOggVorbis
			check(stream != null, track + " exports as audio")
			if stream != null:
				check(stream.get_length() >= 40.0, track + " complete phrase")


func test_sfx_and_music_have_their_own_buses() -> void:
	GameAudio.ensure_buses()
	GameAudio.ensure_buses()
	check(AudioServer.get_bus_index(GameAudio.BUS) > 0, "sfx bus")
	check(AudioServer.get_bus_effect(AudioServer.get_bus_index(GameMusic.BUS), 0) is AudioEffectLowPassFilter, "menus can muffle the music")
	eq(AudioServer.get_bus_effect_count(0), 1, "one limiter, however often it is called")


func test_vibration_can_be_switched_off() -> void:
	var audio := GameAudio.new()
	audio.configure({})
	eq(audio.haptics, true)
	audio.configure({"no_haptics": true})
	eq(audio.haptics, false)
	audio.free()
