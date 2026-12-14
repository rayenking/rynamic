#!/usr/bin/env python3
"""Test client for Rynamic's app bridge (protocol v1). Sample data only.

Connects to ~/Library/Application Support/Rynamic/bridge.sock as a fake WhaRa, prints every
action Rynamic sends and answers it with {"ok": true} (or false with --fail).

Steps run in order, from the command line or typed one per line when none are given:

  notify [n]     notification "tag:demo<n>" (same n replaces the previous one)
  retract [n]    take notification n back
  unread <count> unread badge
  incoming       call-1 starts ringing (Accept / Decline)
  ongoing        call-1 in progress (Mute / End shown)
  mute / unmute  call-1 muted state
  ended          call-1 is over
  sleep <s>      wait
  quit           disconnect

Example:
  scripts/bridge-client.py notify sleep 3 notify sleep 3 retract incoming sleep 4 ongoing sleep 5 ended wait
("wait" keeps the connection open and keeps answering actions until Ctrl-C.)
"""
import datetime
import json
import os
import socket
import sys
import threading
import time

PATH = os.path.expanduser("~/Library/Application Support/Rynamic/bridge.sock")
FAIL = "--fail" in sys.argv
args = [a for a in sys.argv[1:] if a != "--fail"]

s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(PATH)
lock = threading.Lock()


def send(obj):
    with lock:
        s.sendall((json.dumps(obj) + "\n").encode())
    print(">>", obj.get("type"), {k: v for k, v in obj.items() if k not in ("type", "icon")})


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def reader():
    for line in s.makefile(encoding="utf-8"):
        msg = json.loads(line)
        print("<<", msg)
        if msg.get("type") == "action":
            if FAIL:
                send({"type": "result", "requestId": msg["requestId"], "ok": False, "error": "test failure"})
            else:
                send({"type": "result", "requestId": msg["requestId"], "ok": True})
            if msg.get("action") in ("mute", "unmute"):
                call(state["call"], muted=msg["action"] == "mute")
            elif msg.get("action") == "answer":
                call("ongoing")
            elif msg.get("action") in ("decline", "hangup"):
                call("ended")
    print("-- Rynamic closed the connection")
    os._exit(0)


state = {"call": None, "since": None, "n": 0}
SAMPLES = [("Sample Friend", "", "Hello from the bridge"),
           ("Alex Example", "Weekend Plans", "Are we still on for Saturday?"),
           ("Sample Friend", "", "Sent a photo")]


def notify(n):
    title, subtitle, body = SAMPLES[n % len(SAMPLES)]
    state["n"] += 1
    if state["n"] > 1:
        body = f"{body} ({state['n']})"
    send({"type": "notification", "id": f"tag:demo{n}", "title": title, "subtitle": subtitle,
          "body": body, "date": now(), "icon": None, "canReply": True})


def call(st, muted=False):
    if st == "incoming":
        state["since"] = None
    if st == "ongoing" and not state["since"]:
        state["since"] = now()
    state["call"] = st
    send({"type": "call", "id": "call-1", "state": st, "caller": "Sample Friend", "kind": "voice", "icon": None,
          "since": state["since"] or now(), "muted": muted,
          "canAnswer": st == "incoming", "canDecline": st == "incoming",
          "canHangUp": st == "ongoing", "canMute": st == "ongoing"})


def run(cmd, rest):
    if cmd == "notify":
        notify(int(rest[0]) if rest else 0)
    elif cmd == "retract":
        send({"type": "retract", "id": f"tag:demo{int(rest[0]) if rest else 0}"})
    elif cmd == "unread":
        send({"type": "unread", "count": int(rest[0])})
    elif cmd in ("incoming", "ongoing", "ended"):
        call(cmd)
    elif cmd in ("mute", "unmute"):
        call("ongoing", muted=cmd == "mute")
    elif cmd == "sleep":
        time.sleep(float(rest[0]))
    elif cmd == "wait":
        threading.Event().wait()
    elif cmd == "quit":
        s.close()
        sys.exit(0)
    else:
        print("unknown step:", cmd)


send({"type": "hello", "protocol": 1, "app": "WhaRa", "bundleID": "com.whara.desktop", "version": "dev",
      "capabilities": ["notify", "open", "reply", "dismiss", "unread", "call"]})
threading.Thread(target=reader, daemon=True).start()

if args:
    i = 0
    while i < len(args):
        cmd = args[i]
        takes = cmd in ("sleep", "unread") or (cmd in ("notify", "retract") and i + 1 < len(args) and args[i + 1].isdigit())
        rest = [args[i + 1]] if takes else []
        run(cmd, rest)
        i += 2 if takes else 1
    time.sleep(1)
else:
    for line in sys.stdin:
        parts = line.split()
        if parts:
            run(parts[0], parts[1:])
