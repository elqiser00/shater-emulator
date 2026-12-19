#!/usr/bin/env bash
# Teacher app: activation-code (OTP) screen checks, verified by resource ids.
set -uo pipefail
APK="${1:-out/app.apk}"
mkdir -p out/logs

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
        adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
        python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
step(){ shot "$1"; dump "$1"; echo "focus: $(adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r')"; }
has(){ python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" >/dev/null 2>&1; }
findxy(){ python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND; }
tapq(){ local xy; xy=$(findxy "$1" "$2")
        if [ "$xy" != "NOTFOUND" ] && [ -n "$xy" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
        echo "no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
verify_count(){ grep -c 'otp/verify' "out/logs/logcat-$1.txt" 2>/dev/null || echo 0; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== install =="
adb install -r "$APK" | tee out/logs/install.txt
PKG=$(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -iE 'shater' | head -1)
echo "package=$PKG" | tee -a out/logs/install.txt
[ -z "$PKG" ] && { echo "FAIL: no package"; exit 1; }

echo "== launch =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 14
step 01-launch
tap_any 01-launch 'العربية' 'Arabic' || echo "no language button"
sleep 3
step 02-after-language
tap_any 02-after-language 'متابعة' 'استمرار' 'التالي' 'Continue' || echo "no continue button"
sleep 4
for i in 1 2 3 4; do
  step "perm-$i"
  if tapq "perm-$i" 'DENY' 3; then continue; fi
  if tapq "perm-$i" "DON'T ALLOW" 3; then continue; fi
  break
done

echo "== open the activation screen =="
adb root >/dev/null 2>&1 || true
sleep 2
adb wait-for-device
adb shell am start -n "$PKG/.OtpActivity" --ez qa_fake_session true 2>&1 | tee out/logs/otp-start.txt
sleep 8
step 10-otp
if has 10-otp 'shOtpBoxes' || has 10-otp 'otp_title'; then echo "OK: activation screen opened"; else echo "note: activation screen not recognised"; fi
if has 10-otp 'otp_title'; then echo "OK: otp_title present"; fi
if has 10-otp 'otp_sub'; then echo "OK: otp_sub present"; fi
BOXN=$(grep -c 'otp_box\|OtpBox\|otpBox' "out/logs/ui-10-otp.xml" 2>/dev/null || echo 0)
echo "otp box nodes in the dump: $BOXN"

echo "== step 2: type 123456 =="
FIRST=$(findxy 10-otp 'otp_box')
if [ "$FIRST" = "NOTFOUND" ]; then FIRST=$(findxy 10-otp 'shOtpBoxes'); fi
if [ "$FIRST" != "NOTFOUND" ]; then adb shell input tap $FIRST; sleep 1; fi
adb shell input text '123456'
sleep 3
step 11-otp-filled

echo "== step 3/4: confirm with a wrong code, then confirm again =="
adb logcat -c || true
tap_any 11-otp-filled 'otp_confirm' 'تأكيد' 'تحقق' 'Confirm' 'Verify' || echo "no confirm button"
sleep 6
step 12-otp-wrong
if has 12-otp-wrong 'otp_code_invalid' || has 12-otp-wrong 'خطأ' || has 12-otp-wrong 'غلط' || has 12-otp-wrong 'غير صحيح'; then echo "OK: an invalid-code error is shown"; else echo "note: no invalid-code error visible"; fi
adb logcat -d > out/logs/logcat-first-confirm.txt || true
echo "otp/verify requests after the first confirm: $(verify_count first-confirm)"
tap_any 12-otp-wrong 'otp_confirm' 'تأكيد' 'تحقق' 'Confirm' 'Verify' || echo "no confirm button (second)"
sleep 6
step 13-otp-second
adb logcat -d > out/logs/logcat-second-confirm.txt || true
echo "otp/verify requests after the second confirm: $(verify_count second-confirm)"

echo "== step 5: resend =="
tap_any 13-otp-second 'otp_resend' 'إعادة' 'Resend' || echo "no resend button"
sleep 4
step 14-after-resend
if has 14-after-resend 'otp_resend_wait'; then echo "OK: the resend countdown state appears"; else echo "note: no otp_resend_wait state"; fi

echo "== step 6: confirm twice quickly =="
adb logcat -c || true
tap_any 14-after-resend 'otp_confirm' 'تأكيد' 'تحقق' 'Confirm' 'Verify' || echo "no confirm button (fast 1)"
tap_any 14-after-resend 'otp_confirm' 'تأكيد' 'تحقق' 'Confirm' 'Verify' || echo "no confirm button (fast 2)"
sleep 6
adb logcat -d > out/logs/logcat-fast-double.txt || true
echo "otp/verify requests after a fast double confirm: $(verify_count fast-double)"

echo "== step 7: backspace =="
adb shell input keyevent 67
sleep 2
step 15-after-backspace
grep -o 'text="[0-9]"' "out/logs/ui-15-after-backspace.xml" 2>/dev/null | tr '\n' ' ' | tee out/logs/otp-boxes-after-backspace.txt
echo

adb logcat -d -t 1500 > out/logs/logcat.txt || true
grep -c 'otp/verify' out/logs/logcat.txt | tee out/logs/otp-verify-total.txt
ls -l out | head -30
