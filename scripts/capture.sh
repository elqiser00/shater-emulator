#!/usr/bin/env bash
# Shater app screen capture on an Android emulator.
# Walks language -> permissions -> login -> registration, checks the email
# label/hint, and checks client-side phone validation (019 must be refused by
# the app itself, 010 must not be refused). For the parent app it then opens
# the national-ID screen with the debug-only qa_fake_session hook.
set -uo pipefail
APK="${1:-out/app.apk}"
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
clear_field(){ local xy="$1"; adb shell input tap $xy; sleep 1
        adb shell input keyevent 123; for i in $(seq 1 18); do adb shell input keyevent 67; done; sleep 1; }
blur(){ adb shell input keyevent 111; sleep 1; adb shell input tap 320 90; sleep 2; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 150); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done
adb shell wm size | tee out/logs/device.txt
adb shell getprop ro.build.version.release | tee -a out/logs/device.txt

echo "== install (no -g) =="
adb install -r "$APK" | tee out/logs/install.txt
PKG=$(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -iE 'shater' | head -1)
echo "package=$PKG" | tee -a out/logs/install.txt
if [ -z "$PKG" ]; then echo "FAIL: no shater package after install"; exit 1; fi

echo "== clean state =="
adb shell pm clear "$PKG" 2>&1 | tee -a out/logs/install.txt || true
adb shell pm revoke "$PKG" android.permission.CAMERA 2>&1 | tee -a out/logs/camera-perm.txt || true
echo "--- requested permissions ---" | tee -a out/logs/camera-perm.txt
adb shell dumpsys package "$PKG" | grep -i -A 22 'requested permissions' | tee -a out/logs/camera-perm.txt || true

echo "== launch =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 14
step 01-language
tap_any 01-language 'العربية' 'Arabic' || echo "no language button"
sleep 3
step 02-explainer
tap_any 02-explainer 'متابعة' 'استمرار' 'التالي' 'Continue' || echo "no continue button"
sleep 4
for i in 1 2 3 4 5; do
  step "perm-$i"
  if tapq "perm-$i" 'DENY' 3; then continue; fi
  if tapq "perm-$i" "DON'T ALLOW" 3; then continue; fi
  if tapq "perm-$i" 'ALLOW' 3; then continue; fi
  echo "no system dialog at perm-$i"; break
done

echo "== login -> registration =="
step 05-login
tap_any 05-login 'سجّل دلوقتي' 'معندكش حساب' 'حساب جديد' 'إنشاء حساب' 'تسجيل' || echo "no register entry found"
sleep 3
step 06-register
if has 06-register 'الإيميل'; then echo "OK: email label present on the registration screen"; else echo "note: no email label on the first register view"; fi
if has 06-register 'هيتبعت عليه كود التحقق'; then echo "OK: email hint 'مطلوب - هيتبعت عليه كود التحقق' present"; else echo "note: email hint text not found on the first register view"; fi
adb shell input swipe 320 1000 320 450 250; sleep 2
step 07-register-scrolled
if has 07-register-scrolled 'الإيميل'; then echo "OK: email label present after scroll"; fi
if has 07-register-scrolled 'هيتبعت عليه كود التحقق'; then echo "OK: email hint present after scroll"; fi

echo "== phone validation =="
LASTREG=07-register-scrolled
if ! has 07-register-scrolled 'موبايل' && ! has 07-register-scrolled 'تليفون'; then LASTREG=06-register; fi
PHONE=$(python3 scripts/ui.py byid "out/logs/ui-$LASTREG.xml" phone 2>/dev/null || echo NOTFOUND)
if [ "$PHONE" = "NOTFOUND" ]; then
  set -- $(python3 scripts/ui.py edittexts "out/logs/ui-$LASTREG.xml")
  PHONE="${3:-} ${4:-}"
  echo "phone field (second edittext)=$PHONE"
fi
if [ -z "${PHONE// /}" ] || [ "$PHONE" = "NOTFOUND" ]; then
  echo "FAIL: phone field not found"
else
  clear_field "$PHONE"
  adb shell input text "01912345678"
  blur
  step 10-phone-019
  if has 10-phone-019 'غير صحيح' || has 10-phone-019 'مش صح' || has 10-phone-019 'مش صحيح' || has 10-phone-019 'خطأ'; then echo "OK: the app itself refuses 019"; else echo "note: no error text visible after typing 019"; fi
  clear_field "$PHONE"
  adb shell input text "01012345678"
  blur
  step 11-phone-010
  if has 11-phone-010 'غير صحيح' || has 11-phone-010 'مش صح' || has 11-phone-010 'مش صحيح' || has 11-phone-010 'خطأ'; then echo "WARN: the app shows an error for 010 too"; else echo "OK: no error for 010"; fi
fi

echo "== national-ID screen (parent app only) =="
case "$PKG" in
  *parent*)
    adb root >/dev/null 2>&1 || true
    sleep 2
    adb wait-for-device
    adb shell pm list packages 2>/dev/null | grep -i camera | tee out/logs/camera-packages.txt || true
    adb shell am start -n "$PKG/.NidActivity" --ez qa_fake_session true 2>&1 | tee out/logs/nid-hook.txt
    sleep 8
    step 40-nid-hook
    if has 40-nid-hook 'صوّر البطاقة'; then echo "OK: nid screen with fake session"; else echo "note: nid screen not reached"; fi
    ;;
  *) echo "skipped: $PKG is not the parent app" ;;
esac

adb logcat -d -t 1200 > out/logs/logcat.txt || true
echo "== FAIL=$FAIL =="
ls -l out | head -40
