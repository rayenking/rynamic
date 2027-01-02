# Rynlink protocol, version 1

Status: implemented in Rynamic, not yet in Rynbar.

Rynlink sends files between [Rynamic](https://github.com/rayenking/rynamic) (macOS) and
[Rynbar](https://github.com/rayenking/rynbar) (Windows) directly, without a server or an account.
This file is the contract between the two apps: neither side changes a name, a type or a limit
on its own. Test data for every cryptographic step is in
[`rynlink-vectors.json`](rynlink-vectors.json).

"Must" is required for the two apps to work together or to stay safe. "Should" is a recommendation.

## What version 1 does

- Finds the other computer on the same network, or connects to an address typed by hand
  (which also covers Tailscale and other VPNs).
- Pairs two computers once, by comparing a six-digit code on both screens.
- Sends one or more files in either direction, encrypted, after the receiver accepts.
- Continues an interrupted transfer where it stopped.

Not in version 1: folders, a relay for computers that can't reach each other, clipboard sync,
receiving without asking.

## Overview

```
Sender                                       Receiver
  | -- TCP connect ----------------------------> |
  | <====== Noise XX handshake (3 messages) ===> |
  | -- hello ----------------------------------> |
  | <---------------------------------- hello -- |
  | -- offer (names and sizes) ----------------> |   asks the user
  | <--------------------------------- answer -- |
  | -- file, data, data, ..., fileEnd ---------> |   checks the SHA-256
  | <----------------------------- fileResult -- |
  | -- bye ------------------------------------> |
```

The computer that connects is the **initiator**, the other one the **responder**. To send files
or to start pairing, an app connects as the initiator. One connection carries one pairing or one
offer, and the initiator is always the sender.

## 1. Identity

Each app creates one X25519 key pair the first time Rynlink is used and keeps it.

- The private key must be stored protected: in the Keychain on macOS, encrypted with DPAPI
  (`CryptProtectData`, current user) on Windows. It must never be logged or shown.
- The **device id** is the first 16 lowercase hex characters of the SHA-256 of the 32-byte public
  key. It is a label for lists. Trust is always decided with the whole public key.
- For each paired device an app stores: public key, device name, platform, the time of pairing,
  and the last address and port that worked.

## 2. When an app listens

An app must not listen or advertise until the user has switched the feature on. After that it
listens while at least one device is paired, or while its pairing screen is open.

- TCP, IPv4 and IPv6, default port **47610**. If that port is taken, any free port; the
  advertised port is the one that counts.
- At most 4 connections that have not finished the handshake and `hello`, and at most one pairing at a time. More are
  closed right away.
- The handshake and `hello` must be finished within 10 seconds of connecting.

## 3. Discovery

DNS-SD over multicast DNS, service type `_rynlink._tcp`, domain `local.`

| | |
|---|---|
| Instance name | the device name, at most 63 bytes of UTF-8 |
| TXT `v` | `1`, the protocol version |
| TXT `id` | the device id |
| TXT `p` | `macos` or `windows` |

What discovery says is only a hint. Anyone on the network can advertise anything, so a name or an
id from it must never count as proof of who a device is. An app leaves out its own id.

Both apps must also accept an address typed by hand: `host`, `host:port`, an IPv4 address or
`[IPv6]:port`. Without a port it is 47610. For a paired device an app tries the discovered
address first, then the last one that worked.

## 4. Handshake

[Noise](https://noiseprotocol.org/noise.html), revision 34:

```
Noise_XX_25519_ChaChaPoly_SHA256
prologue = the 9 ASCII bytes "rynlink/1"
```

All three handshake messages have an empty payload. The static keys are the identity keys. A
fresh ephemeral key is made for every connection.

On the wire every Noise message, in the handshake and after it, is sent as:

```
length   2 bytes, unsigned, big endian: the size of the Noise message
message  the Noise message, at most 65535 bytes
```

The handshake messages are 32, 96 and 64 bytes long; any other length closes the connection.

Checking who it is:

- **The initiator, sending files:** after message 2 it knows the responder's public key. If that is
  not the key of the paired device it wants to reach, it must close the connection without
  sending message 3.
- **The responder:** after message 3 it knows the initiator's public key. If that key is not paired,
  it accepts nothing but pairing, and only while its own pairing screen is open.

Afterwards both keep `h`, the 32-byte handshake hash, for pairing. Each direction has its own
cipher state from Noise's `Split()`, and its nonce counts up from 0. A message that doesn't
decrypt closes the connection.

## 5. Messages

The first byte of every decrypted message says what it is:

| Byte | Meaning |
|---|---|
| `0x00` | a part of a JSON message, more parts follow |
| `0x01` | the last part, or the whole JSON message |
| `0x02` | bytes of the file being sent |

The rest is the content, at most 65518 bytes. File data is sent with up to 65518 bytes at a time
and never empty.

A JSON message is one UTF-8 object with a `"type"`. Put together it is at most 1 MiB. Parts of one
JSON message are not mixed with other messages. Unknown fields and unknown types are ignored.
Numbers are whole, and never more than 2^53 - 1. Ids and hex are lowercase.

Anything that breaks these rules closes the connection, if possible after an `error`.

### hello

The first message of each side. The initiator sends first.

```jsonc
{"type":"hello","protocol":1,"app":"Rynamic","version":"0.5.0",
 "device":"Alex's MacBook","platform":"macos","mode":"send"}
```

- `mode`: `"pair"` or `"send"`. Only the initiator sends it.
- `device`: shown to the user. The receiver must clean it like a file name (section 8) and cut it
  to 64 characters.

The responder checks before it answers. If the initiator isn't paired and `mode` is `send`, it
sends `error` with `not-paired` and closes. If `mode` is `pair` while its pairing screen is
closed, it does the same with `not-pairing`.

### ping

`{"type":"ping"}` is sent when an app has sent nothing for 15 seconds. It needs no answer. After 45
seconds without receiving anything the connection counts as lost. While the sender is sending
file data, the receiver sends pings.

### error and bye

```jsonc
{"type":"error","code":"not-paired","message":"optional, for the log"}
{"type":"bye"}
```

Both end the connection. Codes: `not-paired`, `not-pairing`, `busy`, `protocol`, `internal`. An
unknown code is treated as `internal`. `message` is never shown to the user as it is.

## 6. Pairing

Both users open the pairing screen. It closes by itself after 2 minutes. One side picks the other
from the list or types an address, and connects with `mode` `"pair"`.

Each side makes a fresh random 32-byte nonce: `nI` for the initiator, `nR` for the responder. All
values are lowercase hex.

```
1  I -> R   {"type":"pairCommit","value":"<commit>"}     commit = SHA-256("rynlink/1 commit" || h || nI)
2  R -> I   {"type":"pairNonce","value":"<nR>"}
3  I -> R   {"type":"pairNonce","value":"<nI>"}          R checks that it matches the commit
4  both show the code
5  both     {"type":"pairConfirm"}                       after their own user pressed "The codes match"
```

The code:

```
bytes = HKDF-SHA256(key = nI || nR, salt = h, info = "rynlink/1 code", length = 8)
code  = (bytes as an unsigned big endian number) mod 1000000, as 6 digits with leading zeros
```

It is shown as two groups, like `042 917`.

Rules:

- The order must be kept. The responder sends `nR` only after it has the commit, and the initiator
  sends `nI` only after it has `nR`. This is what stops somebody in the middle from trying
  codes until two match: they get one guess in a million.
- If the commit doesn't match, the connection closes and nothing is stored.
- A device is stored only after its own user has confirmed **and** `pairConfirm` has arrived. The
  initiator then sends `bye`.
- Pressing "They don't match" or closing the screen sends `{"type":"pairCancel"}`. Nothing is
  stored and the connection closes.
- The user has 60 seconds to answer.
- The screen must ask the user to compare the codes, not only to press a button.
- Pairing with a known public key again replaces its name. A known name with a new key is a new
  device and never replaces the old one by itself.

Removing a device deletes its key. The other side learns of it from `not-paired` the next time and
offers to pair again.

## 7. Sending files

### offer

```jsonc
{"type":"offer","id":"6f1c3b0e9a5d4c27b8e0f1a2c3d4e5f6",
 "files":[{"name":"report.pdf","size":482133},{"name":"photo.jpg","size":2210456}]}
```

- `id`: 32 random hex characters. The same offer keeps its id when it is tried again.
- `files`: 1 to 1000. A file is named by its place in this list, from 0. `size` is in bytes and may
  be 0.
- `name` is only a name, never a path.

### answer

```jsonc
{"type":"answer","id":"6f1c…","accept":true,"have":[{"file":1,"offset":1048576}]}
{"type":"answer","id":"6f1c…","accept":false,"reason":"declined"}
```

- The receiver asks its user first, and shows who sends, how many files, their names and the whole
  size. No answer within 120 seconds is `timeout`.
- Reasons: `declined`, `timeout`, `no-space`, `busy`. The receiver checks the free space before it
  accepts.
- `have` is for continuing (see below). A file that isn't listed starts at 0.

### data

For each file, in the order of the list:

```jsonc
{"type":"file","file":0,"offset":0}
// messages starting with 0x02, together exactly size - offset bytes
{"type":"fileEnd","file":0,"sha256":"<hash of the whole file, from byte 0>"}
```

The receiver answers each file, and the sender doesn't wait for it before sending the next one:

```jsonc
{"type":"fileResult","file":0,"ok":true}
{"type":"fileResult","file":0,"ok":false,"reason":"hash"}
```

- Reasons: `hash`, `write`, `no-space`.
- Files the receiver already has whole are still sent as `file` with `offset` = `size`, followed by
  `fileEnd`.
- More or fewer bytes than announced is an error of the protocol.
- The sender reads the connection while it writes, so that it notices `cancel` and a receiver that
  went away.
- After the last `fileResult` the sender sends `bye`.

### cancel

```jsonc
{"type":"cancel","id":"6f1c…","reason":"user"}
```

Either side, at any time after the offer. Reasons: `user`, `changed` (the file was changed or
removed while it was sent), `read`, `write`, `no-space`. The connection closes. The receiver
deletes its unfinished files when the reason is `user` or `changed`.

### Continuing

If the connection is lost, the receiver keeps the unfinished files for 24 hours, together with the
sender's public key, the offer id and the list of files.

The sender connects again and sends the same offer. If key, id and list are all the same and the
offer was accepted before, the receiver answers without asking again and lists what it has in
`have`. Otherwise it is a new offer. The sender should try again by itself after 2, 5 and 15
seconds, then leave it to a button.

The SHA-256 is always of the whole file, so both sides also hash the part that was there before.

## 8. Receiving safely

A paired device is trusted to send files, not to choose where they go or to start anything. The
receiver must:

1. **Clean the name**, in this order:
   - normalize to Unicode NFC
   - keep only what follows the last `/` or `\`
   - remove control characters (U+0000 to U+001F, U+007F to U+009F) and the characters that
     change the direction of text (U+200E, U+200F, U+202A to U+202E, U+2066 to U+2069)
   - replace each of `< > : " | ? *` with `_`
   - remove spaces and dots at the end, and spaces at the start
   - if the part before the first dot is, in any case, `CON`, `PRN`, `AUX`, `NUL`, `COM1` to
     `COM9` or `LPT1` to `LPT9`, put `_` in front
   - if it is longer than 200 bytes of UTF-8, shorten the part before the extension, without cutting
     a code point, and remove spaces and dots at its end. The extension is everything from the
     last dot, if that is not the first character and it is at most 20 bytes long
   - if nothing is left, or only dots, use `file`
2. **Never overwrite.** If the name is taken, use `name (2).ext`, `name (3).ext` and so on.
3. **Write to an unfinished file first**, named `<name>.rynlink-part`, in the folder where the file
   will go. Rename it only after the SHA-256 is right.
4. **Mark it as coming from another computer:** `com.apple.quarantine` on macOS, a
   `Zone.Identifier` stream with `ZoneId=3` on Windows.
5. **Never open or run** a received file by itself.

Files go to the Downloads folder unless the user picks another one. File names, device names,
addresses and keys are private and don't go into the log. Ids, sizes, counts and error codes do.

## 9. How it feels

Both apps work the same way, each in its own look:

1. **Drag** one or more files onto the island (Rynamic) or the bar (Rynbar).
2. While the files are held over it, it opens and shows places to drop them: one for every paired
   device, with its name and whether it can be reached. Rynamic also keeps its Shelf there.
3. **Drop on a device** and the offer goes out right away. There is no second question on the
   sending side.
4. The pill says "Waiting for Alex PC", then fills up as the files go, with a way to cancel.
5. On the other computer the pill asks: who, how many files, how large, **Accept** or **Decline**.
   Nothing is accepted by a click in the first 0.6 seconds, so that a click meant for something
   else doesn't count.
6. When it is done, a click on the pill shows the file in Finder or Explorer. Rynamic also puts it on
   the Shelf, so it can be dragged on from there.

Without a paired device the place to drop says "Pair a device" and leads to the settings. Folders are
refused with "Folders can't be sent yet". If some of the things dropped are folders, the files go
and the folders are named. A device that can't be reached can still be dropped on: the app tries
its last address and says so if that fails.

## 10. Versions

The prologue contains the version, so different major versions fail in the handshake. When `v` in
the TXT record is another number, the app should say "Update Rynamic/Rynbar on the other computer"
instead of trying. Additions that an old app can ignore don't change the version.

## 11. Before it counts as done

Each app, on its own:

- every value in `rynlink-vectors.json` comes out the same
- all names in `names` of that file are cleaned as listed
- a wrong commit, an unknown key, a changed byte, a wrong length, a message over 1 MiB and a wrong
  order of messages close the connection, and nothing is stored or left behind

Together, Mac and Windows, in both directions:

- pair, send one file, several files, an empty file and one larger than 4 GiB
- pull the network during a transfer and continue it
- decline, cancel from both sides, fill the disk
- remove the pairing on one side and send again
- connect to an address typed by hand
