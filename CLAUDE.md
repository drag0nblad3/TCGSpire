# TCG Spire — agent guide

Original Android card roguelike (Godot 4.4, GDScript) with a collectible-TCG meta.
Original design only: don't copy cards, names, characters or look from existing games.

## Commands (all print a few lines; prefer them over reading files)
- `scripts/test.sh [filter] [-v]` — headless tests + UI smoke boot. Green = one `OK:` line.
- `scripts/cards.sh [filter]` — every card as one line with generated rules text.
- `scripts/sim.sh [n=200] [deck=a,b] [enc=mites,golem]` — bot plays seeded fights, one line per encounter.
- `scripts/sim.sh mode=run [n=100] [heat] [job=ember|all] [profile=new|experienced|veteran|max] [acts=1]` — bot plays whole runs: win %, avg floor,
  top killers; `acts=1` adds per-act death share and turns per normal/elite/boss fight. `profile=experienced`/`veteran` = save after 10/39 bot runs with likely spending, `max` = everything owned/bought (`meta/profile_bot.gd`). Default heat per profile: new 0, experienced 1, veteran 3, max 6. `SAVE_OUT=f.json` writes the built profile, `SAVE_IN=f.json` plays from it instead: compare two builds from the same save (any card or bot change otherwise changes the experienced/veteran save itself).
- `scripts/card_sim.sh [n=60] [profile=new] [heat] [cards=a,b] [jobs=4] [out=/tmp/card_sim]` — per-card balance: 2 copies of each pack card
  forced into the starter picks on its crew's job, scored by floor reached vs seed-paired baseline runs (`rel` = vs crew median), plus
  bot picks/offers and plays/damage/Firewall per play; writes `report.tsv` in `out`. ~10 min for every card at n=80 on 4 cores. Low plays/run = bot blind spot.
