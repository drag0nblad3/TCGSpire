"""Renders every sound effect the game plays to assets/sfx/<cue>.ogg.
Run from the repository root: python tools/compose_sfx.py [cue ...]   (NumPy and FFmpeg)

Everything is synthesised here: no samples, no recordings. Each cue is a few layers (a transient
you feel, a body that says what happened, a tail that puts it in the room), then a short stereo
reverb. Loudness is set per cue (LEVEL, dB RMS over its loudest 50 ms) so UI ticks sit under hits.
"""
from pathlib import Path
import subprocess, sys, tempfile, wave
import numpy as np

SR = 44100
OUT = Path("assets/sfx")
TAU = 2 * np.pi


def rng_for(name):
    return np.random.default_rng(sum(ord(c) * (i + 7) for i, c in enumerate(name)))


def tt(d):
    return np.arange(int(d * SR)) / SR


def sweep(d, f0, f1, curve=1.0):
    """Phase of a pitch glide f0 -> f1 (exponential; curve > 1 drops faster at the start)."""
    u = np.linspace(0, 1, int(d * SR)) ** (1 / curve)
    return TAU * np.cumsum(f0 * (f1 / f0) ** u) / SR


def env(d, attack=0.002, decay=5.0, hold=0.0):
    t = tt(d)
    e = np.where(t < attack, t / max(attack, 1e-6), np.exp(-decay * np.maximum(t - attack - hold, 0) / d))
    fade = min(len(t), int(0.012 * SR))
    e[-fade:] *= np.linspace(1, 0, fade)
    return e


def band(x, lo, hi, soft=0.35):
    """FFT band-pass with soft log-frequency edges."""
    f = np.fft.rfftfreq(len(x), 1 / SR) + 1e-3
    g = 1 / (1 + (lo / f) ** (2 / soft)) / (1 + (f / hi) ** (2 / soft))
    return np.fft.irfft(np.fft.rfft(x) * g, len(x))


def noise(r, d, lo=200, hi=9000):
    x = band(r.standard_normal(int(d * SR)), lo, hi)
    return x / (np.abs(x).max() + 1e-9)


def noise_sweep(r, d, a, b, width=1.6, steps=14):
    """Noise whose band glides from centre a to b (whooshes)."""
    n = int(d * SR); out = np.zeros(n); src = r.standard_normal(n)
    pos = np.linspace(0, steps - 1, n)
    for i in range(steps):
        c = a * (b / a) ** (i / (steps - 1))
        out += band(src, c / width, c * width) * np.clip(1 - np.abs(pos - i), 0, 1)
    return out / (np.abs(out).max() + 1e-9)


def tone(d, f0, f1=None, curve=1.0, fm=0.0, ratio=2.0, fm_decay=6.0):
    p = sweep(d, f0, f1 or f0, curve)
    return np.sin(p + fm * np.exp(-fm_decay * tt(d) / d) * np.sin(p * ratio))


def saw(d, f0, f1=None, curve=1.0, partials=14):
    p = sweep(d, f0, f1 or f0, curve); top = max(f0, f1 or f0)
    return sum(np.sin(p * k) / k for k in range(1, partials + 1) if k * top < SR * 0.45) * 0.6


def bell(d, f, bright=1.0, decay=6.0):
    """Glassy struck tone: slightly stretched partials, the high ones die first."""
    return sum(a * tone(d, f * m) * env(d, 0.001, decay * (1 + i * 0.55))
               for i, (m, a) in enumerate([(1, 1), (2.01, 0.45 * bright), (3.03, 0.28 * bright), (5.4, 0.16 * bright), (8.2, 0.08 * bright)]))


def crush(x, hold=8, bits=5):
    """Digital grit: sample-and-hold plus coarse levels."""
    y = np.repeat(x[::hold], hold)[:len(x)]
    q = 2 ** bits
    return np.round(y * q) / q


def mix(*layers):
    """layers: (start seconds, signal, gain[, pan -1..1]) -> stereo."""
    n = max(int(l[0] * SR) + len(l[1]) for l in layers)
    out = np.zeros((n, 2))
    for l in layers:
        at = int(l[0] * SR); pan = l[3] if len(l) > 3 else 0.0; a = (pan + 1) * np.pi / 4
        out[at:at + len(l[1]), 0] += l[1] * l[2] * np.cos(a) * 1.414
        out[at:at + len(l[1]), 1] += l[1] * l[2] * np.sin(a) * 1.414
    return out


def room(x, r, size=0.35, wet=0.16, lo=250, hi=6500):
    """Short stereo reverb: decaying filtered noise, decorrelated per side."""
    n = int(size * SR); t = np.arange(n) / SR
    out = np.zeros((len(x) + n, 2)); out[:len(x)] = x
    for ch in range(2):
        ir = band(r.standard_normal(n), lo, hi) * np.exp(-6.5 * t / size) * np.minimum(t / 0.006, 1)
        ir /= np.sqrt((ir ** 2).sum())
        m = len(x) + n
        out[:, ch] += np.fft.irfft(np.fft.rfft(x.mean(1) * 0.6 + x[:, ch] * 0.4, m) * np.fft.rfft(ir, m), m) * wet
    return out


def midi(n):
    return 440.0 * 2 ** ((n - 69) / 12)


# --- cues ----------------------------------------------------------------------------------
def click(r, d=0.012, lo=1500, hi=9000):
    return noise(r, d, lo, hi) * env(d, 0.0005, 7)


def thump(d, f0, f1, curve=3.0):
    return tone(d, f0, f1, curve) * env(d, 0.001, 5)


def C_tap(r): return mix((0, click(r), .5), (0, tone(.05, 1250, 900) * env(.05, .001, 7), .5), (0, thump(.05, 260, 140), .5)), .12, .06
def C_select(r): return mix((0, click(r), .4), (0, bell(.16, midi(81), .6, 8), .5), (.035, bell(.18, midi(88), .6, 8), .45)), .2, .12
def C_error(r): return mix((0, saw(.09, 155, 150) * env(.09, .002, 3), .6), (.085, saw(.14, 116, 110) * env(.14, .002, 4), .7), (0, click(r), .3)), .15, .08
def C_draw(r): return mix((0, noise_sweep(r, .1, 1800, 5200) * env(.1, .02, 4), .6), (.055, click(r, .015, 900, 6000), .6), (.055, thump(.05, 210, 120), .35)), .12, .06
def C_shuffle(r):
    return mix(*[(i * .034 + r.uniform(0, .008), noise(r, .04, 1100, 6500) * env(.04, .002, 5), .45 + .3 * np.sin(i / 8 * np.pi), r.uniform(-.6, .6)) for i in range(9)],
               (.3, thump(.08, 190, 90), .6)), .2, .1
def C_travel(r): return mix((0, noise_sweep(r, .5, 300, 3600) * np.sin(np.linspace(0, np.pi, int(.5 * SR))) ** 1.5, .7), (0, tone(.45, 110, 440, fm=1.5) * env(.45, .12, 4), .35), (.36, bell(.4, midi(74), .8), .4)), .6, .25
def C_purchase(r): return mix((0, click(r, .02, 2500, 11000), .6), (.0, bell(.3, midi(86), 1.2, 7), .5, -.3), (.07, bell(.4, midi(93), 1.2, 7), .5, .3), (.0, thump(.07, 180, 90), .5)), .35, .16
def C_upgrade(r):
    notes = [62, 69, 74, 78, 81]
    return mix(*[(i * .065, bell(.55, midi(n + 12), 1, 6), .38, -.5 + i * .25) for i, n in enumerate(notes)], (0, noise_sweep(r, .42, 500, 7000) * env(.42, .3, 3), .22), (.3, saw(.4, midi(50)) * env(.4, .03, 5), .22)), .7, .25
def C_delete(r): return mix((0, crush(saw(.26, 900, 70, 1.4), 14, 4) * env(.26, .002, 3), .5), (0, noise_sweep(r, .28, 5000, 300) * env(.28, .002, 3), .5), (.2, thump(.12, 120, 45), .6)), .3, .14
def C_reward(r): return mix(*[(i * .08, bell(.7, midi(n), 1, 5), .42, (-1) ** i * .35) for i, n in enumerate([74, 78, 81, 86])], (0, saw(.7, midi(50)) * env(.7, .08, 5), .16)), .8, .28
def C_boss(r):
    d = 1.7
    brass = band(saw(d, 55, 52) + saw(d, 55.4, 52.3) + .7 * saw(d, 82.4, 78), 40, 1500) * env(d, .05, 3, .35)
    return mix((0, thump(.7, 95, 28), 1.3), (0, noise(r, .5, 60, 900) * env(.5, .002, 6), .6), (.02, brass, .75), (.02, tone(d, 220, 207, fm=3, ratio=1.41) * env(d, .2, 4), .12, .3), (.55, thump(.6, 80, 26), .9)), 1.3, .3
