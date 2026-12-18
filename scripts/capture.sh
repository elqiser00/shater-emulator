#!/usr/bin/env bash
# Shater parent app screen capture on an Android emulator.
# Every step dumps the UI tree, screenshots it, and checks the expected text.
set -uo pipefail
APK="${1:-out/app.apk}"
PKG="${2:-com.shater.parent}"
mkdir -p out/logs
FAIL=""

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
        adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
        python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
step(){ shot "$1"; dump "$1"; echo "focus: $(adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r')"; }
has(){ python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" >/dev/null 2>&1; }
tapq(){ local xy; xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
        if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-4}"; return 0; fi
        echo "no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
fail(){ FAIL="$1"; echo "FAIL: $1"; step "zz-fail-$1"; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 150); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done
adb shell wm size | tee out/logs/device.txt
adb shell getprop ro.build.version.release | tee -a out/logs/device.txt

echo "== install (no -g: camera stays ungranted) =="
adb install -r "$APK" | tee out/logs/install.txt
echo "--- camera permission state ---" | tee out/logs/camera-perm.txt
adb shell dumpsys package "$PKG" | grep -i camera | tee -a out/logs/camera-perm.txt || true
echo "--- requested permissions ---" | tee -a out/logs/camera-perm.txt
adb shell dumpsys package "$PKG" | grep -i -A 22 'requested permissions' | tee -a out/logs/camera-perm.txt || true

echo "== first run: language, permissions explainer, system dialogs =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 14
step 01-language
tap_any 01-language 'العربية' 'Arabic' || fail language
sleep 3
step 02-explainer
tap_any 02-explainer 'متابعة' 'استمرار' 'التالي' || echo "no continue button"
sleep 4
for i in 1 2 3 4 5; do
  step "perm-$i"
  if tapq "perm-$i" 'DENY' 3; then continue; fi
  if tapq "perm-$i" "DON'T ALLOW" 3; then continue; fi
  if tapq "perm-$i" 'ALLOW' 3; then continue; fi
  echo "no system dialog at perm-$i"; break
done

echo "== FRAME 1: registration screen with the card number field =="
step 05-login
tap_any 05-login 'سجّل دلوقتي' 'معندكش حساب' || fail to-register
sleep 3
step 06-register
adb shell input swipe 320 1000 320 450 250; sleep 2
step 07-register-card
if has 07-register-card 'رقم البطاقة'; then echo "OK: card field visible on 07-register-card"; else fail card-field; fi

echo "== card (national ID) screen (NidActivity is not exported: start it as root) =="
adb root >/dev/null 2>&1 || true
sleep 3
adb wait-for-device
if [ -n "${NID_EXTRA:-}" ]; then
  adb shell am start -n "$PKG/.NidActivity" --es "${NID_EXTRA%%=*}" "${NID_EXTRA#*=}" 2>&1 | tee out/logs/nid-start.txt
else
  adb shell am start -n "$PKG/.NidActivity" 2>&1 | tee out/logs/nid-start.txt
fi
sleep 8
step 10-nid
if has 10-nid 'صوّر البطاقة'; then echo "OK: capture button present on 10-nid"; LASTNID=10-nid; else
  echo "retry with su"
  adb shell su 0 am start -n "$PKG/.NidActivity" 2>&1 | tee -a out/logs/nid-start.txt
  sleep 8
  step 10b-nid
  if has 10b-nid 'صوّر البطاقة'; then echo "OK: capture button present on 10b-nid"; LASTNID=10b-nid; else fail nid-screen; LASTNID=10-nid; fi
fi

echo "== hook: NidActivity with the debug qa_fake_session extra =="
adb root >/dev/null 2>&1 || true
sleep 2
adb wait-for-device
adb shell pm list packages 2>/dev/null | grep -i camera | tee out/logs/camera-packages.txt || true

echo "== FRAME 2: camera open (permission granted, fake session) =="
adb shell pm grant "$PKG" android.permission.CAMERA >/dev/null 2>&1 || true
adb shell am start -n "$PKG/.NidActivity" --ez qa_fake_session true 2>&1 | tee out/logs/nid-hook.txt
sleep 8
step 40-nid-hook
if has 40-nid-hook 'صوّر البطاقة'; then echo "OK: nid screen with fake session"; else fail nid-hook; fi
tapq 40-nid-hook 'صوّر البطاقة' 5 || echo "no capture tap"
shot 41-camera-open
adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tee -a out/logs/install.txt || true
sleep 2
step 42-camera-open-ui
adb shell dumpsys package "$PKG" | grep -i -A2 camera | tee -a out/logs/camera-perm.txt || true
echo "-- back out of the camera --"
adb shell input keyevent 4 || true
sleep 4
step 43-back-to-nid

echo "== FRAME 3a: in-app message after DENY =="
adb shell pm revoke "$PKG" android.permission.CAMERA >/dev/null 2>&1 || true
adb shell am start -n "$PKG/.NidActivity" --ez qa_fake_session true >/dev/null 2>&1
sleep 7
step 50-nid-for-deny
tapq 50-nid-for-deny 'صوّر البطاقة' 4 || echo "no capture tap (deny path)"
step 51-permission-dialog
tapq 51-permission-dialog 'DENY' 5 || tapq 51-permission-dialog "DON'T ALLOW" 5 || echo "no DENY button"
step 52-message-after-deny
if has 52-message-after-deny 'الكاميرا'; then echo "OK: in-app message mentions the camera"; else echo "WARN: no camera message in app"; fi
if has 52-message-after-deny 'افتح الإعدادات'; then echo "OK: settings button present"; else echo "WARN: no settings button"; fi
if has 52-message-after-deny 'بعدين'; then echo "OK: later button present"; else echo "WARN: no later button"; fi
adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tee -a out/logs/install.txt || true

echo "== FRAME 3b: tap بعدين -> back on the card screen =="
tapq 52-message-after-deny 'بعدين' 4 || echo "no later button to tap"
step 53-after-later
if has 53-after-later 'توثيق الهوية'; then echo "OK: back on the card screen"; else echo "WARN: not on the card screen after بعدين"; fi
if has 53-after-later 'مش مرفوعة'; then echo "OK: verification still incomplete"; else echo "note: status line not found"; fi

echo "== FRAME 3c: permanently denied, no new system dialog =="
adb shell pm revoke "$PKG" android.permission.CAMERA >/dev/null 2>&1 || true
tapq 53-after-later 'صوّر البطاقة' 4 || echo "no capture tap (second)"
step 54-second-dialog
if has 54-second-dialog 'permission_deny_button' || has 54-second-dialog 'DENY'; then
  echo "second system dialog shown; denying it"
  tapq 54-second-dialog 'DENY' 5 || tapq 54-second-dialog "DON'T ALLOW" 5 || true
  step 55-message-second
else
  echo "no second system dialog"
  step 55-message-second
fi
tapq 55-message-second 'بعدين' 3 || echo "no later button (second)"
step 56-back-again
tapq 56-back-again 'صوّر البطاقة' 4 || echo "no capture tap (third)"
step 57-third-tap
if has 57-third-tap 'permission_allow_foreground_only_button'; then echo "WARN: system dialog appeared on the third tap"; else echo "OK: no system dialog on the third tap"; fi
if has 57-third-tap 'الكاميرا' || has 57-third-tap 'افتح الإعدادات'; then echo "OK: in-app message shown directly (rationale path)"; else echo "WARN: no in-app message on the third tap"; fi
adb shell dumpsys package "$PKG" | grep -i -A2 camera | tee -a out/logs/camera-perm.txt || true

echo "== settings button from the message =="
tapq 57-third-tap 'افتح الإعدادات' 5 || echo "no settings button to tap"
step 58-settings-opened
if has 58-settings-opened 'App info' || has 58-settings-opened 'Permissions' || has 58-settings-opened 'permissions'; then echo "OK: app settings opened from the message"; else echo "WARN: app settings did not open"; fi
adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tee -a out/logs/install.txt || true

adb logcat -d -t 1200 > out/logs/logcat.txt || true
echo "== FAIL=$FAIL =="
ls -l out | head -40
