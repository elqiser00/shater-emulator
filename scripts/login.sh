#!/usr/bin/env bash
# Log in to the Shater parent app inside the emulator.
# Credentials come from the environment (repo secrets) and are never echoed.
set -uo pipefail
U="${1:?username required}"
P="${2:?password required}"
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb pull /sdcard/ui.xml /tmp/login-ui.xml >/dev/null 2>&1
COORDS=$(python3 scripts/ui.py edittexts /tmp/login-ui.xml)
read -r U1 V1 U2 V2 <<< "$COORDS"
if [ -z "${U1:-}" ] || [ -z "${U2:-}" ]; then echo "login: fields not found"; exit 1; fi
adb shell input tap "$U1" "$V1"; sleep 1
adb shell input text "$U"
sleep 1
adb shell input tap "$U2" "$V2"; sleep 1
adb shell input text "$P"
sleep 1
adb shell input keyevent 111
BTN=$(python3 scripts/ui.py byid /tmp/login-ui.xml login || echo NOTFOUND)
if [ "$BTN" = "NOTFOUND" ]; then echo "login: login button not found"; exit 1; fi
adb shell input tap $BTN
sleep 8
adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus
