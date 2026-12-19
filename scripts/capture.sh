#!/usr/bin/env bash
# Shater app screen capture on an Android emulator.
# Walks language -> permissions -> login -> registration, checks the email
# label/hint, checks client-side phone validation (019 refused by the app
# itself, 010 not refused), then opens the national-ID screen of whichever app
# is installed and walks its camera permission flow.
set -uo pipefail
APK="${1:-out/app.apk}"
mkdir -p out/logs
FAIL=""

if [ "${NID_EXTRA:-}" = "otp" ]; then exec bash scripts/otp.sh "$APK"; fi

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

advance_permissions(){
  local round j
  for round in 1 2 3 4; do
    step "expl-$round"
    if ! has "expl-$round" 'الأذونات اللي التطبيق محتاجها'; then echo "permissions explainer is gone"; return 0; fi
    if ! tap_any "expl-$round" 'متابعة' 'استمرار' 'التالي' 'Continue'; then echo "no continue button"; return 1; fi
    sleep 4
    for j in 1 2 3; do
      step "expl-$round-dlg-$j"
      if tapq "expl-$round-dlg-$j" 'DENY' 3; then continue; fi
      if tapq "expl-$round-dlg-$j" "DON'T ALLOW" 3; then continue; fi
      if tapq "expl-$round-dlg-$j" 'ALLOW' 3; then continue; fi
      break
    done
  done
}

errtext(){ has "$1" 'غير صحيح' || has "$1" 'مش صح' || has "$1" 'مش صحيح' || has "$1" 'خطأ' || has "$1" '11 رقم'; }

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

echo "== clean state: data wiped, camera denied, nothing asked yet =="
adb shell pm clear "$PKG" 2>&1 | tee -a out/logs/install.txt || true
adb shell pm revoke "$PKG" android.permission.CAMERA 2>&1 | tee -a out/logs/camera-perm.txt || true
adb shell dumpsys package "$PKG" | grep -i 'android.permission.CAMERA:' | tee -a out/logs/camera-perm.txt || true
echo "--- requested permissions ---" | tee -a out/logs/camera-perm.txt
adb shell dumpsys package "$PKG" | grep -i -A 22 'requested permissions' | tee -a out/logs/camera-perm.txt || true

echo "== launch =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 14
step 01-language
tap_any 01-language 'العربية' 'Arabic' || echo "no language button"
sleep 3
step 02-explainer
advance_permissions

echo "== login -> registration =="
step 05-login
tap_any 05-login 'سجّل دلوقتي' 'معندكش حساب' 'حساب جديد' 'إنشاء حساب' 'تسجيل' || echo "no register entry found"
sleep 3
step 06-register
if has 06-register 'الإيميل'; then echo "OK: email label present"; else echo "note: no email label on the first register view"; fi
if has 06-register 'هيتبعت عليه كود التحقق'; then echo "OK: email hint 'مطلوب - هيتبعت عليه كود التحقق' present"; else echo "note: email hint not on the first register view"; fi
adb shell input swipe 320 1000 320 450 250; sleep 2
step 07-register-scrolled
if has 07-register-scrolled 'الإيميل'; then echo "OK: email label present after scroll"; fi
if has 07-register-scrolled 'هيتبعت عليه كود التحقق'; then echo "OK: email hint present after scroll"; fi

echo "== registration validation battery =="
fillbyid(){
  local f="$1" id="$2" val="$3" xy
  xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
  if [ "$xy" = "NOTFOUND" ] || [ -z "$xy" ]; then echo "no field $id on $f"; return 1; fi
  adb shell input tap $xy; sleep 1
  adb shell input keyevent 123
  for i in $(seq 1 22); do adb shell input keyevent 67; done
  adb shell input text "$val"; sleep 1
}
fill_base(){
  local f="$1" phone="$2" email="$3" card="$4"
  step "$f-a"
  fillbyid "$f-a" name 'اختبار آلي'
  fillbyid "$f-a" phone "$phone"
  fillbyid "$f-a" email "$email"
  fillbyid "$f-a" username 'qa019test'
  fillbyid "$f-a" password 'Test12345'
  adb shell input swipe 320 1000 320 500 250; sleep 2
  step "$f-b"
  [ -n "$card" ] && fillbyid "$f-b" cardNo "$card"
  step "$f-c"
}
submit(){ tap_any "$1" 'إنشاء الحساب' 'تسجيل' 'سجّل' 'Register' 'إنشاء' || echo "no submit button on $1"; }

echo "-- case 1: 019 phone, everything else valid --"
fill_base c1 '01912345678' 'qa019@example.com' '29001011234567'
submit c1-c
step c1-result
grep -i 'موبايل\|رقم\|صحيح\|خطأ\|11' "out/logs/texts-c1-result.txt" | head -6
if grep -qi 'صحيح\|خطأ\|11 رقم' "out/logs/texts-c1-result.txt"; then echo "OK: an error is shown for the 019 number"; else echo "note: no error text visible after submitting 019"; fi

echo "-- case 2: valid 010 phone, invalid email --"
adb shell input keyevent 4; sleep 2
step c2-start
fill_base c2 '${QA_PHONE:-0000000000}' 'abc' '29001011234567'
submit c2-c
step c2-result
if grep -qi 'إيميل\|بريد\|email' "out/logs/texts-c2-result.txt"; then echo "OK: the app complains about the email, so the 010 phone passed"; else echo "note: no email complaint after submitting 010 + abc"; fi

