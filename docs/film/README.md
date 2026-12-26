# Demo film

Draws `docs/demo.mp4`, `docs/demo.gif` and `docs/demo-short.mp4` from the pictures in
[`docs/images`](../images). Nothing is recorded, so it runs on any computer.

```sh
python3 -m pip install skia-python uharfbuzz numpy scipy pillow   # also needs ffmpeg and the Inter font
./render.sh
```

`INTER_DIR` is the folder with the `InterDisplay-*.otf` files, if it isn't
`/usr/share/fonts/opentype/inter`. To look at a single frame:

```sh
python3 film.py wide out/still.png --at 5.2
python3 film.py reel out/still.png --at 5.2
```

Everything sits on a 112 BPM beat, so a cut and its sound always meet.

| Seconds | Beat | Scene | Pictures |
| --- | --- | --- | --- |
| 0.0 | 0 | Small messages fill the frame, then fall into one place | pills, activity-pills, level-pills, charging-colors, alert-frames-light, charging-frames-light |
| 2.1 | 4 | One island | idle |
| 3.8 | 7 | The island stays put. Its color floods the room, and it is something else. A song waits beside the timer, as in Tiles | pills, hero, activity-pills, level-pills, charging-colors, alert-frames-light |
| 8.6 | 16 | The island opens around a message, the camera goes to Reply | reply |
| 11.8 | 22 | A whip pan along Flow, Tiles and Classic, then the Settings window with its preview | hero, home-tiles, layouts, menu, settings-window |
| 16.1 | 30 | The Code tab at an angle, a light on the edit, a dive into its island | code |
| 18.2 | 34 | The agent's steps on a turning wheel | agent-pills, alert-frames-light |
| 21.4 | 40 | One island in five colors | charging-colors |
| 23.6 | 44 | Light and dark, everything at once, then into the logo | all the pill sheets |
| 25.7 | 48 | Name and address | assets/icon.svg |

In Flow the color is drawn live, with the words and icons lifted off the picture, so it runs in as it
does in the app. The Classic panel is small in `layouts.png`, so it is put together from the same parts
in the larger pictures. When the look of the app changes, update the pictures and then the boxes in
`PILLS`, `PANELS` and `FLOW`.

The two versions share the timing. The tall one has its own layout: colors rise from the bottom,
the layouts pass upwards, and words stay clear of the top and the bottom of the screen, where the
Reels and Shorts buttons are.

## Sound

[`sound.py`](sound.py) makes the music and the effects from sines and noise and takes its times
from `film.py`. There are no samples in it, so it is under the same license as the rest. The mix
is set to -14 LUFS with peaks under -1 dBTP. `out/reel-effects-only.mp4` has the effects without
the music, to put a track of your own under it.

## Voice

[`voice.py`](voice.py) speaks the narrator's lines with [Kokoro](https://github.com/thewh1teagle/kokoro-onnx),
which runs on this computer. The voice is its preset `af_heart`; model and voices are under Apache 2.0.
Put `kokoro-v1.0.onnx` and `voices-v1.0.bin` from its releases in a folder and set `KOKORO_DIR`:

```sh
python3 -m pip install kokoro-onnx soundfile
KOKORO_DIR=~/kokoro ./render.sh
```

Each line has a start and a latest end, tied to the scenes, and is only sped up if its shot is short.
The music steps back while someone speaks. Nothing is said over the recitation shot.