- `tools/diag_crew.gd` (`godot --headless --path . -s res://tools/diag_crew.gd -- job=chrome n=200 profile=veteran`, `SAVE_IN` works): per act/kind fight stats (HP in/lost, turns, damage per turn), card picks per crew, the deck at each act boss. `boss3=<encounter>` swaps every act-3 Core for that one (probe one boss against each crew's deck); `focus=<encounter>` splits damage to you by enemy move for that fight (and counts twin crashes).
- `scripts/sim_matrix.sh` — the standard balance check Tyler wants: 150 runs per cell, new heat 0-1, experienced 1-3, veteran 2-5, max 4-6.
- `scripts/shot.sh screen=<name|all> out=/tmp/x.png [plays=2] [undo=1] [end_turn=1] [inspect_enemy=1] [log=1] [theme=archive] [hand=id,id] [pick=1] [touch=i [slide=j]]` — real render to PNG (xvfb). `hand=` sets the combat hand (picker: taps those programs in); `pick=1` opens the Dump/recover pick overlay, `log=1` the combat log; `touch=i [slide=j]` holds a finger on hand card i (then drags onto j) to show the touch highlight.
  Screens: hub hub_heat map combat reward rest shop event collection picker pack pack_open pack_shelf pack_premium pack_crew weekly weekly_map login signal_result ice deep end boss inspect rules jobs rig perk tinker crew firmware recompile menu settings resume tutorial coach foil lethal win runs. `act=2` sets the layer (arena), `moment=N [card_idx=i] [aim=1] [moment_end=1]` shoots N frames into a play or the enemy turn (add `--fixed-fps 60` for exact frames). Uses a throwaway profile.
- `python tools/compose_sfx.py [cue]` / `python tools/compose_soundtrack.py [track]` — rebuild the synthesised sound effects (`assets/sfx`) and music (`assets/music`); NumPy + FFmpeg.
- `scripts/browser.sh [out_dir]` — builds the Data Deck page (`tools/browser/`: every card, enemy and implant, filters, search, editor) into one HTML file and checks
  `describe.js` (JS port of the rules-text generators) word for word against the game; port any new op/text there too or the build fails.
  Tyler's copy is the artifact https://claude.ai/artifact/Szni5dGmh4qAiFM93UoNBG: republish it from the build after data changes (Artifact tool, that `url`).
  His saved edits live in its db collection `edits` (doc `card__<id>`/`enemy__<id>`/`implant__<id>`, `data` = the full entry as a JSON string, `file`, `note`, `isNew`).
  To apply: read them with ArtifactData, write `{"edits": [...]}` with `data` parsed, run `node tools/browser/apply.js edits.json`, then `scripts/test.sh data`, open a PR,
  and set each doc's `status` to "in PR #n"; delete the docs once merged and the page is republished.
- Godot binary: `godot` on PATH, or set `GODOT=/path/to/godot`. Cloud sessions: download
  `Godot_v4.4.1-stable_linux.x86_64.zip` from the godotengine GitHub releases.

## Layout
- `core/` pure rules, no Nodes: `combat.gd` (turn flow, piles, events log), `effects.gd`
  (op vocabulary shared by cards AND enemy moves), `statuses.gd`, `card_db.gd` (loads data),
  `game_rng.gd` (seeded, `fork(stream)`), `bot.gd` (state-aware greedy autoplayer for sims),
  `talismans.gd` (passive items: trigger hooks fired by Combat, effects use Effects ops),
  `card_mods.gd` (one mod per CardInstance: cost/keyword/effect changes, restrictions).
- `meta/` between-run state: `profile.gd` (versioned save, `_migrate`), `collection.gd`
  (counts, dust, craft/disenchant), `packs.gd` (pack kinds: "normal", "premium" (Zero-day cache), "crew:<faction>" for all 7 crews;
  `balance.pack_types` overrides `balance.pack` per type; `Profile.packs` counts by kind, `Profile.pack_pity` keeps mercy timers per kind;
  each Core breached pays a crew pack of the client crew (`RunState.client_crew`, Street when freelance), a finished job pays premium, everything else is normal; `ui/pack_art.gd` draws each kind), `run_state.gd` (deck/HP/gold/talismans/heat,
  rest, shop, events; `to_dict`/`from_dict`), `run_save.gd` (run in progress, saved at every run screen change by
  `main._save_run`, resumed from the hub; a fight resumes at the start of the turn it was closed on: `Combat.actions`/`checkpoint`/`replay`), `run_map.gd` (seeded branching map; short `walls` = segments in map space that cut every link they cross,
  a stranded node gets an unwalled diagonal; walls are centred on the 1-2 links they cut; nodes sealed off become "vault" (elite guard, then rare implant + creds); jumps are an earned
  ability, perk mod `jumps` = charges per act: diagonal up one floor through walls, you play the landing node, `RunState.jump_moves`), `run_outcomes.gd` (run-level ops for
  events/pickups), `run_bot.gd` (plays whole runs for sims), `profile_bot.gd` (builds experienced/veteran/maxed saves for sims). Progression: XP levels, card mastery, heat.
  `jobs.gd`: every run is a job for one client faction (data/factions.json, 6 crews in 3 rival pairs) run
  against targets (the rival, plus heat mod "extra_targets"): >= half the cards picked (rounded up, not of the slots) are the client's (joint ops count, Street doesn't; `Jobs.check` for the picker, `Jobs.fit` trims any start), targets banned
  from picks and offers, targets' enemies (`data/enemies/factions.json`, encounters with "faction") fill
  ~60% of fights/elites (50% with a single target; maps place the least-used encounter) and 75% of bosses (36 crew Cores: 2 per crew per act), pays the client's rep.
  Heat 6 "double_cross": the client joins the targets for the last act and its Core is the final boss. Firmware tier 2 bakes a mod
  into a card (`Profile.bake_firmware_mod`). `perks.gd`: scope "run" = subroutines (picked after
  elites/act boss), scope "rig" = permanent ranks bought with the perk's faction rep. Firmware
  (`Profile.flash_firmware`) permanently upgrades a card id: rep for faction cards, dust for Street/starter.
