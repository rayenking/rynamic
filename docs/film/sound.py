#!/usr/bin/env python3
"""Plays the demo film: a small tune and the effects, all made here from sines and noise.

    python3 -m pip install numpy scipy
    python3 sound.py out/        # mix.wav (music and effects) and effects.wav

There are no samples and no recordings in it. Times come from film.py, so a cut that moves
takes its sound along.
"""
import os, subprocess, sys

import numpy as np
from scipy import signal

import film as F

SR = 48000
B = F.BEAT
N = int(F.END * SR)
rng = np.random.default_rng(7)


# ---------------------------------------------------------------- tools

def hz(note): return 440 * 2 ** ((note - 69) / 12)
def t_(d): return np.arange(int(d * SR)) / SR
def bus(): return np.zeros((2, N + SR * 4))


def put(b, x, at, gain=1.0, pan=0.0):
    """Mix mono or stereo x in at a time, -1 left to 1 right."""
    i = int(round(at * SR))
    if x.ndim == 1: x = np.stack([x * np.cos((pan + 1) * np.pi / 4), x * np.sin((pan + 1) * np.pi / 4)]) * 1.2
    if i < 0: x = x[:, -i:]; i = 0
    n = min(x.shape[1], b.shape[1] - i)
    if n > 0: b[:, i:i + n] += gain * x[:, :n]


def filt(x, kind, f, order=2): return signal.sosfilt(signal.butter(order, f, kind, fs=SR, output="sos"), x)


def edge(x, a=.002, r=.01):
    n, m = int(a * SR), int(r * SR); x = x.copy()
    x[..., :n] *= np.linspace(0, 1, n); x[..., -m:] *= np.linspace(1, 0, m); return x


def shelf(x, f, db):
    """Lift what is above f."""
    return x + (10 ** (db / 20) - 1) * filt(x, "highpass", f, 1)


def reverb(x, seconds=1.7, bright=5200, pre=.012):
    n = int(seconds * SR); t = np.arange(n) / SR
    ir = np.stack([filt(rng.normal(size=n), "lowpass", bright) for _ in range(2)]) * np.exp(-t * 6.2 / seconds)
    ir = filt(ir, "highpass", 180); ir /= np.sqrt((ir ** 2).sum(1, keepdims=True))
    ir = np.concatenate([np.zeros((2, int(pre * SR))), ir], 1)
    return np.stack([signal.fftconvolve(x[i], ir[i])[:x.shape[1]] for i in range(2)])


def air(d, lo, hi, peak, shape=2.0, width=.55, seed=0):
    """Noise in a band that slides from lo to hi Hz and is loudest at `peak` (0 to 1)."""
    r = np.random.default_rng(seed); n = int(d * SR); x = r.normal(size=(2, n + 4096))
    f, tt, z = signal.stft(x, SR, nperseg=1024, noverlap=768)
    k = np.clip(tt / d, 0, 1); c = lo * (hi / lo) ** k
    z *= np.exp(-.5 * (np.log2(np.maximum(f, 20)[:, None] / c[None]) / width) ** 2)[None]
    _, y = signal.istft(z, SR, nperseg=1024, noverlap=768); y = y[:, :n]
    u = np.arange(n) / n
    env = np.where(u < peak, (u / peak) ** shape, ((1 - u) / (1 - peak)) ** (shape * .9))
    y = y * env; return y / (np.abs(y).max() + 1e-9)


def sweep_pan(x, a, b):
    k = np.linspace(a, b, x.shape[1]); m = x.mean(0)
    return .35 * x + .65 * np.stack([m * np.cos((k + 1) * np.pi / 4), m * np.sin((k + 1) * np.pi / 4)]) * 1.3


# ---------------------------------------------------------------- instruments

def kick(d=.30):
    t = t_(d); f = 46 + 110 * np.exp(-t * 34)
    return edge(np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 11) + .16 * filt(rng.normal(size=len(t)), "lowpass", 2600) * np.exp(-t * 260))


def snap(d=.22):
    t = t_(d); x = filt(rng.normal(size=len(t)), "bandpass", (1100, 6500))
    return edge(x * (np.exp(-t * 32) + .5 * np.exp(-np.maximum(t - .012, 0) * 60) * (t > .012))) * .5


def hat(d=.06, c=70):
    t = t_(d); return edge(filt(rng.normal(size=len(t)), "bandpass", (6000, 11000)) * np.exp(-t * c), .001) * .4


def bass(note, d):
    t = t_(d); f = hz(note)
    x = np.sin(2 * np.pi * f * t) + .28 * np.sin(4 * np.pi * f * t) + .08 * np.sin(6 * np.pi * f * t)
    return edge(np.tanh(1.3 * x) * np.exp(-t * 2.2), .006, .04)


