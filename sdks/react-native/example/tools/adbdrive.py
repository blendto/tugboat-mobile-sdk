#!/usr/bin/env python3
"""Measurement driver for BLE-726: drives the RN sample app on an Android device
with `adb input`, finding targets by visible text (uiautomator), so the same
script runs on the build with testIDs and the build without.

  adbdrive.py dump                 # print the current screen's nodes
  adbdrive.py run <script> [--serial S] [--pkg P]   # cold launch + script

A script is a text file, one step per line (`#` comments):
  tap <text>              tap the centre of the node with this text / content-desc
  tapat <text> <dx> <dy>  tap at an offset (px) from that node's centre
  tapxy <x> <y>
  swipe <x1> <y1> <x2> <y2> [ms]
  back
  wait <seconds>
  mark <label>            write a marker line to the step log (for the analysis)
"""
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

SERIAL = os.environ.get("ANDROID_SERIAL", "PD21ADD664007704")
PKG = "com.tugboat.rnexample"


def adb(*args, check=True):
    return subprocess.run(["adb", "-s", SERIAL, *args], capture_output=True, text=True, check=check).stdout


def nodes():
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    xml = adb("shell", "cat", "/sdcard/ui.xml")
    out = []
    for n in ET.fromstring(xml[xml.index("<hierarchy"):]).iter("node"):
        m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds"))
        x1, y1, x2, y2 = map(int, m.groups())
        out.append(dict(cls=n.get("class"), text=n.get("text"), desc=n.get("content-desc"),
                        rid=n.get("resource-id"), clickable=n.get("clickable"), box=(x1, y1, x2, y2)))
    return out


def find(text, tries=6):
    for _ in range(tries):
        for n in nodes():
            if n["text"] == text or n["desc"] == text or (n["desc"] or "").startswith(text + ", "):
                x1, y1, x2, y2 = n["box"]
                return (x1 + x2) // 2, (y1 + y2) // 2
        time.sleep(0.7)
    raise SystemExit(f"text not found on screen: {text!r}")


def tap(x, y):
    adb("shell", "input", "tap", str(x), str(y))
    time.sleep(1.0)


def run(script, log):
    adb("shell", "am", "force-stop", PKG)
    adb("shell", "monkey", "-p", PKG, "-c", "android.intent.category.LAUNCHER", "1")
    time.sleep(7)
    for line in open(script):
        line = line.split("#")[0].strip()
        if not line:
            continue
        op, _, rest = line.partition(" ")
        t0 = time.time()
        if op == "tap":
            x, y = find(rest); tap(x, y)
        elif op == "tapat":
            text, dx, dy = rest.rsplit(" ", 2)
            x, y = find(text); tap(x + int(dx), y + int(dy))
        elif op == "tapxy":
            x, y = rest.split(); tap(int(x), int(y))
        elif op == "swipe":
            a = rest.split(); adb("shell", "input", "swipe", *a); time.sleep(1.2)
        elif op == "back":
            adb("shell", "input", "keyevent", "4"); time.sleep(1.2)
        elif op == "wait":
            time.sleep(float(rest))
        elif op == "mark":
            pass
        else:
            raise SystemExit(f"bad step: {line}")
        log.write(f"{t0:.3f}\t{line}\n"); log.flush()
    time.sleep(3)
    adb("shell", "input", "keyevent", "3")  # home: backgrounds the app so the session flushes
    time.sleep(4)
    adb("shell", "am", "force-stop", PKG)
    time.sleep(2)


if __name__ == "__main__":
    a = sys.argv[1:]
    if "--serial" in a:
        i = a.index("--serial"); SERIAL = a[i + 1]; del a[i:i + 2]
    if "--pkg" in a:
        i = a.index("--pkg"); PKG = a[i + 1]; del a[i:i + 2]
    if a[0] == "dump":
        for n in nodes():
            if n["text"] or n["desc"] or n["rid"] or n["clickable"] == "true":
                print(n["cls"].split(".")[-1][:20].ljust(20), "clk=" + n["clickable"][0], (n["rid"] or "")[-24:].ljust(24),
                      repr(n["text"])[:34].ljust(34), repr(n["desc"])[:24].ljust(24), n["box"])
    elif a[0] == "run":
        run(a[1], open(a[2] if len(a) > 2 else "/dev/stdout", "w"))