- `ui/` presentation only, built in code (no .tscn besides main). `main.gd` is the screen flow (Android back = `Main.go_back`: closes the top overlay, overlays may define `back()`; frame cap in `_apply_power`); `pack_screen.gd` opens caches, `combat_playback.gd` replays combat events;
  `combat_fx.gd` draws sparks/shards/slashes in one pass, `shaders/arena.gdshader` is the place behind the enemies (by layer, lit in the crew's colour), `scene_art.gd` the illustrated panels on quiet screens,
  `game_audio.gd`/`game_music.gd` sound (buses, ducking, vibration).
  `ui_kit.gd` has label/button/flow/scroll/toast helpers. Reads `combat.events` to animate.
  Card illustrations use `assets/cards/field_service.webp` via `ui/card_art.gd` and `data/card_art.json`. Other art uses `sigil.gd` (procedural glyphs), `intent_icon.gd`, `palette.gd` (UI colors), and `shaders/`.
- Setting: cyberpunk hacking sim ("Neon Undercity"). Player = Ghost, cards = programs, energy = RAM,
  Ward = Firewall, units = daemons, talismans = implants, map = the Stack. Ids in JSON/code keep the old
  generic names (burn, ward, exhaust...) so saves and tests stay stable; player-facing names live in
  `core/lexicon.gd` (statuses, keywords, card types, factions) and `Palette.DEFAULT_WORDS`. New content:
  name it in-world, write text with Lexicon terms.
- Skins: `ui/themes.gd` (colors, fonts, frame "plain"/"circuit", backdrop style 0-4). Default "glassnet"
  (shattered holo-glass + neon cracks). Read via `Palette.*`; never hardcode colors. Saved in `Profile.settings.theme`.
- Input: custom controls use `Tap` (`ui/tap.gd`) for tap vs drag vs long-press. Never handle
  InputEventScreenTouch too (Android emulates mouse from touch: double events = select/deselect bug).
  Long-press a card = `CardInspector`; rules text lives in `Rules` (generated from Statuses.DEFS,
  CardDef.KEYWORD_DESC, Intents.DESC) so new content documents itself.
- Systems reference: `docs/systems.md` has the detail for daemons, card pool and joint ops, records/daily/weekly/login,
  the abilities wave (X cost, Dump, recover, Evolve), Interrupt, Deep Stack, ICE database, boss rules, offer nudge, upgraded
  offers, combat log/animation, fight resume, events, encounters and Cores. Read the section for the system you touch.
- `data/` all content as JSON: `cards/<faction>.json` (one card per line), `enemies/`,
  `encounters.json` (kind normal/elite/boss, tier), `talismans.json`, `events.json`,
  `balance.json` (every tuning number: map weights, prices, heat levels, XP, mastery).
- `tests/test_*.gd` extend `TestCase`; methods named `test_*` run automatically.

## Rules of thumb
- Content change (new card/enemy/number) = edit JSON only, then `scripts/test.sh data` and `scripts/sim.sh`.
- New mechanic = add op to `Effects.OPS` + `resolve()` + `describe()` (+ status in `Statuses.DEFS`),
  then a test in `tests/test_effects.gd`. Unknown ops/params/statuses fail `test_data`.
- Keep `core/` free of Node/scene code so it stays testable headless and deterministic.
  All randomness goes through `GameRng`; events hold ids/numbers only.
- New talisman/event/mod/perk = JSON only (`mods.json`, `perks.json`; perk mod keys in `Perks.MODS`). Talisman triggers: combat_start, turn_start, turn_end,
  card_played (filters card_type, keyword, every), kill, daemon_closed, loop, reshuffle, hp_lost (each time your HP drops, any source; rules it fires can't retrigger it: Backlash, Scar Tissue). Implants can also carry `mods` (perk mod keys in `Talismans.MOD_KEYS`,
  incl. `jumps`, `run_scrap`, `bonus_packs`), `flags` (always-on `DaemonRules.FLAGS`, `flags_while_daemon`), `daemon` {hp, hp_mult}, `run` triggers
  (jump, vault -> run outcomes) and a `faction` (never rolls when that crew is a target). Event outcomes use `RunOutcomes.OPS`.
- Balance check after content changes: `scripts/sim.sh mode=run n=400 job=all` (~20 s). Bot baseline (150 runs per cell)
  on jobs (3 acts): new 95% clear act 1 / 21% win at heat 0, 75% / 4% at heat 1; experienced 37% win at heat 1, 16% at heat 2, 2% at heat 3; veteran 86% at heat 2, 40% at heat 3,
  12% at heat 4, 4% at heat 5; max 93% at heat 4, 73% at heat 5, 43% at heat 6 (Tyler is fine with lower rates since Act 3). Heat `enemy_hp_pct`/`enemy_dmg_pct` compound per level (`RunState.heat_mult`), the main lever; `balance.heat_act_share` is the share (exponent) of that each act takes, so layer 1 isn't a wall at high heat. `balance.enemy_dmg_mult` (0.85) scales all enemy damage on top. The first 2 floors of each act are eased (`balance.act_start_ease`: -20% enemy HP, -10% damage, multiplied on top of act/heat/perk mults; `RunState.act_start_mult`).
  Runs pay `packs_per_boss`. Heat rewards (`balance.heat_rewards`): rep/XP/clause rep +`pay_pct` per level (`Profile.heat_pay_mult`), `scrap_per_core` x heat per Core breached, and `first_clear_premium[heat]` Zero-day caches once, on the win that unlocks the next Heat (never weekly). Humans should do much
  better. Watch the killers list. `core/bot.gd` values (card, target) pairs from live state (no search/copies);
  `meta/run_bot.gd` uses static `card_value` for picks/upgrades/shop and scores event outcomes. Keep both cheap.
- Save format change: bump `Profile.SAVE_VERSION` and add a step in `_migrate()`.
- Packs are earned by play only. Rarity should add complexity, not raw power.
- Implant rarity is complexity too: common = flat always-on bonus, uncommon = a condition or counter, rare = changes a rule, boss = strong or unique. Implants never carry a penalty (no lost HP/slots/hand, no curses; `test_implants_have_no_penalties`). Keep power close across rarities and avoid two implants that differ only in size.
- GDScript gotcha: `var x := untyped_value` fails to parse; write `var x: Type = ...`.

## Android builds (only when Tyler asks for one)
- `scripts/build_apk.sh` -> `build/tcgspire.apk` (debug, arm64). Needs Godot 4.4.1 export templates
  in `~/.local/share/godot/export_templates/4.4.1.stable/`, a JDK and an Android SDK with build-tools.
- GitHub: Actions tab -> "android-apk" -> Run workflow (manual only, never on push; optional `ref` input picks the commit). It publishes the APK
  as a prerelease (tag `build-<run>-<sha>`) with a direct download link, and also keeps it as the run artifact.
- Signing: `signing/debug.keystore` (pass "android") is committed on purpose so every APK has the same signature
  and installs over the last one. Never regenerate it, or phones must uninstall (losing the save).
- Game icon: `node tools/icon/make_icon.js` redraws `icon.png` and the Android adaptive layers in `assets/icon/` (foreground/background/monochrome,
  432px, art kept inside the 66dp safe circle). `pick=<design>` swaps design, `out=/tmp/x` renders every design for review.
- `export_presets.cfg` includes `data/**/*.json` (data files aren't resources); keep that filter.
- Cloud sessions can't reach dl.google.com, so there's no real SDK there. A stand-in apksigner can be
  built from `com.android.tools.build:apksig` on Maven Central (v2 signing only, Android 7+).
