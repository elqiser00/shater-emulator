#!/usr/bin/env bash
# ONE referral/check call, nothing else. Prints the device clock at the moment
# the request fires so the server access log can be matched to the second.
set -uo pipefail
APK="${1:-out/app.apk}"
PKG=com.shater.parent
LOG=out/logs
mkdir -p "$LOG"
CODE="QATEST22"

echo "=== install ==="
adb install -r "$APK" 2>&1 | tail -1 | tee "$LOG/install.txt"
adb root >/dev/null 2>&1; sleep 4; adb wait-for-device
echo "whoami=$(adb shell whoami | tr -d '\r')" | tee "$LOG/whoami.txt"
echo "proxy=[$(adb shell settings get global http_proxy | tr -d '\r')]" | tee -a "$LOG/whoami.txt"

echo "=== open register and focus the referral field ==="
adb shell am force-stop "$PKG" >/dev/null 2>&1
adb shell am start -n "$PKG/.RegisterActivity" >/dev/null 2>&1
sleep 6
adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; adb pull /sdcard/u.xml "$LOG/u1.xml" >/dev/null 2>&1
python3 scripts/ui.py texts "$LOG/u1.xml" > "$LOG/t1.txt" 2>/dev/null || true
LINE=$(grep -E 'EditText.*id/shRefCode[[:space:]]' "$LOG/t1.txt" | head -1)
N=1
while [ -z "$LINE" ] && [ "$N" -lt 5 ]; do
  adb shell input swipe 160 560 160 200 300; sleep 2
  adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; adb pull /sdcard/u.xml "$LOG/u$N.xml" >/dev/null 2>&1
  python3 scripts/ui.py texts "$LOG/u$N.xml" > "$LOG/t$N.txt" 2>/dev/null || true
  LINE=$(grep -E 'EditText.*id/shRefCode[[:space:]]' "$LOG/t$N.txt" | head -1)
  echo "scroll $N -> ${LINE:-none}" >> "$LOG/field.txt"
  N=$((N+1))
done
XY=$(printf '%s' "$LINE" | sed -n 's/^(\\([0-9]*\\), *\\([0-9]*\\), *\\([0-9]*\\), *\\([0-9]*\\)).*/\\1 \\2 \\3 \\4/p' | awk '{print int(($1+$3)/2), int(($2+$4)/2)}')
echo "field=[${XY:-NOTFOUND}]" | tee "$LOG/field.txt"
[ -z "$XY" ] && { echo "VERDICT: FIELD_NOT_FOUND"; exit 5; }
adb shell input tap $XY; sleep 2
adb shell input text "$CODE"; sleep 2

echo "=== the single request: focus leaves the field now ==="
echo "BEFORE_UTC=$(date -u +%Y-%m-%dT%H:%M:%SZ)  CAIRO=$(TZ=Africa/Cairo date +%H:%M:%S)" | tee "$LOG/timing.txt"
adb shell input keyevent 61
sleep 3
echo "AFTER_UTC=$(date -u +%Y-%m-%dT%H:%M:%SZ)   CAIRO=$(TZ=Africa/Cairo date +%H:%M:%S)" | tee -a "$LOG/timing.txt"
sleep 8
adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; adb pull /sdcard/u.xml "$LOG/u3.xml" >/dev/null 2>&1
python3 scripts/ui.py texts "$LOG/u3.xml" | sed "s/$CODE/MFJ5-****-****/g" > "$LOG/t3.txt" 2>/dev/null || true
grep -E 'shRefCode|غلط|صحيح' "$LOG/t3.txt" | tee -a "$LOG/timing.txt"
adb exec-out screencap -p > out/01-one-call.png
echo "VERDICT: ONE_CALL_DONE"
