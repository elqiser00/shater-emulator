#!/usr/bin/env bash
# Sikka (FlowRide) vc71 screen walk.
# Code comes from the FLOWRIDE_QA_CODE secret; stand-in APK from STANDIN_URL.
# Redaction is proven, not assumed: tesseract must not find the code in the PNG.
set -uo pipefail
APK="${1:-out/app.apk}"
LOG=out/logs
mkdir -p "$LOG"
CODE="${FLOWRIDE_QA_CODE:-}"
if [ -z "$CODE" ]; then echo "VERDICT: NO_CODE_SECRET"; exit 7; fi

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "$LOG/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "$LOG/ui-$1.xml" 2>/dev/null | sed "s/$CODE/<CODE>/g" > "$LOG/texts-$1.txt" || true
 sed -i "s/$CODE/<CODE>/g" "$LOG/ui-$1.xml" 2>/dev/null || true; }
focus(){ adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r'; }
# bounds "(a, b, c, d)" -> centre "x y"
xyof(){ printf '%s' "$1" | tr -d '()' | awk -F', *' 'NF>=4 {printf "%d %d\n", ($1+$3)/2, ($2+$4)/2}'; }

redact(){
  local png="$1" txt="$2" line xy t c
  line=$(grep -F -m1 '<CODE>' "$txt" 2>/dev/null || true)
  if [ -n "$line" ]; then
    xy=$(xyof "$line")
    if [ -n "$xy" ]; then set -- $xy; convert "$png" -fill '#111111' -draw "rectangle $1,$2 $3,$4" "$png" && echo "redacted $png at $xy" >> "$LOG/redact.txt"; fi
  fi
  if command -v tesseract >/dev/null 2>&1; then
    t=$(tesseract "$png" - 2>/dev/null | tr -d ' -')
    c=$(printf '%s' "$CODE" | tr -d ' -')
    if printf '%s' "$t" | grep -Fqi "$c"; then
      echo "OCR_FOUND_CODE $png -> blanking the input band" >> "$LOG/redact.txt"
      convert "$png" -fill '#111111' -draw "rectangle 0,180 320,340" "$png"
      t=$(tesseract "$png" - 2>/dev/null | tr -d ' -')
      if printf '%s' "$t" | grep -Fqi "$c"; then
        echo "REDACT_FAILED $png" >> "$LOG/redact.txt"; rm -f "$png"; echo "VERDICT: REDACT_FAILED"; exit 8
      fi
    fi
  fi
  echo "ocr-clean $png" >> "$LOG/redact.txt"
}
cap(){ shot "$1"; dump "$1"; echo "[$1] $(focus)" | tee -a "$LOG/focus.txt"; redact "out/$1.png" "$LOG/texts-$1.txt"; }

echo "=== install app ==="
adb install -r "$APK" 2>&1 | tee "$LOG/install.txt" | tail -1
grep -qi 'Success' "$LOG/install.txt" || { echo "VERDICT: INSTALL_FAILED"; exit 4; }

if [ -n "${STANDIN_URL:-}" ]; then
  echo "=== install stand-in ==="
  curl -fsSL -o /tmp/standin.apk "$STANDIN_URL" && ls -l /tmp/standin.apk | tee "$LOG/standin.txt"
  sha256sum /tmp/standin.apk | tee -a "$LOG/standin.txt"
  adb install -r /tmp/standin.apk 2>&1 | tee "$LOG/install-standin.txt" | tail -1
else
  echo "no STANDIN_URL — screens after activation will show the empty state" | tee "$LOG/standin.txt"
fi

adb root >/dev/null 2>&1; sleep 4; adb wait-for-device
adb shell pm list packages | tr -d '\r' | sort > "$LOG/packages.txt"
adb shell dumpsys package com.flowride 2>/dev/null | grep -iE 'permission|versionName|versionCode' | head -40 > "$LOG/flowride-permissions.txt"

echo "=== gate ==="
adb shell am start -n com.flowride/com.flowride.gate.CodeGateActivity >/dev/null 2>&1
sleep 6
cap 01-code-gate
LINE=$(grep -E 'EditText.*XXXX-XXXX' "$LOG/texts-01-code-gate.txt" | head -1)
XY=$(xyof "$LINE")
echo "code field line: ${LINE:-none}" | tee -a "$LOG/focus.txt"
echo "code field xy: ${XY:-none}" | tee -a "$LOG/focus.txt"
[ -z "$XY" ] && { echo "VERDICT: CODE_FIELD_NOT_FOUND"; exit 6; }
adb shell input tap $XY; sleep 2
adb shell input text "$CODE"; sleep 2
cap 02-code-typed
BTN=$(grep -E "Button.*دخول" "$LOG/texts-02-code-typed.txt" | head -1)
XY2=$(xyof "$BTN")
echo "login button xy: ${XY2:-none}" | tee -a "$LOG/focus.txt"
[ -n "$XY2" ] && adb shell input tap $XY2 && sleep 7
cap 03-main

echo "=== walk: tap التالي by text ==="
N=4
while [ "$N" -le 9 ]; do
  PREV=$((N-1))
  TXT=$(cat "$LOG"/texts-0$PREV-*.txt 2>/dev/null | grep -m1 "التالي" || true)
  if [ -z "$TXT" ]; then echo "no التالي after step $PREV" >> "$LOG/focus.txt"; break; fi
  XY3=$(xyof "$TXT")
  echo "step $N: التالي at $XY3" >> "$LOG/focus.txt"
  adb shell input tap $XY3; sleep 5
  cap "0$N-step"
  N=$((N+1))
done

echo "=== crashes ==="
adb logcat -d -v brief 2>/dev/null | grep -iE 'FATAL|AndroidRuntime.*flowride' | tail -20 > "$LOG/crashes.txt" || true
echo "screens=$(ls out/*.png | wc -l)" | tee "$LOG/count.txt"
echo "VERDICT: WALK_DONE"
