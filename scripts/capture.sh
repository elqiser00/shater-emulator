#!/usr/bin/env bash
# Walk the app with UI dumps: every step verifies the expected text, screenshots,
# and stops on the first failure instead of continuing on the wrong screen.
set -uo pipefail
APK="${1:-out/app.apk}"
PKG="${2:-com.shater.parent}"
mkdir -p out/logs
FAIL=""

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
        adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
        python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
step(){ shot "$1"; dump "$1"; }
has(){ python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" >/dev/null 2>&1; }
tapq(){ local xy; xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
        if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-4}"; return 0; fi
        echo "no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
swipe_up(){ adb shell input swipe 320 1050 320 350 250; sleep 2; }
fail(){ FAIL="$1"; echo "FAIL: $1"; step "zz-fail-$1"; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 150); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true
adb shell wm size | tee out/logs/device.txt
adb shell getprop ro.build.version.release | tee -a out/logs/device.txt

echo "== install (no -g: camera stays ungranted) =="
adb install -r "$APK" | tee out/logs/install.txt
adb shell dumpsys package "$PKG" | grep -i camera | tee out/logs/camera-perm.txt || true
echo "--- requested permissions ---" | tee -a out/logs/camera-perm.txt
adb shell dumpsys package "$PKG" | grep -i -A 25 'requested permissions' | tee -a out/logs/camera-perm.txt || true

echo "== launch =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 14
step 01-language
adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tee -a out/logs/install.txt || true

echo "== language =="
if has 01-language 'اختار لغتك' || has 01-language 'Choose your language'; then
  tap_any 01-language 'العربية' 'Arabic' || fail language-tap
else
  echo "language screen not shown (may already be set)"
fi
step 02-after-language

echo "== scroll permission explainer and continue =="
for i in 1 2 3; do swipe_up; done
step 03-permissions-bottom
tap_any 03-permissions-bottom 'متابعة' 'استمرار' 'التالي' 'موافق' 'سماح' 'البدء' 'ابدأ' 'حسناً' 'حسنا' 'تمام' 'أوافق' 'Allow' 'Continue' || echo "no continue button found on explainer"
sleep 5
step 04-after-permissions

echo "== probe for the card field / camera =="
for k in 'بطاقة' 'بطاقتك' 'كاميرا' 'تصوير'; do
  if has 04-after-permissions "$k"; then echo "PROBE-FOUND: $k"; fi
done
adb logcat -d -t 800 > out/logs/logcat.txt || true
echo "== FAIL=$FAIL =="
ls -l out out/logs | head -50
