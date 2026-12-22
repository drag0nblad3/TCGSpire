"""Renders the whole soundtrack to assets/music/*.ogg: twelve 24-bar stereo loops.
Run from the repository root: python tools/compose_soundtrack.py [track ...]   (NumPy and FFmpeg)

All instruments are synthesised here (no samples or recordings). A track is a key, a chord loop,
a motif and a groove; `render` arranges them in three 8-bar sections (A, A with more parts, then a
breakdown that builds back into the top). Everything is written into a circular buffer and the
reverb is a circular convolution, so every tail wraps and the loop point is seamless.
"""
from pathlib import Path
import subprocess, sys, tempfile, wave
import numpy as np

SR = 44100
OUT = Path("assets/music")
TAU = 2 * np.pi
BARS = 24
MINOR = [0, 2, 3, 5, 7, 8, 10]
DORIAN = [0, 2, 3, 5, 7, 9, 10]
PHRYG = [0, 1, 3, 5, 7, 8, 10]

# title, bpm, tonic (MIDI), scale, chords (scale degree per bar, one 4-bar loop for A and one for B),
# motif [(sixteenth, scale degree, length in sixteenths)] over two bars, lead voice, groove, level dB RMS.
TRACKS = {
    "menu": ("Neon Undercity", 88, 50, MINOR, ([0, 5, 2, 6], [3, 5, 0, 4]),
             [(0, 4, 6), (6, 7, 4), (12, 6, 4), (16, 4, 6), (24, 2, 3), (28, 3, 4)], "bell", "slow", -21),
    "menu_afterhours": ("After Hours", 78, 45, DORIAN, ([0, 3, 0, 6], [5, 3, 4, 4]),
             [(2, 4, 3), (6, 5, 2), (8, 7, 6), (18, 6, 3), (22, 4, 2), (24, 2, 6)], "keys", "swing", -21),
    "menu_glass": ("Glass Skyline", 92, 48, MINOR, ([5, 6, 0, 0], [3, 4, 5, 6]),
             [(0, 7, 3), (3, 6, 3), (6, 4, 4), (12, 2, 4), (16, 4, 3), (19, 6, 3), (22, 8, 8)], "bell", "slow", -21),
    "map": ("The Stack", 100, 50, MINOR, ([0, 0, 5, 6], [3, 0, 5, 4]),
             [(0, 0, 2), (4, 4, 2), (6, 3, 2), (10, 2, 4), (16, 0, 2), (20, 4, 2), (22, 6, 2), (26, 4, 4)], "pluck", "step", -20),
    "map_rain": ("Rain on the Relay", 96, 52, DORIAN, ([0, 6, 3, 0], [5, 6, 0, 0]),
             [(0, 7, 2), (3, 6, 2), (6, 4, 3), (14, 2, 2), (16, 3, 4), (22, 4, 6)], "keys", "swing", -20),
    "map_drift": ("Carrier Drift", 108, 54, MINOR, ([0, 2, 5, 4], [3, 5, 6, 6]),
             [(0, 4, 2), (3, 4, 2), (6, 6, 2), (8, 7, 4), (16, 4, 2), (19, 3, 2), (22, 2, 2), (24, 0, 6)], "pluck", "step", -20),
    "combat": ("Intrusion", 116, 50, MINOR, ([0, 0, 5, 6], [3, 3, 5, 4]),
             [(0, 0, 1), (3, 0, 1), (6, 2, 2), (10, 3, 2), (14, 2, 2), (16, 0, 1), (19, 0, 1), (22, 6, 2), (26, 4, 4)], "acid", "drive", -18.5),
    "combat_voltage": ("Voltage Runner", 126, 50, MINOR, ([0, 5, 6, 0], [3, 5, 4, 4]),
             [(0, 7, 2), (4, 7, 1), (6, 6, 2), (10, 4, 2), (14, 3, 2), (18, 4, 2), (22, 2, 2), (26, 0, 4)], "lead", "drive", -18.5),
    "combat_ghost": ("Ghost Protocol", 112, 45, DORIAN, ([0, 0, 3, 6], [5, 5, 3, 4]),
             [(0, 4, 2), (5, 3, 1), (6, 2, 3), (12, 0, 3), (16, 4, 2), (21, 5, 1), (22, 6, 3), (28, 7, 3)], "keys", "break", -18.5),
    "boss": ("Core Breach", 128, 50, PHRYG, ([0, 1, 0, 6], [5, 1, 3, 1]),
             [(0, 0, 1), (2, 0, 1), (6, 1, 2), (10, 0, 2), (14, 6, 2), (16, 0, 1), (18, 0, 1), (22, 4, 2), (24, 3, 2), (28, 1, 3)], "acid", "drive", -17.5),
    "boss_lockdown": ("Lockdown", 138, 48, PHRYG, ([0, 0, 1, 0], [5, 4, 1, 1]),
             [(0, 7, 2), (4, 8, 2), (8, 7, 2), (12, 4, 3), (16, 7, 2), (20, 8, 2), (24, 10, 6)], "lead", "industrial", -17.5),
    "boss_blackout": ("Blackout Engine", 104, 42, MINOR, ([0, 0, 5, 1], [3, 5, 4, 4]),
             [(0, 7, 5), (8, 6, 3), (12, 4, 4), (18, 3, 3), (22, 2, 2), (24, 1, 7)], "lead", "half", -17.5),
}


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


