#!/usr/bin/env bash
# Frames for the 5-complaint ticket: are the settings gear and the hamburger
# visible on the splash, login and register screens before sign-in?
# Replaces the referral capture script (still in git history) — one run, one goal.
set -uo pipefail
APK="${1:-out/app.apk}"
PKG=com.shater.parent
LOG=out/logs
mkdir -p "$LOG"

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "$LOG/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "$LOG/ui-$1.xml" > "$LOG/texts-$1.txt" 2>/dev/null || true; }
focus(){ adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r'; }

echo "=== 0 install ==="
adb install -r "$APK" 2>&1 | tee "$LOG/install.txt"
grep -qi 'Success' "$LOG/install.txt" || { echo "VERDICT: INSTALL_FAILED"; exit 4; }
adb root >/dev/null 2>&1; sleep 4; adb wait-for-device
echo "whoami: $(adb shell whoami | tr -d '\r')" | tee "$LOG/root.txt"
adb shell settings put global http_proxy :0 >/dev/null 2>&1 || true

echo "=== 1 SPLASH ==="
adb shell am force-stop "$PKG" >/dev/null 2>&1
adb shell am start -n "$PKG/.SplashActivity" 2>&1 | tee "$LOG/start-splash.txt"
sleep 3; shot 01-splash; dump 01-splash; focus | tee "$LOG/focus-splash.txt"
sleep 2; shot 01b-splash
echo "--- top region nodes (splash) ---" | tee "$LOG/top-splash.txt"
awk -F'\t' '{ if ($1 ~ /^\(/) { split($1,a,/[(),]/); if (a[3]+0 < 120) print } }' "$LOG/texts-01-splash.txt" 2>/dev/null | head -20 | tee -a "$LOG/top-splash.txt"

echo "=== 2 LOGIN ==="
adb shell am start -n "$PKG/.LoginActivity" 2>&1 | tee "$LOG/start-login.txt"
sleep 5; shot 02-login; dump 02-login; focus | tee "$LOG/focus-login.txt"
echo "--- top region nodes (login) ---" | tee "$LOG/top-login.txt"
awk -F'\t' '{ if ($1 ~ /^\(/) { split($1,a,/[(),]/); if (a[3]+0 < 120) print } }' "$LOG/texts-02-login.txt" 2>/dev/null | head -20 | tee -a "$LOG/top-login.txt"

echo "=== 3 REGISTER ==="
adb shell am start -n "$PKG/.RegisterActivity" 2>&1 | tee "$LOG/start-register.txt"
sleep 5; shot 03-register; dump 03-register; focus | tee "$LOG/focus-register.txt"
echo "--- top region nodes (register) ---" | tee "$LOG/top-register.txt"
awk -F'\t' '{ if ($1 ~ /^\(/) { split($1,a,/[(),]/); if (a[3]+0 < 120) print } }' "$LOG/texts-03-register.txt" 2>/dev/null | head -20 | tee -a "$LOG/top-register.txt"

echo "=== 4 any menu/gear id anywhere on each screen ==="
for s in 01-splash 02-login 03-register; do
  echo "[$s] $(grep -icE 'menu|gear|settings|drawer|hamburger|navigation' "$LOG/texts-$s.txt" 2>/dev/null) matching nodes"
  grep -iE 'menu|gear|settings|drawer|hamburger|navigation' "$LOG/texts-$s.txt" 2>/dev/null | head -6
done | tee "$LOG/menu-nodes.txt"

echo "VERDICT: FRAMES_CAPTURED"
ls -l out/*.png | wc -l
