<p align="center"><img src="assets/icon.png" width="128" alt="Rynamic"></p>

<h1 align="center">Rynamic</h1>

<p align="center">A <i>Dynamic Island</i> for your Mac: notifications, live activities, media and quick tools in one small island at the top of the screen.</p>

<p align="center">
  <img src="docs/demo.gif" width="800" alt="Rynamic demo">
  <br>
  <sub><a href="docs/demo.mp4">Watch the full-quality video (MP4)</a></sub>
</p>

Rynamic shows notifications from every app in a small island at the top center of the
screen (in the notch, or a drawn notch on Macs without one), in place of the built-in
banners. It also hosts live activities, media controls, a file shelf and a few quick tools.

Written in Swift with SwiftUI and AppKit. Free and open source under the MIT License.

## Screenshots

<table>
  <tr>
    <td align="center"><img src="docs/images/notification.png" width="420"><br><sub>A new notification</sub></td>
    <td align="center"><img src="docs/images/detail.png" width="420"><br><sub>Open, reply or close</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/history.png" width="420"><br><sub>Notification history</sub></td>
    <td align="center"><img src="docs/images/menu.png" width="420"><br><sub>Quick tools</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/settings.png" width="420"><br><sub>Settings inside the island</sub></td>
    <td align="center"><img src="docs/images/timer-card.png" width="420"><br><sub>A running timer</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/shelf.png" width="420"><br><sub>File shelf with AirDrop</sub></td>
    <td align="center">
      <img src="docs/images/idle.png" width="166"><br><sub>Idle</sub><br><br>
      <img src="docs/images/charging.png" width="304"><br><sub>Charging</sub><br><br>
      <img src="docs/images/volume.png" width="264"><br><sub>Volume HUD</sub><br><br>
      <img src="docs/images/timer.png" width="194"><br><sub>Timer</sub>
    </td>
  </tr>
</table>

## Features

**Notifications**
- The island grows when a notification arrives. Click it to expand: full text,
  **Open** (jumps to the chat, like clicking the banner), **Reply** (type right in the
  island) and **Close**.
- History of recent notifications: hover for ×, swipe left to delete, *Clear all*, and
  auto-removal after a configurable number of minutes.
- Reads system banners instantly through Accessibility (optional) and can hide them.
- App list with a button that opens each app's notification page in System Settings.

**Island**
- Two styles: **Notch** (attached to the top) or **Dynamic Island** (floating pill).
- Colors: reverse of the system theme, match system, or custom (with a saved palette).
- Adjustable idle width, height, logo size and tab icon size.
- Idle widgets: battery (with optional percentage), clock, date, notification count.
- Hides itself over fullscreen apps (optional). Open on hover and haptic feedback (optional).
- Everything is configurable inside the island itself (gear tab).

**Tabs**
- **Home**: Now Playing (artwork, controls, seek bar).
- **Calendar**: this week and upcoming events.
- **Mirror**: camera mirror that turns on while the tab is open.
- **Shelf**: drop files on the island to hold them, drag them out later, or send them
  with AirDrop.
- **Menu**: capture area or screen (save, copy to clipboard, or both), record the screen,
  screenshot toolbar, color picker, sleep display, Notification Center and a timer.

**Live activities**
- Timer with iPhone-style wheels, screen recording, and the music that is playing.
- Short alerts for charging, charger unplugged, fully charged, low battery, Low Power Mode,
  audio device connected or disconnected, mute and unmute, Caps Lock, a game opening
  (Game Mode), and screen unlocked. Each one can be turned off.
- Volume and brightness HUD, which can optionally replace the macOS HUD.

### Open and Reply

Open and Reply drive the macOS notification through Accessibility (Accessibility access is
required, Instant mode).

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

Rynamic is not notarized, so there is no prebuilt download yet: build it from source as
shown below.

## Build and install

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

## Permissions

| Permission | What for | Required? |
|---|---|---|
| **Full Disk Access** | Reading the Notification Center database (`~/Library/Group Containers/group.com.apple.usernoted/db2/db`) | Yes |
| **Accessibility** | Reading and hiding system banners, Open and Reply, replacing the system HUD | For Instant mode |
| **Calendars** | Showing events on the Calendar tab | Optional |
| **Camera** | The Mirror tab | Optional |
| **Screen Recording** | Screen recording from the Menu tab | Optional |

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

## How it works

- `NotificationWatcher` opens the Notification Center database read-only and reacts to
  file changes (`DispatchSource`), with a 1-second polling fallback.
- `BannerReader` watches the Notification Center process with `AXObserver` and reads
  banner text. A notification seen by both sources is shown once.
- `NotchController` is a borderless `NSPanel` above the menu bar. It keeps a fixed size so
  animations stay smooth, and passes clicks through everywhere outside the island.

Diagnostic log: `~/Library/Logs/Rynamic.log`.

## Screenshots and demo video

The screenshots and the video are made from the real app in **demo mode**, which ignores
real notifications and shows sample ones:

```sh
open -a Rynamic --args --demo
```

The island is then driven by distributed notifications (see
[`DemoMode.swift`](Sources/Rynamic/DemoMode.swift) for the commands), for example:

```sh
osascript -l JavaScript -e 'ObjC.import("Foundation");
  $.NSDistributedNotificationCenter.defaultCenter
    .postNotificationNameObjectUserInfoDeliverImmediately("dev.rynamic.demo", "open:menu", $(), true)'
```

`shoot:<path>` saves a screenshot of the island and `record:<path>:<seconds>:<w>:<h>`
records the top of the screen. Both need Screen Recording permission for Rynamic.

The video is edited with [Remotion](https://www.remotion.dev) in [`docs/video`](docs/video):

```sh
cd docs/video
npm install
npm run studio   # preview and edit
npm run render   # out/rynamic-demo.mp4
npm run gif      # out/rynamic-demo.gif (needs ffmpeg)
```

## License

Rynamic is released under the [MIT License](LICENSE).

Third-party code and tools:
- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den
  Berg and contributors, with changes from the ejbills fork, BSD 3-Clause License (`Vendor/MediaRemoteAdapter`, `Resources/mediaremote-run.pl`,
  `Sources/Rynamic/Media`). Used for Now Playing.
- The demo video is made with [Remotion](https://www.remotion.dev) (see its license for
  commercial use); it is not part of the app.
