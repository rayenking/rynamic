#!/usr/bin/env python3
"""Speaks over the demo film, with the Kokoro voice model on this computer.

    python3 -m pip install kokoro-onnx soundfile numpy scipy
    # kokoro-v1.0.onnx and voices-v1.0.bin from the kokoro-onnx releases, in KOKORO_DIR
    python3 voice.py out/        # voice.wav, and mix-voice.wav from sound.py's stems

The model and its voices are Apache 2.0. The voice is a preset of the model, nobody's in particular.
"""
import os, sys

import numpy as np
from scipy import signal
from scipy.io import wavfile

import film as F
import sound as S

VOICE, LANG = os.environ.get("VOICE", "af_heart"), "en-us"
MODELS = os.environ.get("KOKORO_DIR", ".")
B = F.BEAT
SAY = {"Rynamic": "ɹInˈæmɪk"}                     # rhymes with dynamic

#        starts at             must end by            what
LINES = [(.22,                  F.T_ONE - .05,         "Everything wants your attention."),
         (F.T_ONE + .28,        F.T_CUTS - .05,        "So give it one place."),
         (F.T_CUTS + .10,       F.T_CUTS + 6.7 * B,    "What's playing. Who's calling. What's left on the clock."),
         # nothing over the recitation shot, beats 14 to 16
         (F.T_NOTE + .42,       F.T_NOTE + 5.4 * B,    "Lunch, sorted. Without losing your place."),
         (F.T_TABS + .12,       F.T_TABS + 2 * B + .06,      "It's all here."),
         (F.T_TABS + 2 * B + .14, F.T_TABS + 4 * B,    "Drop a file."),
         (F.T_TABS + 4 * B + .14, F.T_TABS + 6 * B,    "Set a timer."),
         (F.T_TABS + 6 * B + .14, F.T_CODE - .02,      "Grab the screen."),
         (F.T_CODE + .28,       F.T_WORK + .25,        "Works with OpenCode and Claude Code."),
         (F.T_WORK + .62,       F.T_TINT - .05,        "It shows what it's doing, and asks when it needs you."),
         (F.T_TINT + .34,       F.T_WALL - .05,        "Make it match your Mac."),
         (F.T_WALL + .52,       F.T_LOGO - .30,        "Or your mood."),
         (F.T_LOGO + .62,       F.END - .75,           "Rynamic. Free, and open source.")]


def trim(x, sr):
    e = np.abs(x) > .012; i = np.flatnonzero(e)
    return x[max(0, i[0] - int(.015 * sr)):i[-1] + int(.06 * sr)]


def speak():
    from kokoro_onnx import Kokoro
    k = Kokoro(os.path.join(MODELS, "kokoro-v1.0.onnx"), os.path.join(MODELS, "voices-v1.0.bin"))
    track = np.zeros(S.N + S.SR); times = []
    for a, z, text in LINES:
        ph = k.tokenizer.phonemize(text, LANG)
        for w, p in SAY.items():
            if w in text: ph = p + " " + ph.split(" ", 1)[1] if not ph.split(" ", 1)[0].endswith(".") else p + ". " + ph.split(" ", 1)[1]
        speed = .98
        while True:                                                              # a little faster only if the shot is short
            x, sr = k.create(ph, voice=VOICE, speed=speed, lang=LANG, is_phonemes=True)
            x = trim(np.asarray(x, float), sr); d = len(x) / sr
            if d <= z - a or speed >= 1.22: break
            speed += .04
        x = signal.resample_poly(x, S.SR, sr); x /= np.sqrt((x[np.abs(x) > .02] ** 2).mean()) / .12
        i = int(a * S.SR); track[i:i + len(x)] += x[:len(track) - i]; times.append((a, a + d, z, round(speed, 2), text, ph))
    return track[:S.N], times


def polish(x):
    """What a voice needs over music: no rumble, a bit of presence, even loudness, soft s."""
    x = S.filt(x, "highpass", 85); x = S.shelf(x, 2600, 2.0)
    e = np.sqrt(signal.fftconvolve(x ** 2, np.ones(960) / 960, "same").clip(1e-10)); g = np.minimum(1, (.10 / e) ** .55)
    g = signal.sosfiltfilt(signal.butter(1, 18, "lowpass", fs=S.SR, output="sos"), g); x = x * g * 1.6
    s = S.filt(x, "highpass", 5800, 3); es = np.sqrt(signal.fftconvolve(s ** 2, np.ones(240) / 240, "same").clip(1e-10))
    return x - s * (1 - np.minimum(1, .035 / es))


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "out"
    v, times = speak(); v = polish(v)
    for a, e, z, sp, text, ph in times: print(f"{a:6.2f} to {e:6.2f}  {'ok  ' if e <= z + .01 else 'LATE'} x{sp}  {text}   /{ph}/")
    wavfile.write(os.path.join(out, "voice.wav"), S.SR, (np.clip(v / np.abs(v).max() * .9, -1, 1) * 32767).astype(np.int16))
    m, fx = np.load(os.path.join(out, "stems.npy")).astype(float)
    m, fx = m[:, :S.N], fx[:, :S.N]
    on = np.zeros(S.N)
    for a, e, *_ in times: on[int(max(0, a - .10) * S.SR):int((e + .12) * S.SR)] = 1
    on = signal.sosfiltfilt(signal.butter(1, 3.2, "lowpass", fs=S.SR, output="sos"), on).clip(0, 1)
    mid = np.stack([signal.sosfiltfilt(signal.butter(1, (700, 3800), "bandpass", fs=S.SR, output="sos"), c) for c in m])
    bed = (m - .55 * on * mid) * 10 ** (-7.5 * on / 20) * .62 + fx * 1.35 * 10 ** (-6.5 * on / 20)      # step back while someone speaks
    air = S.reverb(np.stack([v, v]), .55, 5000)
    S.master(bed + 1.05 * np.stack([v, v]) + .05 * air, os.path.join(out, "mix-voice.wav"), -14)
    np.save(os.path.join(out, "voice-parts.npy"), np.stack([bed.mean(0), v * 1.05]).astype(np.float32))


if __name__ == "__main__": main()