def C_virus(r):
    bub = [(r.uniform(0, .24), tone(.06, f := r.uniform(300, 900), f * 1.7) * env(.06, .004, 5), .32, r.uniform(-.6, .6)) for _ in range(9)]
    return mix(*bub, (0, noise(r, .34, 2500, 9000) * env(.34, .02, 4), .28), (0, crush(tone(.3, 150, 90, fm=3), 20, 4) * env(.3, .01, 4), .3)), .25, .14
def C_energy(r): return mix((0, tone(.3, 300, 1200, .8, 1.2, 1.0) * env(.3, .03, 4), .42), (.02, bell(.35, midi(83), .9), .35), (0, noise_sweep(r, .2, 1500, 7000) * env(.2, .1, 4), .18)), .35, .18
def C_implant(r): return mix((0, click(r, .015), .4), (0, tone(.24, 660, 640, fm=3.5, ratio=3.51) * env(.24, .001, 6), .45), (.05, tone(.28, 990, 985, fm=2, ratio=2.76) * env(.28, .001, 6), .32, .3)), .35, .18
def C_loop(r): return mix(*[(i * .055, tone(.16, midi(69 + n), fm=1.4) * env(.16, .003, 6), .4, -.5 + i * .33) for i, n in enumerate([0, 5, 10, 15])]), .35, .2
def C_hit(r): return mix((0, thump(.2, 210, 48), 1.2), (0, noise(r, .11, 350, 4800) * env(.11, .0008, 6), .8), (0, crush(saw(.09, 320, 90), 9, 4) * env(.09, .001, 5), .3)), .22, .1
def C_hit_heavy(r): return mix((0, thump(.42, 170, 32), 1.5), (0, noise(r, .24, 150, 5200) * env(.24, .0008, 6), .95), (.012, crush(saw(.2, 240, 50), 12, 4) * env(.2, .001, 5), .4), (.05, noise_sweep(r, .35, 2600, 220) * env(.35, .01, 5), .35)), .5, .18
def C_block(r): return mix((0, tone(.3, 1120, 1100, fm=2.2, ratio=1.51) * env(.3, .0008, 8), .42), (0, tone(.24, 1730, fm=1.1, ratio=2.33) * env(.24, .0008, 9), .22, .3), (0, thump(.09, 240, 120), .7), (0, click(r), .5)), .3, .16
def C_break(r):
    sh = [(.02 + r.exponential(.07), bell(.2, r.uniform(2200, 5600), .7, 9), r.uniform(.08, .22), r.uniform(-.9, .9)) for _ in range(16)]
    return mix(*sh, (0, noise(r, .2, 1800, 12000) * env(.2, .0006, 6), .7), (0, thump(.16, 260, 60), .9)), .45, .2
def C_ward(r): return mix((0, noise_sweep(r, .22, 700, 4200) * env(.22, .1, 5), .3), (.04, tone(.4, midi(62), midi(69), .6, 1, 1) * env(.4, .03, 5), .4), (.1, tone(.42, midi(74), fm=1.2, ratio=1.5) * env(.42, .004, 6), .35), (.1, thump(.08, 200, 110), .5)), .4, .2
def C_heal(r): return mix(*[(i * .07, tone(.5, midi(n), fm=.5, ratio=1) * env(.5, .02, 5), .32, (-1) ** i * .4) for i, n in enumerate([69, 74, 78, 81])], (0, noise(r, .4, 5000, 12000) * env(.4, .15, 4), .06)), .7, .28
def C_glitch(r):
    segs = [(i * .028, crush(tone(.03, r.choice([180, 420, 760, 1300, 2100]) * r.uniform(.9, 1.1), fm=2), int(r.integers(4, 24)), 4) * env(.03, .001, 1), .5, r.uniform(-.8, .8)) for i in range(7)]
    return mix(*segs, (0, noise(r, .08, 1500, 8000) * env(.08, .001, 5), .3)), .2, .12
def C_summon(r): return mix((0, saw(.45, 70, 220, .7) * env(.45, .15, 4), .4), (0, noise_sweep(r, .4, 250, 3500) * env(.4, .28, 4), .4), (.3, thump(.24, 160, 50), 1.0), (.3, tone(.35, midi(57), fm=2.5, ratio=1.5) * env(.35, .002, 5), .35)), .5, .2
def C_death(r):
    d = .7
    return mix((0, thump(.35, 150, 30), 1.1), (0, crush(saw(d, 520, 32, 1.6), 16, 4) * env(d, .002, 4), .45), (0, noise_sweep(r, d, 6500, 180) * env(d, .002, 4), .6), *[(r.uniform(.05, .5), click(r, .02, 1500, 9000), .3, r.uniform(-.9, .9)) for _ in range(12)]), .6, .22