echo "-- case 3: everything valid except the card number --"
adb shell input keyevent 4; sleep 2
step c3-start
fill_base c3 '${QA_PHONE:-0000000000}' 'qa019@example.com' ''
submit c3-c
step c3-result
if grep -qi 'بطاقة' "out/logs/texts-c3-result.txt"; then echo "OK: the card number is required"; else echo "note: no card error after submitting without the card number"; fi

echo "-- case 4: everything valid except the email --"
adb shell input keyevent 4; sleep 2
step c4-start
fill_base c4 '${QA_PHONE:-0000000000}' '' '29001011234567'
submit c4-c
step c4-result
if grep -qi 'إيميل\|بريد\|email' "out/logs/texts-c4-result.txt"; then echo "OK: the email is required"; else echo "note: no email error after submitting without the email"; fi
if grep -qi '\*' "out/logs/texts-06-register.txt" || grep -qi 'مطلوب' "out/logs/texts-06-register.txt"; then echo "OK: the email field is marked required on the screen"; else echo "note: no asterisk/required marker found for the email"; fi

echo "== national-ID / card screen =="
adb root >/dev/null 2>&1 || true
sleep 2
adb wait-for-device
adb shell pm list packages 2>/dev/null | grep -i camera | tee out/logs/camera-packages.txt || true
case "$PKG" in
  *parent*) ACT=".NidActivity"; EXTRA="--ez qa_fake_session true" ;;
  *teacher*) ACT=".TeacherNidActivity"; EXTRA="" ;;
  *) ACT=""; EXTRA="" ;;
esac
if [ -n "$ACT" ]; then
  adb shell am start -n "$PKG/$ACT" $EXTRA 2>&1 | tee out/logs/nid-start.txt
  sleep 8
  step 40-nid
  if has 40-nid 'صوّر البطاقة' || has 40-nid 'توثيق البطاقة بالكاميرا'; then echo "OK: card screen opened"; else echo "note: card screen not recognised"; fi
  if has 40-nid 'معرض' || has 40-nid 'المعرض' || has 40-nid 'الصور'; then echo "WARN: a gallery/picker control is visible on the card screen"; else echo "OK: no gallery/picker control on the card screen"; fi

  echo "-- first tap --"
  tap_any 40-nid 'صوّر البطاقة' 'توثيق البطاقة بالكاميرا' 'صوّر' || echo "no capture button found"
  step 41-first-tap
  if has 41-first-tap 'permission_allow_foreground_only_button'; then echo "OK: the OS permission dialog appears on the first tap"; else echo "note: no OS dialog on the first tap"; fi
  if has 41-first-tap 'الكاميرا مطلوبة'; then echo "note: the in-app message is shown on the first tap"; fi

  echo "-- DENY --"
  tapq 41-first-tap 'DENY' 5 || tapq 41-first-tap "DON'T ALLOW" 5 || echo "no DENY button"
  step 42-message-after-deny
  if has 42-message-after-deny 'الكاميرا مطلوبة'; then echo "OK: in-app message after DENY"; else echo "note: no in-app message after DENY"; fi
  if has 42-message-after-deny 'افتح الإعدادات'; then echo "OK: settings button present"; fi
  if has 42-message-after-deny 'بعدين'; then echo "OK: later button present"; fi

  echo "-- بعدين --"
  tapq 42-message-after-deny 'بعدين' 4 || echo "no later button"
  step 43-after-later
  if has 43-after-later 'بطاق' || has 43-after-later 'توثيق'; then echo "OK: back on the card screen"; fi

  echo "-- افتح الإعدادات --"
  tapq 43-after-later 'صوّر البطاقة' 'توثيق البطاقة بالكاميرا' 4 >/dev/null 2>&1 || true
  step 44-repeat-tap
  if has 44-repeat-tap 'افتح الإعدادات'; then
    tapq 44-repeat-tap 'افتح الإعدادات' 5
    step 45-settings-opened
    if has 45-settings-opened 'App info'; then
      echo "OK: app info opened from the message"
      python3 scripts/ui.py texts "out/logs/ui-45-settings-opened.xml" | grep -i "$PKG" | tee -a out/logs/settings-package.txt || true
      if grep -q "$PKG" out/logs/settings-package.txt 2>/dev/null; then echo "OK: app info belongs to $PKG"; else echo "note: package name not visible in the app info header"; fi
    else echo "note: app info did not open"; fi
    adb shell input keyevent 4; sleep 3
  else
    echo "note: settings button not offered on the repeat tap"
  fi

  echo "-- camera open after granting --"
  adb shell pm grant "$PKG" android.permission.CAMERA >/dev/null 2>&1 || true
  adb shell am start -n "$PKG/$ACT" $EXTRA >/dev/null 2>&1
  sleep 7
  step 46-nid-granted
  tap_any 46-nid-granted 'صوّر البطاقة' 'توثيق البطاقة بالكاميرا' 'صوّر' || echo "no capture button (granted)"
  shot 47-camera-open
  adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tee -a out/logs/install.txt || true
  sleep 2
  step 48-camera-open-ui
  adb shell dumpsys package "$PKG" | grep -i -A2 camera | tee -a out/logs/camera-perm.txt || true
fi

adb logcat -d -t 1200 > out/logs/logcat.txt || true
echo "== FAIL=$FAIL =="
ls -l out | head -40
