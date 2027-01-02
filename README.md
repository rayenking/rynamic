<p align="center"><img src="docs/images/hero.png" width="900" alt="Rynamic, a Dynamic Island for your Mac"></p>

<p align="center">
  <a href="#install"><b>Install</b></a> &nbsp;&nbsp;
  <a href="#features"><b>Features</b></a> &nbsp;&nbsp;
  <a href="https://itsryns.cyou/rynamic#try"><b>Try it in your browser</b></a> &nbsp;&nbsp;
  <a href="docs/demo.mp4"><b>Watch the video</b></a> &nbsp;&nbsp;
  <a href="#app-bridge"><b>App bridge</b></a>
</p>

Rynamic shows notifications from every app in a small island at the top center of the
screen (in the notch, or a drawn notch on Macs without one), in place of the built-in
banners. It also hosts live activities, media controls, a file shelf, a few quick tools and
a chat with a coding agent on your Mac: [OpenCode](https://opencode.ai) or
[Claude Code](https://claude.com/product/claude-code).

Written in Swift with SwiftUI and AppKit. Free and open source under the MIT License.

<p align="center">
  <img src="docs/demo.gif" width="800" alt="Rynamic demo: messages, music, calls, timers and a coding agent in one island">
  <br>
  <sub><a href="docs/demo.mp4">Watch the video with sound (MP4)</a> · <a href="docs/demo-short.mp4">vertical version</a></sub>
</p>

## Pick a layout

<p align="center"><img src="docs/images/layouts.png" width="900" alt="The Flow, Tiles and Classic layouts"></p>

Switch any time in **Settings → Look**, or in the island's own gear tab. All three have the
same features.

<br>

<img src="docs/images/home-tiles.png" width="54%" align="right" alt="Home in the Tiles layout">

### Everything at a glance

Tiles puts the song, a timer or the battery, your next event, a Quran verse (off by default), volume and
brightness on one page. Drag a level tile up or down to set it.

<br clear="all">
<br>

<img src="docs/images/reply.png" width="54%" align="left" hspace="24" alt="Notifications in the Flow layout">

### Answer from the island

Read a message, reply, or clear it without leaving what you are doing. Notifications from
the same person stack up like on iPhone.

<br clear="all">
<br>

<img src="docs/images/pills.png" width="54%" align="right" alt="Small islands with music and a timer">

### Small when you are busy

A song, a timer, a call or a coding agent stays in view as a small pill. In Tiles, a second
one gets its own circle beside it; click it to open that one.

<br clear="all">
<br>

<img src="docs/images/activity-pills.png" width="54%" align="left" hspace="24" alt="Activities filling the island with color">

### Color that means something

The island fills with how far the song is, how loud the sound is, or how long the timer has
left, then rests to stay light on the CPU.

<br clear="all">
<br>

<img src="docs/images/agent-pills.png" width="54%" align="right" alt="What the coding agent is doing">

### Your coding agent, live

See what OpenCode or Claude Code is reading, editing or running, and answer when it asks.

<br clear="all">
<br>

### Settings that show you the result

<p align="center"><img src="docs/images/settings-window.png" width="900" alt="The Settings window with a live preview"></p>

<details>
<summary><b>More screenshots</b></summary>
<br>

<p align="center"><img src="docs/images/alerts.gif" width="720" alt="Short alerts"><br><sub>Short alerts</sub></p>

<p align="center">
  <img src="docs/images/level-pills.png" width="49%" alt="Levels">
  <img src="docs/images/charging-colors.png" width="49%" alt="Charging colors">
  <br><sub>Volume, brightness and the idle battery · charging colors</sub>
</p>

<p align="center"><img src="docs/images/island-slider.png" width="720" alt="Slider"><br><sub>The whole island as a slider</sub></p>

<p align="center"><img src="docs/images/code.png" width="640" alt="Code tab"><br><sub>Code tab: chat with OpenCode</sub></p>

<p align="center"><img src="docs/images/code-context.png" width="860" alt="Context card"><br><sub>Context card beside the island</sub></p>

<p align="center"><img src="docs/images/charging-frames-light.png" width="860" alt="Battery alerts on a light island"></p>
<p align="center"><img src="docs/images/charging-frames-dark.png" width="860" alt="Battery alerts on a dark island"></p>
<p align="center"><img src="docs/images/alert-frames-light.png" width="860" alt="Other alerts on a light island"></p>
<p align="center"><img src="docs/images/alert-frames-dark.png" width="860" alt="Other alerts on a dark island"></p>

</details>

## Features

**Notifications**
- The island grows when a notification arrives. Click it to expand: full text,
  **Open** (jumps to the chat, like clicking the banner), **Reply** (type right in the
  island) and **Close**.
- History of recent notifications: hover for ×, swipe left to delete, *Clear all*, and
  auto-removal after a configurable number of minutes.
- Notifications from the same app and sender stack like on iPhone. Click a stack to
  expand it.
- Notifications from iPhone apps (iPhone Mirroring) get the app's real icon, taken from
  the banner the first time it appears.
- Reads system banners instantly through Accessibility (optional) and can hide them.
- App list with a button that opens each app's notification page in System Settings.
- Apps can also send their notifications and calls straight to Rynamic over the
  [app bridge](#app-bridge): no database polling, no Accessibility, and Open / Reply go
  back to the app itself.

**Island**
- Three layouts: **Flow** (one row of tabs, and the song, verse, timer or latest app fills
  the island with its color; drag sideways on it to seek the song), **Tiles** (Home as
  tiles, tabs in a dock at the bottom) and **Classic**.
- Two shapes: **Notch** (attached to the top) or **Dynamic Island** (floating pill).
- Colors: reverse of the system theme, match system, or custom (with a saved palette).
- Adjustable idle width, height, logo size and tab icon size.
- Idle widgets: battery (with optional percentage), clock, date, notification count.
- Hides itself over fullscreen apps (optional) and slides in and out with the menu bar
  when the cursor reaches the top. Open on hover and haptic feedback (optional).
- Two-finger swipe over the idle island sets the volume: up or right for louder, down or
  left for quieter (optional, with a reverse switch).
- **Profiles**: save the whole setup (layout, colors, charging color, size, what the idle
  island shows, tabs, live activities) under a name and switch in **Settings → Profiles**,
  the gear tab or the right-click menu. Permissions, system banners, the system HUD and the
  coding agent stay as they are.
- Settings open in the island itself (gear tab) or in a window with a live preview of the
  island: idle, with music, charging, with the volume, and open.

**Tabs**
- **Home**: Now Playing, and a Quran verse if you turn it on. Tiles shows them together with
  your next event and the levels; the other layouts switch with the dots, or show music
  while something plays and the Quran otherwise.
- **Quran** (on Home, off until you turn it on in Settings → Quran): a verse of the day (every day, random or in order), and a reader
  with surah search (by name, number or meaning, typos allowed), bookmarks and
  "Continue reading". Recitation from 16 reciters, played as one file per surah so
  verses read together aren't cut. The word being read is highlighted (word by word or
  letter by letter) and shows in the idle island while it plays. Arabic font (System,
  Amiri Quran, Scheherazade, Noto Naskh, or LPMQ when installed) and size are
  adjustable. Each surah is downloaded once and kept for offline reading.
- **Calendar**: this week and upcoming events.
- **Mirror**: camera mirror that turns on while the tab is open.
- **Shelf**: drop files on the island to hold them, drag them out later, or send them
  with AirDrop.
- **File sharing** (off by default): drag files onto the island and drop them on a paired
  computer's name, and they go straight there. See [Send files to another computer](#send-files-to-another-computer).
- **Code**: chat with OpenCode (see below).
- **Tools**: capture area or screen (save, copy to clipboard, or both), record the screen,
  screenshot toolbar, color picker, sleep display, Notification Center and a timer.

**Live activities**
- Timer with iPhone-style wheels, screen recording, and the music that is playing.
- Short alerts for charging, charger unplugged, fully charged, low battery, Low Power Mode,
  audio device connected or disconnected, mute and unmute, Caps Lock, a game opening
  (Game Mode), and screen unlocked. Each one can be turned off.
- Color flows through the island with what happens: it fills up when something turns on and
  drains away when it turns off. Volume, brightness, a running timer and the battery (while
  charging, or when you hover the idle island) show their level the same way. Music shows
  how far the song is, in the color of its artwork, a recitation how far the surah is, and a
  call drains while you are muted. The coding agent has a color and movement for each kind
  of work (thinking, reading, editing, running, …). It rests between changes to stay light
  on the CPU, and follows Reduce Motion.
- Charging color: theme green, bright green, blue, teal, gold or neutral.
- Volume and brightness HUD, which can optionally replace the macOS HUD.
  In the open island, click the volume or brightness icon and the whole island becomes
  the slider: drag anywhere on it.
- Calls: a pill with the app, a sound wave and the duration while an app uses the
  microphone for a call (FaceTime, WhatsApp, Zoom, Meet in a browser, …). An incoming
  WhatsApp call shows Accept / Decline. Calls from apps on the [app bridge](#app-bridge)
  show their caller and, on hover, Mute and End; Accept and Decline open the app, like a
  native call notification. Calls show over fullscreen apps too, when notifications do.

### Code tab (OpenCode or Claude Code)

The Code tab is optional and off by default: if you only want the island, Rynamic never
starts or talks to a coding agent. Turn it on in **Settings → Code** and pick the agent:
OpenCode or Claude Code (see [Claude Code](#claude-code) below). For OpenCode you can also:

- install OpenCode with its official installer (`opencode.ai/v2/install`), with a
  progress bar while it downloads;
- start and stop the OpenCode server (`opencode service`).

The tab is a small client for that server. Rynamic finds it with `opencode service status`
and signs in with the password in `~/.config/opencode/service.json`.

- Chat with streaming replies, Markdown, tool calls with diffs, and code blocks you can
  select and copy (⌘C) or copy with one click.
- Two layouts, picked in **Settings → Code**. **One bar** puts the session, the folder, the
  agent's status and the context ring in a single bar that fills with color while the agent
  works. **Prompt box** moves all of that into the prompt box, so the chat starts right away.
- Switch folders and sessions from searchable pop-ups. The session list also
  shows which sessions are working or waiting on you. Delete a session from its row.
- **+** starts a new session, which is created on the server with your first message
  and keeps the agent and model you used last.
- Pick the agent and model, run slash commands (`/new`, `/compact`, `/undo`, `/theme`,
  `/web` and your custom commands).
- Answer OpenCode's questions and permission requests right in the island.
- Context usage: a ring shows how full the context window is. Click it for a colored
  breakdown beside the island. `/compact` summarizes older messages.
- Attach files and images: the paperclip, drag and drop, or paste an image (⌘V). Click an
  attachment to preview it, before or after sending.
- Code blocks and diffs with line numbers, a Copy button and syntax colors. Themes:
  Rynamic, Santoryu (dark and light), Monokai, Dracula, One Dark, GitHub, Nord,
  Tokyo Night, Solarized and Catppuccin.
- Optional sounds when the agent finishes, fails or needs you; pick each one, or use your
  own sound file. While it works, the idle pill shows what it is doing.
- The compass button opens the current session in OpenCode web, already signed in
  through a one-time pairing link. In Prompt box, or when the island is narrow, it is in
  the session list.
- Drag the bottom-right corner to resize the chat. When the island closes, keyboard focus
  goes back to the app you were using.

#### Claude Code

With **Agent: Claude Code**, Rynamic runs `claude -p` on your Mac in stream-json mode, one
process per open session, with your own Claude Code login. Your settings, skills,
`CLAUDE.md`, memory and MCP servers all apply, and each prompt counts against your plan
the same as in the terminal.

- Sessions are Claude Code's own (`~/.claude/projects`): open one to see its history and
  carry on. Removing a session in Rynamic only hides it; its files are never deleted.
- Sessions running in a terminal are followed live: new messages appear in the island, and
  it shows when Claude Code is working and plays the Done sound when it finishes.
- Permission asks show in the island (Deny, Allow once, Always allow), and right in the
  pill when you hover it. Pick the mode in Settings → Code: ask every time, accept edits,
  plan only, auto, don't ask, or bypass permissions (use that only in folders you trust).
- Subagents get their own row: what they're doing now, and when opened, their steps and
  answer. OpenCode subagents show the same way.
- Models are the ones Claude Code offers your account; agents come from `~/.claude/agents`.
- Slash commands, skills and your custom commands are passed through to Claude Code.
- Context shows what `/context` shows (the real limit and a breakdown), plus your plan's
  5-hour and weekly usage. Reading these sends no prompt and uses no tokens.
- A session's `claude` process stops after 10 idle minutes; the next prompt resumes it.
- Not available with Claude Code: `/undo`, `/redo` and the web button (OpenCode only).

### Open and Reply

Open and Reply drive the macOS notification through Accessibility (Accessibility access is
required, Instant mode). Apps connected over the [app bridge](#app-bridge) handle Open and
Reply themselves, so none of this applies to them.

- **Hide system banners** (Settings → Notifications) moves the macOS banner window off
  screen instead of closing it. The banner stays alive but out of sight, so Rynamic can
  reply through it without anything appearing on screen. When you open Notification
  Center, the window comes back on its own.
- For chat apps, set **Alert Style → Persistent** so the banner does not disappear on its
  own (Temporary banners go away after about 5 seconds). A hidden banner is closed as soon
  as its notification is done in the island (Open, Reply, Close, or the island dismissing
  it). Closing the banner also removes the notification from Notification Center. As a
  fallback, banners the island never showed are closed after 15 minutes (configurable).
- If the banner is already gone, Rynamic briefly opens Notification Center, finds the same
  notification, performs the action and closes the panel again.
- **Open** puts the banner back on screen for a moment and clicks it, so the chat opens.
- Reply only works for apps that support replying from a notification (WhatsApp,
  Messages, and so on).
- If Rynamic quits unexpectedly and macOS banners stop appearing, run
  `killall NotificationCenter`.

## Requirements

- macOS 14 or later (developed on macOS 26)
- Xcode Command Line Tools (Swift 5.9+)
- For the optional Code tab: [OpenCode](https://opencode.ai) (it can be installed from
  Settings → Code) or [Claude Code](https://claude.com/product/claude-code), installed and
  signed in once in the terminal

## Install

Download `Rynamic.dmg` from the [latest release](https://github.com/rayenking/rynamic/releases/latest),
open it and drag Rynamic to Applications. It runs on Apple Silicon and Intel. The same app is
also there as `Rynamic.zip`.

Rynamic is not notarized by Apple, so macOS blocks it the first time. Open it once, then go to
**System Settings → Privacy & Security** and press **Open Anyway**. If macOS asks for the
permissions below again after an update, remove Rynamic from the list and add it back.

### Updates

From 0.3.0 on, Rynamic tells you in the island when a new version is out. Press **Update** and
it downloads the release from GitHub, checks it, puts it in place of the old one and opens
again. If the new version doesn't start, the old one comes back. Coming from 0.2.1 or older,
download the DMG once more.

- **What is sent.** Once a day Rynamic asks `github.com` for its newest release. GitHub
  sees your IP address and the version you have (`Rynamic/0.3.0`), nothing else. Turn it off in
  **Settings → General → Updates**; **Check now** still works. Nothing is downloaded until you
  press Update. Copies you build yourself only check when you press the button.
- **What is checked.** An update has to be signed with the certificate all releases use, be
  unchanged since, and have the version number it was offered as. That stops a download that was
  swapped or altered on the way. It can't protect you if someone takes over the GitHub account
  or the signing key, and Apple doesn't check these releases.
- **Where it works.** Rynamic has to be in a folder your account can change, such as
  Applications. If macOS stops it from replacing itself, allow Rynamic under **Privacy &
  Security → App Management**.

You can also build it yourself:

## Build from source

```sh
./build.sh           # builds build/Rynamic.app
./build.sh install   # builds, copies to /Applications and launches it
```

`build.sh` signs the app with a certificate named `Rynamic Local Signing` if it is in
your keychain (override with the `SIGN_IDENTITY` env var), otherwise ad hoc. With a
stable certificate, Full Disk Access and Accessibility permissions survive rebuilds. To
create your own self-signed certificate:

```sh
cat > cert.cnf <<'CNF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Rynamic Local Signing
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 3650 -config cert.cnf
openssl pkcs12 -export -inkey key.pem -in cert.pem -out id.p12 -passout pass:rynamic
security import id.p12 -k ~/Library/Keychains/login.keychain-db -P rynamic -T /usr/bin/codesign
rm key.pem id.p12 cert.cnf
```

### Publishing a release

Push a tag and GitHub Actions builds the app, packs it as a DMG and a zip and publishes the release:

```sh
git tag v0.2.0
git push origin v0.2.0
```

To sign releases with your own certificate (so permissions survive updates), add two
repository secrets: `SIGNING_P12`, the `.p12` file in base64, and `SIGNING_PASSWORD`, its
password. The certificate has to be named `Rynamic Local Signing`. Without them releases are
signed ad hoc.

Installed copies only accept updates signed with the certificate named in
`UpdateInstaller.swift`, so keep using the same one: with another certificate everybody has to
download the next version by hand. CI refuses to publish a release that installed copies would
refuse. In a fork, put your own certificate's SHA-1 and your repository there.

Each release needs `Rynamic.zip` (the update) and `Rynamic.dmg` (the download on the website)
under exactly those names. `scripts/test-update.sh` tries an update from start to finish; CI runs
it on every build that isn't a release.

## Permissions

| Permission | What for | Required? |
|---|---|---|
| **Full Disk Access** | Reading the Notification Center database (`~/Library/Group Containers/group.com.apple.usernoted/db2/db`) | Yes |
| **Accessibility** | Reading and hiding system banners, Open and Reply, replacing the system HUD | For Instant mode |
| **Calendars** | Showing events on the Calendar tab | Optional |
| **Camera** | The Mirror tab | Optional |
| **Local Network** | File sharing with your other computers | Optional |
| **Screen Recording** | Screen recording from the Tools tab, and app icons for iPhone notifications | Optional |

Grant them in **System Settings → Privacy & Security**, then reopen Rynamic.

## Setting up notifications per app (macOS 26)

macOS has no API to intercept notifications, so system banners are configured per app in
**System Settings → Notifications → (app name)**. In Rynamic, open
**Settings → Apps** and click **Configure** to go straight to that app's page.

Pick one mode:

| Setting | 🧹 Clean | ⚡ Instant |
|---|---|---|
| Desktop | ☐ off | ☑ on |
| Notification Center | ☑ **required** | ☑ **required** |
| Lock Screen | any | any |
| Alert Style | any | Persistent for chat apps, Temporary for the rest |
| Show previews | Default / Always | Default / Always |
| Notification grouping | any | any |
| Summarize notifications | ☐ off | ☐ off |

- **Clean**: macOS banners never appear, only Rynamic. There is a delay of about 5
  seconds, because macOS writes a notification to its database a few seconds after it
  arrives.
- **Instant**: turn on **Settings → Notifications → Read system banners**. Rynamic reads
  the banner text as it appears (no delay) and can hide the system banner.
- **Notification Center must be checked**: Rynamic reads notifications from there.
- Don't set **Show previews** to **Never**: the banner then shows only the app name, so
  Rynamic cannot read the message. *When Unlocked* is fine while the Mac is unlocked.
- **Summarize notifications** (Apple Intelligence) makes macOS wait about 1.8 seconds to
  summarize a notification before showing it. Turn it off for speed.

## Send files to another computer

Rynamic sends files directly to another Mac with Rynamic, without a server or an account.
Windows support comes with [Rynbar](https://github.com/rayenking/rynbar), which is being built
on the same [protocol](docs/rynlink.md).

1. Switch it on in **Settings → File sharing** on both computers. macOS asks for access to the
   local network the first time.
2. Press **Pair a device** on both, pick the other computer on one of them, and check that both
   show the same six digits.
3. Drag files onto the island and drop them on the computer's name. The other side is asked
   first, then the pill fills up as they arrive.

Received files go to Downloads, or a folder you choose, and onto the Shelf. Nothing is
overwritten, and nothing is opened by itself. If the connection drops, the transfer goes on from
where it stopped. Computers that aren't on the same network can be reached over a VPN such as
Tailscale: type the other computer's address when pairing, or later in Settings. Folders can't be sent yet.

Everything is encrypted end to end (Noise XX with X25519 and ChaCha20-Poly1305), and only paired
computers can offer files. Rynamic listens on the network only while
this is on and a device is paired, or while the pairing screen is open.

## How it works

- `NotificationWatcher` opens the Notification Center database read-only and reacts to
  file changes (`DispatchSource`), with a 1-second polling fallback.
- `BannerReader` watches the Notification Center process with `AXObserver` and reads
  banner text. A notification seen by both sources is shown once.
- `NotchController` is a borderless `NSPanel` above the menu bar. It keeps a fixed size so
  animations stay smooth, and passes clicks through everywhere outside the island.

Diagnostic log: `~/Library/Logs/Rynamic.log`.

## App bridge

Apps can send their notifications and calls straight to Rynamic, instead of going through
the Notification Center database and banners. Rynamic sends the user's actions back (open,
reply, dismiss, answer, decline, hang up, mute), so it needs no Accessibility access for
those apps. When an app is connected, Rynamic ignores its notifications from the database
and banners, so nothing shows twice.

**Transport.** A Unix domain socket at `~/Library/Application Support/Rynamic/bridge.sock`
(the folder is `0700`, the socket `0600`; peers running as another user are refused). Rynamic
is the server. Messages are newline-delimited JSON: one UTF-8 object per line, at most
512 KiB per line (a longer line closes the connection). One connection carries both
directions. Rynamic keeps nothing for apps that are not connected: an app should reconnect
on its own and use regular macOS notifications while it can't.

**Protocol v1.** Every message has a `"type"`. Unknown fields are ignored. A notification
`id` is an opaque string chosen by the app; a new notification with the same `id` replaces
the old one.

App to Rynamic:

```jsonc
// First message after connecting (other protocol versions are refused).
{"type":"hello","protocol":1,"app":"MyChat","bundleID":"com.example.mychat","version":"1.2.0",
 "capabilities":["notify","open","reply","dismiss","unread","call"]}

// A notification, or a replacement for the same id. subtitle may be empty (e.g. a group name);
// icon is an optional base64 image (e.g. a 128×128 JPEG profile photo), shown round.
{"type":"notification","id":"chat-42","title":"Sample Friend","subtitle":"","body":"Hello",
 "date":"2026-12-14T10:31:00Z","icon":null,"canReply":true}

// The app took it back (e.g. the chat was read elsewhere).
{"type":"retract","id":"chat-42"}

// Unread count, sent when it changes.
{"type":"unread","count":3}

// Call state: "incoming" | "ongoing" | "ended"; kind: "voice" | "video".
// Only the buttons whose can* flag is true are shown.
{"type":"call","id":"call-1","state":"incoming","caller":"Sample Friend","kind":"voice",
 "icon":null,"since":"2026-12-14T10:32:00Z","muted":false,
 "canAnswer":true,"canDecline":true,"canHangUp":false,"canMute":false}

// Answer to an action.
{"type":"result","requestId":"c1-r42","ok":true}
{"type":"result","requestId":"c1-r43","ok":false,"error":"chat not found"}
```

Rynamic to app (every action has a unique `requestId` and expects a `result` within 10 s):

```jsonc
{"type":"action","requestId":"c1-r42","action":"open","id":"chat-42"}
{"type":"action","requestId":"c1-r43","action":"reply","id":"chat-42","text":"on my way"}
{"type":"action","requestId":"c1-r44","action":"dismiss","id":"chat-42"}
{"type":"action","requestId":"c1-r45","action":"answer","id":"call-1"}   // also decline, hangup, mute, unmute
```

`scripts/bridge-client.py` is a small test client with sample data: it connects, sends
notifications and calls, and prints every action Rynamic sends. Settings → Apps lists the
connected apps. The log (`~/Library/Logs/Rynamic.log`) records message types and lengths,
never their contents.

## Demo mode

The screenshots are taken from the real app in **demo mode**, which ignores real notifications
and shows sample ones. The video near the top is animated from pictures of it
([`docs/film`](docs/film), Python). An earlier, longer demo puts a recording of the island on a
drawn MacBook ([`docs/video`](docs/video), Remotion).

```sh
open -a Rynamic --args --demo
```

For that recording, `backdrop:key` puts a solid magenta backdrop behind the island so it
can be keyed out and placed on the drawn screen.

The island is driven by distributed notifications (see
[`DemoMode.swift`](Sources/Rynamic/DemoMode.swift) for the commands), for example:

```sh
osascript -l JavaScript -e 'ObjC.import("Foundation");
  $.NSDistributedNotificationCenter.defaultCenter
    .postNotificationNameObjectUserInfoDeliverImmediately("dev.rynamic.demo", "open:menu", $(), true)'
```

`shoot:<path>` saves a screenshot of the island and `record:<path>:<seconds>:<w>:<h>`
records the top of the screen. Both need Screen Recording permission for Rynamic.

## License

Rynamic is released under the [MIT License](LICENSE).

Quran data: text and Indonesian translation from [equran.id](https://equran.id);
recitations and word timings from [Quran.com](https://quran.com) (and equran.id for some
reciters). Nothing is bundled: Rynamic downloads what you open. The optional Arabic fonts
(Amiri Quran, Scheherazade New, Noto Naskh Arabic) are SIL Open Font License fonts,
downloaded from the Google Fonts repository when picked.

Third-party code:
- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den
  Berg and contributors, with changes from the ejbills fork, BSD 3-Clause License (`Vendor/MediaRemoteAdapter`, `Resources/mediaremote-run.pl`,
  `Sources/Rynamic/Media`). Used for Now Playing.
