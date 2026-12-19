#!/usr/bin/env bash
# v3: make the app actually SEND the referral check. No mitm, no CA, no proxy —
# the app pins elqiser.alwaysdata.net (network_security_config pin-set), so any
# interception is impossible by design. The server access log carries the UA.
set -uo pipefail
APK="${1:-out/app.apk}"
PKG=com.shater.parent
LOG=out/logs
mkdir -p "$LOG"

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "$LOG/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "$LOG/ui-$1.xml" > "$LOG/texts-$1.txt" 2>/dev/null || true; }
tapq(){ local xy; xy=$(python3 scripts/ui.py find "$LOG/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 return 1; }

echo "=== 1 ABI ==="
{
  echo "abilist: $(adb shell getprop ro.product.cpu.abilist | tr -d '\r')"
  echo "abi: $(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
} | tee "$LOG/abi.txt"
if ! grep -qE '(^|[ ,:])x86([ ,]|$)' "$LOG/abi.txt"; then echo "VERDICT: NO_32BIT_SUPPORT"; exit 3; fi
echo "proxy must be empty: [$(adb shell settings get global http_proxy | tr -d '\r')]" | tee "$LOG/proxy.txt"
adb shell settings put global http_proxy :0 >/dev/null 2>&1 || true

echo "=== 2 install ==="
adb install -r "$APK" 2>&1 | tee "$LOG/install.txt"
grep -qi 'Success' "$LOG/install.txt" || { echo "VERDICT: INSTALL_FAILED"; exit 4; }

echo "=== 2b adb root: RegisterActivity is not exported, a shell uid cannot start it ==="
adb root 2>&1 | tee "$LOG/root.txt"
sleep 4
adb wait-for-device
echo "whoami: $(adb shell whoami 2>/dev/null | tr -d '\r')" | tee -a "$LOG/root.txt"

adb logcat -c >/dev/null 2>&1 || true
adb logcat -v time > "$LOG/logcat.txt" 2>&1 &
LOGPID=$!

echo "=== 3 open the registration screen ==="
adb shell am force-stop "$PKG" >/dev/null 2>&1
adb shell am start -n "$PKG/.RegisterActivity" 2>&1 | tee "$LOG/start-register.txt"
sleep 8
shot 01-register; dump 01-register
echo "focus: $(adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r')" | tee "$LOG/focus.txt"
if ! grep -q 'com.shater.parent' "$LOG/focus.txt"; then
  echo "app not in front after am start, retrying with monkey" | tee -a "$LOG/focus.txt"
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 6
  echo "focus2: $(adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r')" | tee -a "$LOG/focus.txt"
fi
for r in 1 2 3; do
  tapq "01-register" 'ALLOW' 2 >/dev/null 2>&1 || tapq "01-register" "DON'T ALLOW" 2 >/dev/null 2>&1 || true
  dump "01b-$r"
done

echo "=== 4 scroll to the referral EditText (id/shRefCode, NOT shRefCodeLabel) ==="
TARGET=""
for s in 1 2 3 4 5; do
  dump "scroll-$s"
  LINE=$(grep -E 'EditText.*com\.shater\.parent:id/shRefCode[[:space:]]' "$LOG/texts-scroll-$s.txt" 2>/dev/null | head -1)
  echo "scroll $s editText: ${LINE:-none}" >> "$LOG/field.txt"
  if [ -n "$LINE" ]; then
    Y1=$(printf '%s' "$LINE" | sed -n 's/^(\([0-9]*\), *\([0-9]*\), *\([0-9]*\), *\([0-9]*\)).*/\2/p')
    Y2=$(printf '%s' "$LINE" | sed -n 's/^(\([0-9]*\), *\([0-9]*\), *\([0-9]*\), *\([0-9]*\)).*/\4/p')
    XY=$(printf '%s' "$LINE" | sed -n 's/^(\([0-9]*\), *\([0-9]*\), *\([0-9]*\), *\([0-9]*\)).*/\1 \2 \3 \4/p' | awk '{print int(($1+$3)/2), int(($2+$4)/2)}')
    if [ -n "$XY" ] && [ "${Y1:-9999}" -ge 0 ] && [ "${Y2:-9999}" -lt 620 ]; then
      TARGET="$XY"; echo "TARGET shRefCode EditText at $TARGET" | tee -a "$LOG/field.txt"; break
    fi
  fi
  adb shell input swipe 160 560 160 220 300; sleep 2
done
if [ -z "$TARGET" ]; then echo "VERDICT: REFERRAL_FIELD_NOT_FOUND"; shot 05-no-field; kill $LOGPID 2>/dev/null; exit 5; fi

adb shell input tap $TARGET; sleep 2
shot 02-focused; dump 02-focused
echo "focused element: $(grep -E 'EditText' "$LOG/texts-02-focused.txt" | grep -iE 'focus|shRefCode' | head -3)" | tee -a "$LOG/field.txt"
adb shell input text 'QATEST22'; sleep 2
dump 03-typed
echo "--- after typing ---" | tee -a "$LOG/field.txt"
grep -E 'shRefCode' "$LOG/texts-03-typed.txt" | tee -a "$LOG/field.txt"

echo "=== 5 move focus AWAY so shCheckRef fires (setOnFocusChangeListener) ==="
adb shell input keyevent 111; sleep 2
dump 03b-blur
NAME_XY=$(grep -E 'EditText.*com\.shater\.parent:id/name[[:space:]]' "$LOG/texts-03b-blur.txt" 2>/dev/null | head -1 | sed -n 's/^( *\([0-9]*\), *\([0-9]*\), *\([0-9]*\), *\([0-9]*\)).*/\1 \2 \3 \4/p' | awk '{print int(($1+$3)/2), int(($2+$4)/2)}')
if [ -n "$NAME_XY" ]; then echo "tapping name field at $NAME_XY to drop focus" | tee -a "$LOG/field.txt"; adb shell input tap $NAME_XY; else echo "name field not visible, using esc+back" | tee -a "$LOG/field.txt"; adb shell input keyevent 4; fi
sleep 4
shot 04-after-code; dump 04-after-code
grep -E 'shRefCode' "$LOG/texts-04-after-code.txt" | tee -a "$LOG/field.txt"
sleep 6
shot 05-final; dump 05-final
kill $LOGPID 2>/dev/null || true

echo "=== 6 did the app talk to the server? ==="
grep -iE 'referral|ShaterApp|SSLHandshake|CertPathValidator|okhttp' "$LOG/logcat.txt" 2>/dev/null | tail -25 | tee "$LOG/referral-logcat.txt"
WRONG=$(grep -icE 'غلط|غير صحيح|مش موجود' "$LOG/texts-05-final.txt" 2>/dev/null || echo 0)
FAILED=$(grep -ic 'referral check failed' "$LOG/logcat.txt" 2>/dev/null || echo 0)
echo "screen-error-hits=$WRONG logcat-failed-hits=$FAILED" | tee -a "$LOG/field.txt"
if [ "$FAILED" -gt 0 ]; then
  echo "VERDICT: REQUEST_SENT_SERVER_ANSWERED"
elif [ "$WRONG" -gt 0 ]; then
  echo "VERDICT: REQUEST_SENT_SCREEN_SHOWS_WRONG_CODE"
else
  echo "VERDICT: CODE_ENTERED_NO_SIGNAL"
fi
echo "=== screens ==="; ls -l out/*.png 2>/dev/null | wc -l