def C_explode(r): return mix((0, thump(.6, 120, 24), 1.5), (0, noise(r, .55, 40, 2600) * env(.55, .001, 5), 1.0), (0, noise(r, .12, 1500, 9000) * env(.12, .0006, 6), .6)), .7, .22
def C_turn(r): return mix((0, tone(.4, midi(62), fm=.8, ratio=1) * env(.4, .006, 6), .5), (.09, tone(.5, midi(69), fm=.8, ratio=1) * env(.5, .006, 6), .5), (0, noise_sweep(r, .25, 900, 3500) * env(.25, .12, 5), .16)), .5, .22
def C_enemy_turn(r): return mix((0, band(saw(.6, 73.4, 69.3) + saw(.6, 73.9, 69.0), 40, 1100) * env(.6, .02, 4), .6), (0, thump(.3, 90, 38), .9), (.02, tone(.4, 311, 293, fm=2, ratio=1.41) * env(.4, .01, 6), .12)), .5, .2
def C_lethal(r): return mix(*[(at, tone(.13, f, fm=1.8, ratio=2) * env(.13, .003, 2), .5) for at, f in [(0, 740), (.16, 554), (.36, 740), (.52, 554)]], (0, thump(.2, 70, 40), .9), (.36, thump(.2, 70, 40), .9)), .3, .14
def C_pack(r): return mix((0, noise_sweep(r, .55, 400, 7500) * env(.55, .42, 5), .5), (0, saw(.55, 82, 330, .7) * env(.55, .4, 4), .3), (.5, noise(r, .25, 700, 11000) * env(.25, .0008, 6), .8), (.5, thump(.4, 150, 38), 1.1), (.52, bell(.8, midi(81), 1.1, 5), .35)), .8, .24
def _reveal(notes, d, gain, sub=0):
    return lambda r: (mix(*[(i * .06, bell(d, midi(n), 1.1, 5), gain, (-1) ** i * min(.2 + i * .1, .7)) for i, n in enumerate(notes)], (0, noise(r, .05, 1500, 8000) * env(.05, .001, 6), .3), *([(0, thump(.5, 110, 36), sub), (0, saw(d, midi(notes[0] - 24)) * env(d, .05, 4), .16)] if sub else [])), .4 + d * .5, .2 + sub * .1)
C_common = _reveal([74], .25, .5)
C_uncommon = _reveal([74, 81], .4, .5)
C_rare = _reveal([74, 78, 81, 86], .8, .42, .7)
C_mythic = _reveal([62, 69, 74, 78, 81, 86, 90, 93], 1.2, .36, 1.0)
def C_victory(r):
    ch = [(0, [62, 66, 69]), (.2, [64, 67, 71]), (.4, [66, 69, 74, 78, 81])]
    ls = [(at, (saw(.35 if at < .4 else 1.3, midi(n)) + saw(.35 if at < .4 else 1.3, midi(n) * 1.004)) * env(.35 if at < .4 else 1.3, .008, 4), .13, (i - 2) * .3) for at, ns in ch for i, n in enumerate(ns)]
    return mix(*ls, (.4, thump(.5, 110, 36), 1.0), *[(.45 + i * .07, bell(.8, midi(n), 1, 5), .2, (-1) ** i * .5) for i, n in enumerate([86, 90, 93, 98])]), 1.1, .28
def C_defeat(r):
    d = 1.6
    return mix((0, saw(d, midi(57), midi(45), 1.0) * env(d, .02, 3), .3, -.3), (0, saw(d, midi(53) , midi(41), 1.0) * env(d, .02, 3), .3, .3), (0, thump(.7, 90, 26), 1.1), (.35, tone(1.2, 988) * env(1.2, .005, 1.2), .13), (0, noise_sweep(r, d, 2500, 90) * env(d, .01, 3), .3)), 1.2, .28
# One signature per crew, played as its program runs.
def C_street(r): return mix((0, noise(r, .07, 700, 5000) * env(.07, .001, 5), .6), (0, thump(.1, 280, 110), .8), (.03, click(r), .4)), .18, .1
def C_ember(r): return mix((0, noise_sweep(r, .4, 500, 2600) * env(.4, .05, 4), .7), (0, thump(.25, 130, 50), .8), *[(r.uniform(.03, .33), click(r, .008, 2500, 10000), .35, r.uniform(-.7, .7)) for _ in range(12)]), .3, .14
def C_tide(r): return mix((0, noise_sweep(r, .45, 500, 1900, 1.4) * env(.45, .16, 5), .5), *[(i * .06, tone(.12, f, f * 1.5) * env(.12, .008, 5), .35, -.4 + i * .25) for i, f in enumerate([420, 560, 500, 720])]), .5, .24
def C_bloom(r): return mix((0, tone(.32, 140, 260, .7, 2.5, .5) * env(.32, .04, 5), .55), (0, noise(r, .25, 400, 2400) * env(.25, .05, 5), .35), *[(.05 + i * .05, bell(.2, midi(n), .4, 8), .22) for i, n in enumerate([74, 77, 81])]), .35, .18
def C_void(r):
    x = tone(.42, 520, 58, 1.2, 2.5, .5) * env(.42, .004, 4)
    return mix((0, x, .6), (0, x[::-1] * np.linspace(1, 0, len(x)), .25, .5), (0, noise_sweep(r, .4, 3000, 200) * env(.4, .003, 4), .25)), .7, .3
def C_chrome(r): return mix((0, tone(.35, 830, fm=3, ratio=2.76) * env(.35, .0008, 7), .42), (0, click(r, .02, 1200, 9000), .6), (0, thump(.1, 220, 80), .8), (.07, tone(.3, 1240, fm=2, ratio=2.76) * env(.3, .0008, 8), .25, .4)), .3, .16
def C_noise(r): return mix((0, crush(noise(r, .26, 500, 9000), 7, 3) * env(.26, .002, 4), .5), (0, tone(.24, 1500, 260, fm=4, ratio=.37) * env(.24, .002, 4), .4, -.3), (.1, crush(tone(.14, 330, 700, fm=2), 11, 4) * env(.14, .002, 4), .35, .4)), .2, .12

# Loudest 50 ms, dB RMS. Quiet = often heard or UI; loud = rare or a big moment.
LEVEL = {"tap": -27, "select": -25, "error": -23, "draw": -28, "shuffle": -25, "travel": -21, "purchase": -21, "upgrade": -20,
         "delete": -21, "reward": -20, "boss": -14, "virus": -22, "energy": -23, "implant": -24, "loop": -23, "hit": -18,
         "hit_heavy": -14, "block": -21, "break": -18, "ward": -22, "heal": -22, "glitch": -23, "summon": -19, "death": -17,
         "explode": -15, "turn": -23, "enemy_turn": -21, "lethal": -20, "pack": -17, "common": -23, "uncommon": -21, "rare": -19,
         "mythic": -17, "victory": -16, "defeat": -17, "street": -22, "ember": -20, "tide": -21, "bloom": -21, "void": -20,
         "chrome": -21, "noise": -21}


def loudest(x, win=0.05):
    n = int(win * SR); p = np.cumsum(np.concatenate([[0], (x ** 2).mean(1)]))
    return np.sqrt((p[n:] - p[:-n]).max() / n) if len(x) > n else np.sqrt((x ** 2).mean())


def render(cue):
    r = rng_for(cue)
    dry, size, wet = globals()["C_" + cue](r)
    x = room(dry, r, size, wet)
    x = np.stack([band(x[:, c], 28, 15000) for c in range(2)], 1)
    x *= 10 ** (LEVEL[cue] / 20) / loudest(x)
    x = np.where(np.abs(x) > .5, np.sign(x) * (.5 + .42 * np.tanh((np.abs(x) - .5) / .42)), x)  # soft knee on peaks
    quiet = np.flatnonzero(np.abs(x).max(1) > 10 ** (-66 / 20))
    x = x[:min(len(x), quiet[-1] + 1)]
    n = min(len(x), int(.02 * SR)); x[-n:] *= np.linspace(1, 0, n)[:, None]
    x[:24] *= np.linspace(0, 1, 24)[:, None]
    assert np.isfinite(x).all() and np.abs(x).max() < .95 and x[0].max() == 0, cue
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(suffix=".wav") as f:
        with wave.open(f.name, "wb") as w:
            w.setparams((2, 2, SR, 0, "NONE", "")); w.writeframes((x * 32767).astype("<i2").tobytes())
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", f.name, "-c:a", "libvorbis", "-q:a", "3", "-map_metadata", "-1", str(OUT / f"{cue}.ogg")], check=True)
    return len(x) / SR, 20 * np.log10(np.abs(x).max())


if __name__ == "__main__":
    for cue in sys.argv[1:] or LEVEL:
        d, peak = render(cue)
        print(f"{cue:11s} {d:5.2f}s  peak {peak:6.1f} dB")
