# TCGSpire soundtrack

Twelve original 24-bar stereo loops (42-74 s), three per mood. Everything is synthesised by
`tools/compose_soundtrack.py`: no recordings, samples or gameplay RNG.

| Mood | Tracks (BPM) |
| --- | --- |
| Menu | Neon Undercity (88) / After Hours (78) / Glass Skyline (92) |
| Exploration | The Stack (100) / Rain on the Relay (96) / Carrier Drift (108) |
| Combat | Intrusion (116) / Voltage Runner (126) / Ghost Protocol (112) |
| Boss | Core Breach (128) / Lockdown (138) / Blackout Engine (104) |

Rebuild all or some: `python tools/compose_soundtrack.py [track ...]` (NumPy and FFmpeg). A track is one
entry in `TRACKS`: key, scale, chord loop, motif, groove, loudness. The tool fails if a track clips, misses
its loudness target or clicks at the loop point.

Playback (`ui/game_music.gd`): 1.2 s crossfades, next track in the mood after two loops, steps back under
big sounds (`GameAudio.DUCKS`), muffled behind the pause menu and settings (group `muffles_music`), paused
in the background.

Sound effects live in `assets/sfx`, built the same way by `python tools/compose_sfx.py [cue ...]`.
