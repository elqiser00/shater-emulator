#!/usr/bin/env bash
set -euo pipefail
APK="${1:-out/app.apk}"
mkdir -p out/logs

echo "== device =="
adb wait-for-device
for i in $(seq 1 150); do
  [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break
  sleep 2
done
adb shell wm size | tee out/logs/device.txt
adb shell getprop ro.build.version.release | tee -a out/logs/device.txt

echo "== install =="
adb install -r -g "$APK" | tee out/logs/install.txt

PKG=$(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -iE 'shater|elqiser' | head -1 || true)
echo "package=$PKG" | tee -a out/logs/install.txt
if [ -z "$PKG" ]; then
  echo "no package matching shater/elqiser after install" | tee -a out/logs/install.txt
  exit 1
fi

echo "== launch =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 | tee -a out/logs/install.txt
sleep 15
adb exec-out screencap -p > out/01-launch.png
adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tee -a out/logs/install.txt || true

echo "== tap and capture =="
adb shell input tap 540 1400 || true
sleep 6
adb exec-out screencap -p > out/02-after-tap.png

echo "== relaunch capture =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 8
adb exec-out screencap -p > out/03-relaunch.png

adb logcat -d -t 500 > out/logs/logcat.txt || true
ls -l out