class Track:
    def __init__(self, name):
        (self.title, self.bpm, self.tonic, self.scale, self.chords, self.motif, self.voice, self.groove, self.level) = TRACKS[name]
        self.name = name
        self.r = np.random.default_rng(sum(ord(c) * (i + 3) for i, c in enumerate(name)))
        self.n = round(BARS * 4 * 60 / self.bpm * SR)
        self.s16 = self.n / SR / BARS / 16
        self.bus = {k: np.zeros((self.n, 2)) for k in ("pad", "bass", "lead", "arp", "drum", "kick")}
        self.cache = {}

    def at(self, bar, step):
        swing = 0.33 * (step % 2) if self.groove == "swing" else 0.0
        return (bar * 16 + step + swing) * self.s16

    def put(self, bus, start, x, gain, pan=0.0):
        if x.ndim == 1:
            a = (pan + 1) * np.pi / 4
            x = x[:, None] * np.array([np.cos(a), np.sin(a)]) * 1.414
        i = int(round(start * SR)) % self.n; b = self.bus[bus]; first = min(len(x), self.n - i)
        b[i:i + first] += x[:first] * gain
        if first < len(x):
            b[:len(x) - first] += x[first:] * gain

    def pitch(self, degree, octave=0):
        return self.tonic + self.scale[degree % 7] + 12 * (degree // 7 + octave)

    def once(self, key, make):
        if key not in self.cache:
            self.cache[key] = make()
        return self.cache[key]

    # --- instruments -----------------------------------------------------------------------
    def additive(self, f, d, amp, top=9000):
        """Sum of harmonics; amp(k, t) shapes each one, which is how the filters move."""
        t = np.arange(int(d * SR)) / SR; x = np.zeros(len(t))
        for k in range(1, 40):
            if f * k > top:
                break
            x += np.sin(TAU * f * k * t + k * 0.7) * amp(k, t)
        return x

    def pad(self, midi, d):
        def make():
            t = np.arange(int(d * SR)) / SR
            e = np.clip(t / (d * .3), 0, 1) * np.clip((d - t) / (d * .3), 0, 1); e = e * e * (3 - 2 * e)
            side = []
            for cents in ((-9, 4), (-4, 9)):
                side.append(sum(self.additive(hz(midi) * 2 ** (c / 1200), d,
                    lambda k, t: np.exp(-(k - 1) * (.42 - .16 * np.sin(np.pi * t / d))) / k ** .5, 3500) for c in cents))
            return np.stack(side, 1) * e[:, None]
        return self.once(("pad", midi, round(d, 4)), make)

    def bass(self, midi, d, bite):
        def make():
            f = hz(midi); t = np.arange(int(d * SR)) / SR
            x = self.additive(f, d, lambda k, t: np.exp(-(k - 1) * (.28 + (1 - bite) * .5 + t * 5)) / k ** .6, 2800)
            return np.tanh((x + .6 * np.sin(TAU * f * t)) * 1.2) * np.minimum(t / .004, 1) * np.minimum((d - t) / .02, 1) * np.exp(-1.2 * t / d)
        return self.once(("bass", midi, round(d, 4), bite), make)

    def tone(self, midi, d, kind):
        def make():
            f = hz(midi); long = d + .35; t = np.arange(int(long * SR)) / SR
            if kind == "bell":
                x = sum(a * np.sin(TAU * f * m * t) * np.exp(-t * q) for m, a, q in [(1, 1, 3), (2.005, .4, 5), (3.01, .22, 8), (5.43, .1, 14)])
            elif kind == "keys":  # soft FM electric piano
                x = np.sin(TAU * f * t + 1.3 * np.exp(-6 * t) * np.sin(TAU * f * t) + .25 * np.exp(-20 * t) * np.sin(TAU * f * 14 * t)) * np.exp(-2.6 * t)
            elif kind == "pluck":
                x = self.additive(f, long, lambda k, t: np.exp(-(k - 1) * (.18 + t * 9)) / k * np.exp(-3.4 * t), 8000)
            elif kind == "acid":
                x = np.tanh(1.8 * self.additive(f, long, lambda k, t: np.exp(-((k - 2 - 9 * np.exp(-9 * t)) / 3.2) ** 2) * .6 + np.exp(-(k - 1) * .5) / k, 7000)) * np.exp(-3.2 * t)
            else:  # lead: detuned saw pair with delayed vibrato
                vib = np.cumsum(1 + .004 * np.sin(TAU * 5.4 * t) * np.clip(t * 4 - .8, 0, 1)) / SR
                x = sum(np.sin(TAU * f * k * vib * c) * np.exp(-(k - 1) * .2) / k for k in range(1, 14) if f * k < 9000 for c in (.9975, 1.0025)) * .6
            gate = np.clip((long - t) / .3, 0, 1) if kind != "lead" else np.clip((d + .08 - t) / .1, 0, 1)
            return x * np.minimum(t / .004, 1) * gate
        return self.once((kind, midi, round(d, 4)), make)

    def drum(self, kind):
        def make():
            d = {"kick": .34, "snare": .24, "clap": .26, "hat": .05, "open": .22, "metal": .3, "rim": .06, "crash": 2.2, "rise": 16 * self.s16}[kind]
            t = np.arange(int(d * SR)) / SR; w = self.r.standard_normal(len(t))
            f = np.fft.rfftfreq(len(t), 1 / SR)
            def band(lo, hi):
                y = np.fft.irfft(np.fft.rfft(w) / (1 + (lo / (f + 1e-3)) ** 6) / (1 + (f / hi) ** 6), len(t)); return y / np.abs(y).max()
            tail = np.minimum((d - t) / .01, 1)
            if kind == "kick":
                x = np.sin(TAU * (47 * t + 9 * (1 - np.exp(-t * 32)))) * np.exp(-9 * t) + .25 * band(1500, 6000) * np.exp(-250 * t)
            elif kind == "snare":
                x = .7 * band(900, 9000) * np.exp(-17 * t) + .55 * np.sin(TAU * (178 * t + 1.2 * (1 - np.exp(-60 * t)))) * np.exp(-22 * t)
            elif kind == "clap":
                x = band(900, 6500) * (np.exp(-16 * t) * (t > .026) * .9 + sum(np.exp(-220 * np.maximum(t - o, 0)) * (t >= o) for o in (0, .011, .021)) * .5)
            elif kind == "hat": x = band(7500, 15000) * np.exp(-85 * t)
            elif kind == "open": x = band(6500, 14000) * np.exp(-14 * t)
            elif kind == "rim": x = (np.sin(TAU * 1720 * t) + .6 * np.sin(TAU * 830 * t)) * np.exp(-90 * t) * .7
            elif kind == "metal": x = (.4 * band(500, 7000) + sum(np.sin(TAU * q * t) for q in (411, 713, 1173, 1660)) * .18) * np.exp(-12 * t)
            elif kind == "crash": x = band(3500, 14000) * np.exp(-2.6 * t)
            else: x = band(1200, 9000) * (t / d) ** 2.5
            return x * tail
        return self.once(("drum", kind), make)

    # --- arrangement -----------------------------------------------------------------------
    def compose(self):
        calm = self.name.startswith("menu"); fight = self.name.startswith(("combat", "boss")); g = self.groove
        for bar in range(BARS):
            section, inner = bar // 8, bar % 8
            breakdown = section == 2 and inner < 4
            build = section == 2 and inner >= 4
            root = self.chords[1 if section == 1 and inner >= 4 or section == 2 else 0][bar % 4]
            # Pad: root, third, fifth and seventh, folded into one octave so voices move little.
            for i, step in enumerate((0, 2, 4, 6)):
                m = self.pitch(root + step)
                while m > self.tonic + 14: m -= 12
                self.put("pad", self.at(bar, 0), self.pad(m, 17.5 * self.s16), (.02 if fight else .034) * (1.25 if breakdown else 1), 0)
            # Bass.
            low = self.pitch(root)
            while low > 43: low -= 12
            if g in ("drive", "industrial"): steps = [(s, 1.6) for s in range(0, 16, 2)] if g == "drive" else [(s, .9) for s in range(16) if s % 4 != 0]
            elif g == "break": steps = [(0, 3), (3, 2), (6, 3), (10, 3), (14, 1.8)]
            elif g == "half": steps = [(0, 6), (7, 1.8), (10, 4)]
            elif g == "step": steps = [(0, 3), (6, 2), (8, 3), (14, 1.8)]
            else: steps = [(0, 7), (10, 4)]
            if breakdown: steps = [(0, 14)]
            for s, d in steps:
                jump = 12 if fight and g != "half" and s in (6, 14) and bar % 2 else 0
                self.put("bass", self.at(bar, s), self.bass(low + jump, d * self.s16, .8 if fight else .3), .2 if fight else .17)
            # Lead: the motif rests for the first bars, answers an octave up later on.
            if bar >= (2 if calm else 4) and not (build and inner >= 6):
                for s, degree, d in self.motif:
                    if s // 16 != bar % 2: continue
                    if breakdown and s % 8 not in (0, 6): continue
                    # Bend scale notes that would rub against the chord onto its nearest tone on strong beats.
                    if s % 8 == 0 and (degree - root) % 7 in (1, 3, 5): degree += 1 if (degree - root) % 7 != 5 else -1
                    octave = 1 + (1 if section == 1 and inner >= 4 and self.voice in ("bell", "keys") else 0)
                    if self.tonic + 12 * octave < 58: octave += 1
                    x = self.tone(self.pitch(degree, octave), d * self.s16, self.voice)
                    self.put("lead", self.at(bar, s % 16), x, {"bell": .2, "keys": .2, "pluck": .26, "acid": .13, "lead": .15}[self.voice], .12)
            # Arpeggio: chord tones ticking over, joins in the second section and carries the breakdown.
            if section >= 1 or (not calm and bar >= 2):
                pattern = [0, 4, 2, 7, 4, 2, 9, 4]
                every = 2 if calm or g in ("half", "swing", "step") else 1
                for s in range(0, 16, every):
                    if g == "half" and s % 4 == 2: continue
                    m = self.pitch(root + pattern[(s // every) % 8], 1)
                    while m > 84: m -= 12
                    self.put("arp", self.at(bar, s), self.tone(m, 1.2 * self.s16, "pluck"), (.085 if section else .055) * (.7 + .3 * (s % 4 == 0)), .55 * (-1) ** (s // every))
            # Drums.
            if breakdown:
                if fight: self.put("drum", self.at(bar, 8), self.drum("rim"), .07, .3)
                if not calm or inner % 2: continue
                continue
            kicks = {"slow": [0, 10], "swing": [0, 7], "step": [0, 6, 10], "drive": [0, 4, 8, 12], "break": [0, 3, 10], "industrial": [0, 4, 8, 12], "half": [0, 3, 14]}[g]
            snares = {"slow": [8], "half": [8]}.get(g, [4, 12])
            quiet = bar < 2 or (calm and section == 0 and inner < 4)
            if not quiet or fight:
                for s in kicks: self.put("kick", self.at(bar, s), self.drum("kick"), .36 if fight else .28)
            if not quiet:
                for s in snares:
                    self.put("drum", self.at(bar, s), self.drum("snare" if fight else ("rim" if g == "swing" else "clap")), .24 if fight else .15, .05)
                    if g == "industrial": self.put("drum", self.at(bar, s), self.drum("metal"), .1, -.3)
                hats = range(0, 16, 1 if g in ("drive", "break") and section else 2)
                for s in hats: self.put("drum", self.at(bar, s), self.drum("hat"), (.075 if s % 4 == 2 else .045) * (1 if fight else .7) * self.r.uniform(.8, 1.1), .25)
                if fight and g != "half":
                    for s in (2, 10): self.put("drum", self.at(bar, s), self.drum("open"), .045, -.25)
                if g == "industrial":
                    for s in (3, 11, 14): self.put("drum", self.at(bar, s), self.drum("metal"), .05, .5 * (-1) ** s)
            if inner == 7 and not calm:  # fill into the next section
                for i, s in enumerate((12, 13, 14, 15) if fight else (13, 15)): self.put("drum", self.at(bar, s), self.drum("snare"), .07 + .035 * i, -.3 + .2 * i)
            if inner == 0 and bar and not calm: self.put("drum", self.at(bar, 0), self.drum("crash"), .1 if fight else .05, -.2)
        if not calm:
            self.put("drum", self.at(BARS - 1, 0), self.drum("rise"), .1 if fight else .05)
            self.put("drum", self.at(0, 0), self.drum("crash"), .1 if fight else .04, .2)
        return self

    # --- mix -------------------------------------------------------------------------------
    def filt(self, x, lo, hi):
        f = np.fft.rfftfreq(self.n, 1 / SR)[:, None] + 1e-3
        return np.fft.irfft(np.fft.rfft(x, axis=0) / (1 + (lo / f) ** 4) / (1 + (f / hi) ** 4), self.n, axis=0)

    def echo(self, x, sixteenths, feedback, taps=4):
        """Ping-pong delay locked to the tempo."""
        out = np.zeros_like(x)
        for i in range(1, taps + 1):
            y = np.roll(x, int(round(i * sixteenths * self.s16 * SR)), 0)
            out += (y[:, ::-1] if i % 2 else y) * feedback ** i
        return out

    def reverb(self, x, seconds):
        m = int(seconds * SR); t = np.arange(m) / SR; ir = np.zeros((self.n, 2))
        ir[:m] = self.r.standard_normal((m, 2)) * (np.exp(-6.9 * t / seconds) * np.minimum(t / .02, 1))[:, None]
        ir = self.filt(ir, 280, 5200); ir /= np.sqrt((ir ** 2).sum(0))
        return np.fft.irfft(np.fft.rfft(x, axis=0) * np.fft.rfft(ir, axis=0), self.n, axis=0)

    def master(self):
        b = self.bus
        # Sidechain: everything tonal breathes around the kick.
        duck = np.zeros(self.n); k = np.abs(b["kick"]).max(1); hits = np.flatnonzero((k > .02) & (np.roll(k, 1) <= .02))
        last = -SR
        for h in hits:
            if h - last < .15 * SR: continue
            last = h; d = np.exp(-np.arange(int(.32 * SR)) / (.085 * SR)); i = (h + np.arange(len(d))) % self.n
            duck[i] = np.maximum(duck[i], d)
        depth = .55 if self.name.startswith(("combat", "boss")) else .3
        pump = (1 - depth * duck)[:, None]
        pad = self.filt(b["pad"], 170, 5000) * pump
        bass = self.filt(b["bass"], 32, 3500) * pump
        lead = self.filt(b["lead"], 220, 9500); arp = self.filt(b["arp"], 320, 9500) * (1 - .5 * depth * duck)[:, None]
        lead = lead + self.echo(lead, 3, .42); arp = arp + self.echo(arp, 3, .38, 3)
        wet = self.reverb(pad * .5 + lead * .55 + arp * .45 + b["drum"] * .14, 2.6 if self.name.startswith("menu") else 1.7)
        x = pad + bass + lead + arp + b["drum"] + b["kick"] + wet * .55
        x = self.filt(x, 30, 16000)
        x *= 10 ** (self.level / 20) / np.sqrt((x ** 2).mean())
        x = np.where(np.abs(x) > .4, np.sign(x) * (.4 + .45 * np.tanh((np.abs(x) - .4) / .45)), x)
        rms = 20 * np.log10(np.sqrt((x ** 2).mean())); peak = np.abs(x).max(); seam = np.abs(x[0] - x[-1]).max()
        typical = np.quantile(np.abs(np.diff(x[:, 0])), .999)
        assert np.isfinite(x).all() and peak < .9 and abs(rms - self.level) < 1.5, (self.name, peak, rms)
        assert seam <= max(typical * 2, .02), (self.name, "seam", seam, typical)
        return x, rms, peak


def render(name):
    tr = Track(name).compose(); x, rms, peak = tr.master()
    with tempfile.NamedTemporaryFile(suffix=".wav") as f:
        with wave.open(f.name, "wb") as w:
            w.setparams((2, 2, SR, 0, "NONE", "")); w.writeframes((x * 32767).astype("<i2").tobytes())
        out = OUT / f"{name}.ogg"
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", f.name, "-c:a", "libvorbis", "-q:a", "2", "-metadata", "title=" + tr.title, str(out)], check=True)
    parts = {k: 20 * np.log10(np.sqrt((v ** 2).mean()) + 1e-9) for k, v in tr.bus.items()}
    print(f"{name:16s} {tr.n / SR:5.1f}s {out.stat().st_size // 1024:4d} KB rms {rms:6.1f} peak {peak:.2f}  " + " ".join(f"{k} {v:.0f}" for k, v in parts.items()), flush=True)


if __name__ == "__main__":
    for name in sys.argv[1:] or TRACKS:
        render(name)
