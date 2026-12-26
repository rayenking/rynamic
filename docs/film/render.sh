#!/bin/sh
# Renders both versions with sound, and the GIF, and puts them in docs/.
set -e
cd "$(dirname "$0")"
python3 film.py wide out/wide.mp4 --crf 21
python3 film.py reel out/reel.mp4 --crf 19
python3 sound.py out
if [ -n "$KOKORO_DIR" ]; then python3 voice.py out; fi        # with a narrator as well, if the voice model is there
join() { ffmpeg -v error -y -i "$1" -i "$2" -map 0:v -map 1:a -c:v copy -c:a aac -b:a 256k -movflags +faststart "$3"; }
join out/wide.mp4 out/mix.wav out/demo.mp4
join out/reel.mp4 out/mix.wav out/demo-short.mp4
if [ -f out/mix-voice.wav ]; then
  join out/wide.mp4 out/mix-voice.wav out/demo-voice.mp4
  join out/reel.mp4 out/mix-voice.wav out/demo-short-voice.mp4
fi
join out/reel.mp4 out/effects.wav out/reel-effects-only.mp4      # to put your own music under
ffmpeg -v error -y -i out/wide.mp4 -vf "hqdn3d=3:2:4:3,fps=12,scale=640:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" out/demo.gif
# Smaller copies for docs/. Under 10 MB they also fit the video upload in the README editor on GitHub.
sound=out/mix.wav; if [ -f out/mix-voice.wav ]; then sound=out/mix-voice.wav; fi
small() {
  set -- "$1" "$2" -vf hqdn3d=1.2:1:2:2 -c:v libx264 -preset slow -b:v 2300k -passlogfile "$2" -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709
  in=$1; to=$2; shift 2
  ffmpeg -v error -y -i "$in" "$@" -pass 1 -an -f mp4 /dev/null
  ffmpeg -v error -y -i "$in" -i "$sound" -map 0:v -map 1:a "$@" -pass 2 -c:a aac -b:a 160k -movflags +faststart "$to"
}
small out/wide.mp4 out/web-demo.mp4
small out/reel.mp4 out/web-demo-short.mp4
cp out/web-demo.mp4 ../demo.mp4; cp out/web-demo-short.mp4 ../demo-short.mp4; cp out/demo.gif ..
