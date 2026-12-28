# temporary, for pictures: demo states of the update
out="$PWD/shots"; mkdir -p "$out"
send() { # name file
  sips -s format jpeg -s formatOptions 88 "$2" --out "$out/$1.jpg" > /dev/null
  base64 -i "$out/$1.jpg" | fold -w 4000 | sed "s/^/IMG $1 /"
}
shot() { # name height
  screencapture -x "$out/$1.png"
  sips -c ${2:-330} 700 --cropOffset 1 162 "$out/$1.png" --out "$out/$1.c.png" > /dev/null
  send "$1" "$out/$1.c.png"
}
click() {
  osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); ObjC.import("Foundation"); var p=$.CGPointMake('$1','$2'); [1,2].forEach(function(t){ $.CGEventPost(0, $.CGEventCreateMouseEvent($(), t, p, 0)); $.NSThread.sleepForTimeInterval(0.1) })' || true
}
open "$installed"; sleep 2
screencapture -x "$out/set0.png"; send settings0 "$out/set0.png"
sleep 6
click 217 101; sleep 1.5; screencapture -x "$out/set1.png"; send settings1 "$out/set1.png"
click 217 373; sleep 1.5; screencapture -x "$out/set2.png"; send settings2 "$out/set2.png"
click 138 50; sleep 1
tell backdrop:on
for look in flow; do
  tell look:$look
  for s in available downloading ready failed; do tell update:$s; tell open:home; sleep 1.2; shot $look-$s 420; done
  tell close
done
tell backdrop:off
tell look:flow; tell update:off; sleep 1
tell update:check; sleep 4