def pad(notes, d, cut=1500):
    t = t_(d); y = np.zeros((2, len(t)))
    for i, n in enumerate(notes):
        for ch, det in ((0, -.06), (1, .06), (0, .03), (1, -.03)):
            f = hz(n + det); ph = rng.uniform(0, 6.28)
            for h in range(1, 9):
                if f * h < 6000: y[ch] += np.sin(2 * np.pi * f * h * t + ph * h) / h ** 1.35 / len(notes)
    y = filt(y, "lowpass", cut); e = np.minimum(1, t / .22) * np.minimum(1, (d - t) / .30)
    return y * np.clip(e, 0, 1) * .5


def mallet(note, d=.9, bright=1.0):
    t = t_(d); f = hz(note)
    x = np.sin(2 * np.pi * f * t + 1.6 * bright * np.exp(-t * 26) * np.sin(2 * np.pi * f * 4 * t)) * np.exp(-t * 6.5)
    return edge(x + .22 * np.sin(2 * np.pi * 2 * f * t) * np.exp(-t * 12), .0015, .05)


def bell(note, d=2.2):
    t = t_(d); f = hz(note)
    return edge(sum(a * np.sin(2 * np.pi * f * m * t) * np.exp(-t * k) for a, m, k in ((1, 1, 2.6), (.4, 2.0, 4), (.18, 3.01, 6), (.07, 5.4, 11))), .002, .2)


def pop(note, d=.13):
    t = t_(d); f = hz(note) * (1 - .38 * np.exp(-t * 70))
    return edge(np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 34), .0015)


def click(d=.03, f=2300):
    t = t_(d); return edge(filt(rng.normal(size=len(t)), "bandpass", (1200, 5200)) * np.exp(-t * 420) * .8 + .5 * np.sin(2 * np.pi * f * t) * np.exp(-t * 300), .0005, .004)


def tick(f=1500, d=.05):
    t = t_(d); return edge(np.sin(2 * np.pi * f * t) * np.exp(-t * 130) + .3 * filt(rng.normal(size=len(t)), "bandpass", (2000, 6000)) * np.exp(-t * 400), .0008)


def thud(d=1.1, lo=38):
    t = t_(d); f = lo + 62 * np.exp(-t * 9)
    return edge(np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 4.2) + .25 * filt(rng.normal(size=len(t)), "lowpass", 700) * np.exp(-t * 22), .002, .1)


# ---------------------------------------------------------------- the tune

#          root  pad                      arpeggio
CHORDS = {"F": (41, (57, 60, 64, 67), (72, 76, 79, 84)), "A": (45, (55, 60, 64, 67), (72, 76, 79, 81)),
          "G": (43, (57, 59, 62, 66), (74, 78, 79, 83)), "C": (36, (55, 62, 64, 67), (74, 76, 79, 84)),
          "D": (38, (57, 60, 64, 65), (72, 76, 77, 81))}
#       beat, beats, chord
SONG = [(0, 4, "D"), (4, 4, "F"), (8, 4, "A"), (12, 2, "F"), (16, 4, "F"), (20, 4, "A"), (24, 4, "C"), (28, 4, "G"),
        (32, 4, "F"), (36, 4, "A"), (40, 4, "D"), (44, 4, "G"), (48, 7.5, "C")]
G_ = CHORDS["G"]; CHORDS["G"] = (43, (55, 59, 62, 69), (74, 79, 81, 83))


