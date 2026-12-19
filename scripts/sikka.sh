#!/usr/bin/env bash
# Sikka (FlowRide vc71) screen walk.
# Code comes from secrets.FLOWRIDE_QA_CODE; stand-in APK from STANDIN_URL at run time.
# Every PNG is proven clean by tesseract before it is published.
set -euo pipefail
APK="${1:-out/app.apk}"
LOG=out/logs
mkdir -p "$LOG"
CODE="${FLOWRIDE_QA_CODE:-}"
if [ -z "$CODE" ]; then echo "VERDICT: NO_CODE_SECRET"; exit 7; fi

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "$LOG/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "$LOG/ui-$1.xml" 2>/dev/null > "$LOG/texts-$1.txt" || true
 sed -i "s/$CODE/<CODE>/g" "$LOG/texts-$1.txt" 2>/dev/null || true
 sed -i "s/$CODE/<CODE>/g" "$LOG/ui-$1.xml" 2>/dev/null || true; }
focus(){ adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r'; }
bounds4(){ printf '%s' "$1" | awk -F'[()]' 'NF>=3{split($2,a,", *"); if (length(a)>=4) print a[1], a[2], a[3], a[4]}'; }
centre(){ printf '%s' "$1" | awk -F'[()]' 'NF>=3{split($2,a,", *"); if (length(a)>=4) printf "%d %d\n", (a[1]+a[3])/2, (a[2]+a[4])/2}'; }
pick(){ grep -m1 -- "$1" "$2" 2>/dev/null || true; }

redact(){
  local png="$1" txt="$2" line b t c
  command -v convert >/dev/null || { echo "OCR_UNAVAILABLE: convert"; echo "OCR_UNAVAILABLE: convert" >> "$LOG/redact.txt"; exit 6; }
  command -v tesseract >/dev/null || { echo "OCR_UNAVAILABLE: tesseract"; echo "OCR_UNAVAILABLE: tesseract" >> "$LOG/redact.txt"; exit 6; }
  line=$(grep -F -m1 '<CODE>' "$txt" 2>/dev/null || true)
  if [ -n "$line" ]; then
    b=$(bounds4 "$line")
    if [ -n "$b" ]; then
      set -- $b
      if convert "$png" -fill '#111111' -draw "rectangle $1,$2 $3,$4" "$png"; then
        echo "redacted $png [$1,$2 $3,$4]" >> "$LOG/redact.txt"
      fi
    fi
  fi
  t=$(tesseract "$png" - 2>/dev/null | tr -d ' -')
  c=$(printf '%s' "$CODE" | tr -d ' -')
  if printf '%s' "$t" | grep -Fqi "$c"; then
    echo "OCR_FOUND_CODE $png -> blanking input band" >> "$LOG/redact.txt"
    convert "$png" -fill '#111111' -draw "rectangle 0,180 320,340" "$png"
    t=$(tesseract "$png" - 2>/dev/null | tr -d ' -')
    if printf '%s' "$t" | grep -Fqi "$c"; then
      echo "REDACT_FAILED $png" >> "$LOG/redact.txt"; rm -f "$png"; echo "VERDICT: REDACT_FAILED"; exit 8
    fi
  fi
  echo "ocr-clean $png" >> "$LOG/redact.txt"
}
cap(){ shot "$1"; dump "$1"; echo "[$1] $(focus)" | tee -a "$LOG/focus.txt"; echo "--- screen $1 text ---" | tee -a "$LOG/focus.txt"; sed -n '1,40p' "$LOG/texts-$1.txt" | tee -a "$LOG/focus.txt"; redact "out/$1.png" "$LOG/texts-$1.txt"; }

echo "=== install app ==="
adb install -r "$APK" 2>&1 | tee "$LOG/install.txt" | tail -1
grep -qi 'Success' "$LOG/install.txt" || { echo "VERDICT: INSTALL_FAILED"; exit 4; }

echo "=== stand-in ==="
if [ -n "${STANDIN_URL:-}" ]; then
  if curl -fsSL -o /tmp/standin.apk "$STANDIN_URL"; then
    ls -l /tmp/standin.apk | tee "$LOG/standin.txt"
    sha256sum /tmp/standin.apk | tee -a "$LOG/standin.txt"
    adb install -r /tmp/standin.apk 2>&1 | tee "$LOG/install-standin.txt" | tail -1
  else
    echo "VERDICT: STANDIN_DOWNLOAD_FAILED $STANDIN_URL" | tee "$LOG/standin.txt"; exit 5
  fi
else
  echo "no STANDIN_URL - screens after activation show the empty state" | tee "$LOG/standin.txt"
fi

adb root >/dev/null 2>&1; sleep 4; adb wait-for-device
adb shell pm list packages | tr -d '\r' | sort > "$LOG/packages.txt"
adb shell dumpsys package com.flowride 2>/dev/null | grep -iE 'permission|versionName|versionCode' | head -40 > "$LOG/flowride-permissions.txt"

echo "=== network ==="
if adb shell 'ping -c 2 -W 2 8.8.8.8' > "$LOG/network.txt" 2>&1; then
  tail -3 "$LOG/network.txt" | tee -a "$LOG/focus.txt"
else
  echo "ping failed" | tee -a "$LOG/network.txt"
  echo "VERDICT: NO_NETWORK - emulator cannot reach the internet"; exit 7
fi
HTTP=$(adb shell 'curl -s -o /dev/null -w "%{http_code}" https://elqiser.alwaysdata.net/sikka/api/v1/cards/status' 2>/dev/null | tr -d '\r')
echo "http_cards_status=${HTTP:-none}" | tee -a "$LOG/focus.txt"

echo "=== gate ===" 
adb shell am start -n com.flowride/com.flowride.gate.CodeGateActivity >/dev/null 2>&1
sleep 6
cap 01-code-gate
LINE=$(grep 'EditText' "$LOG/texts-01-code-gate.txt" 2>/dev/null | tail -1 || true)
XY=$(centre "$LINE")
echo "code field: ${LINE:-none}" | tee -a "$LOG/focus.txt"
echo "code field xy: ${XY:-none}" | tee -a "$LOG/focus.txt"
if [ -z "$XY" ]; then echo "VERDICT: CODE_FIELD_NOT_FOUND"; exit 6; fi
adb shell input tap $XY; sleep 2
adb shell input text "$CODE"; sleep 2
cap 02-code-typed
BTN=$(pick ' Button ' "$LOG/texts-02-code-typed.txt")
XY2=$(centre "$BTN")
echo "login button: ${BTN:-none}" >> "$LOG/focus.txt"
echo "login button xy: ${XY2:-none}" >> "$LOG/focus.txt"
if [ -n "$XY2" ]; then adb shell input tap $XY2; else adb shell input keyevent 66; fi
sleep 8
cap 03-after-login
adb logcat -d -v time 2>/dev/null | grep -iE 'redeem|okhttp|flowride|UnknownHost|SocketTimeout|ConnectException' | tail -40 > "$LOG/netlog.txt" || true
if focus | grep -q CodeGateActivity; then
  echo "VERDICT: GATE_REJECTED - still on CodeGateActivity after tapping the login button"
  echo "code field text after typing: $(grep 'EditText' "$LOG/texts-02-code-typed.txt" | tail -1)" >> "$LOG/focus.txt"
  echo "screens=$(ls out/*.png 2>/dev/null | wc -l)" | tee "$LOG/count.txt"
  exit 3
fi

echo "=== walk ==="
N=4
PREV=3
while [ "$N" -le 9 ]; do
  PREV=$(printf '%02d' $((N-1)))
  CUR=$(printf '%02d' "$N")
  F=$(ls "$LOG"/texts-$PREV-*.txt 2>/dev/null | head -1)
  if [ -z "$F" ]; then echo "no dump for step $PREV" >> "$LOG/focus.txt"; break; fi
  NEXT=$(grep 'TextView click=true' "$F" 2>/dev/null | awk -F'[()]' 'NF>=3{split($2,a,", *"); if (length(a)>=4) print a[1]"\t"$0}' | sort -n | head -1 | cut -f2- || true)
  if [ -z "$NEXT" ]; then echo "no clickable TextView on step $PREV" >> "$LOG/focus.txt"; break; fi
  XY3=$(centre "$NEXT")
  echo "step $CUR: tap $XY3 on ${NEXT}" >> "$LOG/focus.txt"
  BEFORE=$(focus)
  adb shell input tap $XY3
  sleep 5
  cap "$CUR-step"
  AFTER=$(focus)
  if [ "$BEFORE" = "$AFTER" ]; then echo "step $CUR: focus did not change ($AFTER)" >> "$LOG/focus.txt"; fi
  N=$((N+1))
done

echo "=== wrap ==="
adb logcat -d -v brief 2>/dev/null | grep -iE 'FATAL|AndroidRuntime' | tail -20 > "$LOG/crashes.txt" || true
echo "screens=$(ls out/*.png 2>/dev/null | wc -l)" | tee "$LOG/count.txt"
ls out/*.png 2>/dev/null | tee -a "$LOG/count.txt"
echo "VERDICT: WALK_DONE"
