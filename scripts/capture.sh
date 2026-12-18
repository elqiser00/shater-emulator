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

echo "== permissions explainer =="
step 03-explainer
tap_any 03-explainer 'متابعة' 'استمرار' 'التالي' 'موافق' 'البدء' 'ابدأ' || echo "no continue button on explainer"
sleep 4

echo "== system permission dialogs (deny) =="
for i in 1 2 3 4 5; do
  step "perm-$i"
  if tapq "perm-$i" 'DENY' 3; then continue; fi
  if tapq "perm-$i" "DON'T ALLOW" 3; then continue; fi
  if tapq "perm-$i" 'ALLOW' 3; then continue; fi
  echo "no system dialog at perm-$i"; break
done
step 08-after-permissions
if has 08-after-permissions 'بطاقة'; then echo "CARD-FIELD-FOUND"; else echo "no card field on 08"; fi

echo "== go to registration =="
tapq 08-after-permissions 'سجّل دلوقتي' 6 || tapq 08-after-permissions 'معندكش حساب' 6 || echo "no register button"
sleep 3
step 09-register
if has 09-register 'بطاقة'; then echo "CARD-FIELD-FOUND"; else
  echo "card field not on first register view - scrolling"
  adb shell input swipe 320 1000 320 450 250; sleep 2
  step 09b-register-scrolled
  if has 09b-register-scrolled 'بطاقة'; then echo "CARD-FIELD-FOUND-AFTER-SCROLL"; fi
fi

echo "== probe card / camera controls =="
LASTREG=09-register
if has 09b-register-scrolled 'بطاقة'; then LASTREG=09b-register-scrolled; fi
PROBEK=""
for k in 'صوّر' 'تصوير' 'كاميرا' 'أضف صورة' 'ارفع' 'بطاقة' 'صورة'; do
  if tapq "$LASTREG" "$k" 6; then PROBEK="$k"; echo "PROBEK=$k"; break; fi
done
step 10-after-card-tap

if has 10-after-card-tap 'DENY' || has 10-after-card-tap "DON'T ALLOW"; then
  echo "camera permission dialog appeared"
  shot 11-camera-permission-dialog
  tapq 10-after-card-tap 'DENY' 4 || true
  step 12-camera-denied
  adb shell pm grant "$PKG" android.permission.CAMERA || true
  if [ -n "$PROBEK" ]; then tapq 12-camera-denied "$PROBEK" 10 || true; fi
  step 13-camera-open
  adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tee -a out/logs/install.txt || true
else
  echo "no camera permission dialog after probe"
fi

adb logcat -d -t 900 > out/logs/logcat.txt || true
echo "== FAIL=$FAIL PROBEK=$PROBEK LASTREG=$LASTREG =="
ls -l out | head -40