def music():
    drums, low, soft, keys = bus(), bus(), bus(), bus()
    kicks = []
    def full(b): return 7 <= b < 14 or 16 <= b < 30 or 34 <= b < 47
    for b in np.arange(0, 48, .5):
        if full(b) and b % 1 == 0: put(drums, kick(), b * B, .82); kicks.append(b * B)
        if (8 <= b < 14 or 17 <= b < 30 or 36 <= b < 46) and b % 2 == 1: put(drums, snap(), b * B, .80)
        if full(b) and b >= 8 and b % 1 == .5: put(drums, hat(), b * B, .85, .25)
    for b in np.arange(20, 46, .25):
        if full(b) and b % .5 == .25: put(drums, hat(.035, 130), b * B, .42, -.3)
    for b in (30, 32): put(drums, kick(), b * B, .7); kicks.append(b * B)
    for start, n, name in SONG:
        root, chord, arp = CHORDS[name]
        cut = 900 if start < 4 else 1600 if start < 8 or start >= 48 or start == 32 else 2600
        put(soft, pad(chord, n * B + .25, cut), start * B, .42 if start >= 4 else .36)
        if start in (0, 48): continue
        for k in np.arange(0, n, .5):                                            # bass, off the kick
            b = start + k
            if full(b) and k % 1 == .5: put(low, bass(root + (12 if k % 2 == 1.5 else 0), .40), b * B, .44)
            elif full(b) and k == 0: put(low, bass(root, .30), b * B, .34)
        for i, k in enumerate(np.arange(0, n, .5)):                              # a light figure on top
            b = start + k
            if not (4 <= b < 14 or 16 <= b < 47): continue
            pat = (0, 2, 1, 3, 2, 1, 3, 2); quiet = .26 if b < 7 or 30 <= b < 34 else .36
            if i % 8 in (0, 1, 3, 4, 6, 7): put(keys, mallet(arp[pat[i % 8]], .8, 1.0), b * B + (.012 if i % 2 else 0), quiet, .35 * (-1) ** i)
    for i, n in enumerate((60, 67, 72, 76, 79)): put(keys, bell(n, 3.6), 48 * B + i * .028, .20 - i * .02, (i - 2) * .25)
    put(low, bass(36, 2.6), 48 * B, .55)
    t = np.arange(drums.shape[1]) / SR; duck = np.ones_like(t)                   # everything makes room for the kick
    for k in kicks:
        i = int(k * SR); d = np.arange(int(.28 * SR)) / SR; duck[i:i + len(d)] = np.minimum(duck[i:i + len(d)], .38 + .62 * (d / .28) ** 1.3)
    mix = drums + low * (.35 + .65 * duck) + soft * duck * .9 + keys + reverb(keys) * .30 + reverb(soft) * .16 + reverb(drums * .25) * .10
    hush = np.interp(t / B, [0, 13.75, 14.35, 15.7, 16, 99], [1, 1, .40, .25, 1, 1])        # the recitation shot is left alone
    return shelf(mix * hush, 3200, 3.5)


# ---------------------------------------------------------------- the effects

def flood_at(t0, d=.42): return t0 + d * .5                                      # when the edge crosses the island


def effects():
    dry, wet = bus(), bus()
    def both(x, at, g=1.0, pan=0.0, send=.35): put(dry, x, at, g, pan); put(wet, x, at, g * send, pan)
    # many small messages
    r = np.random.default_rng(3)
    for i, n in enumerate((81, 76, 84, 79, 88, 74, 83, 86, 72, 81, 79, 91)):
        both(pop(n), .04 + i * .115 + r.uniform(-.02, .02), .16 + .02 * (i % 3), r.uniform(-.8, .8), .6)
    # all pulled into one
    x = air(.80, 260, 3600, .94, 2.6, seed=1); both(x, F.T_ONE - .75, .42, send=.3)
    both(thud(), F.T_ONE, .85); both(bell(77, 1.8), F.T_ONE + .01, .13); both(bell(84, 1.8), F.T_ONE + .06, .09)
    # colors flood the room, the island becomes something else
    def flood(t0, g=1.0, i=0, d=.42):
        w = sweep_pan(air(.62, 420, 2300, .46, 1.7, seed=10 + i), -.75, .75); both(w, flood_at(t0, d) - .62 * .46, .36 * g, send=.25)
    scale = (72, 74, 76, 79, 81, 84, 86, 79); at = F.T_CUTS
    for i, (name, *_, d) in enumerate(F.CUTS):
        gentle = name == "quran"
        flood(at - .16, .38 if gentle else 1, i)
        if not gentle: both(pop(scale[i]), at + .02, .34, 0, .5); both(pop(scale[i] + 12, .07), at + .05, .08, 0, .5)
        if name == "two": both(pop(88, .09), at + .24, .20, .45, .5)                 # the second activity comes out
        at += d
    # the message
    T = F.T_NOTE
    flood(T - .16, .9, 20); both(thud(.7, 42), T, .45)
    both(mallet(84, 1.1), T + .10, .26, -.1, .5); both(mallet(91, 1.1), T + .20, .22, .1, .5)
    both(sweep_pan(air(.34, 500, 1700, .5, seed=21), 0, 0), T + 2 * B - .17, .20); both(pop(76), T + 2 * B, .22)
    both(air(.8, 300, 1300, .6, seed=22), T + 1.55, .16)
    both(click(), T + F.TAP, .62, 0, .2); both(click(.03, 3000), T + F.TAP + .075, .34, 0, .2); both(mallet(88, .7), T + F.TAP + .09, .15, 0, .5)
    # past the tabs
    both(sweep_pan(air(.62, 380, 2600, .52, seed=23), .8, -.8), F.T_TABS - .30, .46)
    for i in range(1, 4): both(sweep_pan(air(.40, 500, 2200, .36, seed=30 + i), .7, -.7), F.T_TABS + i * F.TAB - .14, .30); both(tick(900 + 120 * i), F.T_TABS + i * F.TAB + .02, .20)
    for i in range(7): both(tick(1000 + 90 * i, .035), F.T_TABS + F.TAB + .10 + i * .045, .13, (-.3, .1, .4, -.3, .1, .4, 0)[i], .3)      # the tiles land
    both(sweep_pan(air(.55, 420, 2600, .62, seed=24), .6, -.8), F.T_CODE - .36, .36)
    # the panel, the light, the dive
    T = F.T_CODE
    both(air(.7, 240, 1200, .35, seed=25), T, .24); both(tick(1300), T + .74, .16)
    both(air(.60, 260, 3400, .90, 2.2, seed=26), T + 3 * B, .46); both(thud(.8, 40), F.T_WORK, .55)
    # the agent
    for i, s in enumerate(F.STEPS[1:]):
        n = (76, 79, 81, 84, 86, 91)[i]; both(tick(700 + 90 * i), F.T_WORK + s - .01, .30, .3, .3)
        if i < 5: both(pop(n), F.T_WORK + s, .15, .3, .5)
    both(mallet(84, 1.0), F.T_WORK + F.STEPS[-1], .22, .25, .6); both(mallet(91, 1.2), F.T_WORK + F.STEPS[-1] + .11, .22, .35, .6)
    # one color after another
    for i, (_, _, a) in enumerate(F.TINTS):
        at = F.T_TINT + a * B; flood(at - (.16 if a else 0), .85, 40 + i, .42 if a < 1.5 else .34); both(pop((72, 76, 79, 81, 84)[i]), at + (.2 if not a else .02), .30, 0, .5)
    # up to the wall
    d = 2 * B; t = t_(d); up = np.sin(2 * np.pi * np.cumsum(180 * (4.2 ** (t / d))) / SR) * (t / d) ** 2.4
    both(edge(up, .01, .012), F.T_WALL - d, .11); both(air(d, 420, 4600, .97, 2.4, seed=50), F.T_WALL - d, .40)
    flood(F.T_WALL, 1.1, 51); both(thud(), F.T_WALL + .02, .70)
    # everything into the logo
    both(air(.62, 5200, 420, .90, 2.0, seed=52), F.T_LOGO - .58, .46)
    both(thud(1.5, 34), F.T_LOGO, 1.0); both(bell(84, 2.6), F.T_LOGO + .02, .16); both(bell(91, 2.6), F.T_LOGO + .07, .10)
    for i in range(7): both(tick(1500 + 60 * i, .03), F.T_LOGO + .74 + i * .045, .055, -.2 + i * .08, .4)
    return shelf(dry + reverb(wet, 1.5, 7500), 3000, 3)


# ---------------------------------------------------------------- the desk

def limit(x, ceiling):
    """Look-ahead limiter on the oversampled peak."""
    up = np.abs(signal.resample_poly(x, 4, 1, axis=1)).max(0); up = up[:x.shape[1] * 4].reshape(-1, 4).max(1)
    need = np.minimum(1, ceiling / np.maximum(up, 1e-9)); w = int(.004 * SR)
    from scipy.ndimage import minimum_filter1d, uniform_filter1d
    g = minimum_filter1d(need, 2 * w + 1); a = np.exp(-1 / (.09 * SR)); g = g.copy()
    rel = signal.lfilter([1 - a], [1, -a], 1 - g); g = np.minimum(g, 1 - rel)     # slow release
    return x * uniform_filter1d(g, w)


def loudness(path):
    e = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", path, "-af", "ebur128=peak=true", "-f", "null", "-"], capture_output=True, text=True).stderr
    s = e[e.rindex("Summary:"):]
    return tuple(float(s.split(k)[1].split()[0]) for k in ("I:", "Peak:", "LRA:"))


def save(x, path):
    x = x[:, :N]; f = int(.9 * SR); x = x.copy(); x[:, -f:] *= np.cos(np.linspace(0, np.pi / 2, f)) ** 2
    d = rng.uniform(-1, 1, x.shape) / 2 ** 15 * .5
    from scipy.io import wavfile
    wavfile.write(path, SR, np.clip((x + d).T * 32767, -32768, 32767).astype(np.int16))


def master(x, path, target, ceiling=-1.8):
    x = filt(x, "highpass", 28); g = 1.0 / max(1e-9, np.abs(x).max())
    for _ in range(6):
        save(limit(x * g, 10 ** (ceiling / 20)), path); i, p, l = loudness(path)
        if abs(i - target) < .15: break
        g *= 10 ** ((target - i) / 20)
    print(os.path.basename(path), f"{i} LUFS, {p} dBTP, range {l}")
    return g


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "out"; os.makedirs(out, exist_ok=True)
    m, e = music(), effects()
    np.save(os.path.join(out, "stems.npy"), np.stack([m, e]).astype(np.float32))
    master(m * .62 + e * 1.35, os.path.join(out, "mix.wav"), -14)
    master(e, os.path.join(out, "effects.wav"), -18)


if __name__ == "__main__": main()
