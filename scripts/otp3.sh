#!/usr/bin/env bash
# Teacher app OTP fix check.
# The claimed root cause: ShKeyboard.dismissOutside closed the keyboard on
# ACTION_DOWN, which re-laid the screen out and moved «تأكيد» out from under the
# finger before ACTION_UP, so onClick never fired. The fix moves the dismissal to
# ACTION_UP and adds two log lines: "ShOtp: verify tapped, digits=N" and
# "ShOtp: verify request threw <type>".
# This script taps the button twice: first with the keyboard still open (the
# exact failing case), then with the keyboard closed.
set -uo pipefail
APK="${1:-out/teacher.apk}"
mkdir -p out/logs
PKG="${TPKG:-com.shater.teacher}"

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
focus(){ adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r'; }
ime(){ adb shell dumpsys input_method 2>/dev/null | grep -o 'mInputShown=[a-z]*' | head -1; }
apid(){ adb shell pidof "$PKG" 2>/dev/null | tr -d '\r'; }
nodes(){ python3 - "$1" "$2" <<'PY'
import re,sys
f,q=sys.argv[1],sys.argv[2]
s=open(f,encoding='utf-8',errors='replace').read()
hit=0
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if q in t:
        print(t); hit+=1
if not hit: print('NONE')
PY
}
center(){ python3 - "$1" "$2" <<'PY'
import re,sys
f,q=sys.argv[1],sys.argv[2]
s=open(f,encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if ('resource-id="%s"'%q) in t or ('text="%s"'%q) in t:
        b=re.search(r'bounds="\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]"',t)
        if b:
            x1,y1,x2,y2=map(int,b.groups())
            print((x1+x2)//2,(y1+y2)//2); sys.exit(0)
print('')
PY
}
scan(){ local f="out/logs/logcat-$1.txt"
 { echo "--- scan: $1 ---"
   echo "log lines: $(wc -l < "$f" 2>/dev/null || echo 0)"
   echo "ShOtp lines: $(grep -c 'ShOtp' "$f" 2>/dev/null || true)"
   echo "--- ShOtp lines ---";      grep 'ShOtp' "$f" 2>/dev/null | head -20
   echo "--- verify tapped: $(grep -c 'verify tapped' "$f" 2>/dev/null || true)"
   echo "--- request threw: $(grep -c 'request threw' "$f" 2>/dev/null || true)"
   echo "--- app lines: $(grep -c "$PKG" "$f" 2>/dev/null || true)"
   echo "--- FATAL/Exception/ANR (excluding adb tools) ---"
   grep -nE 'FATAL|Exception|AndroidRuntime|ANR |has died|Force finishing' "$f" 2>/dev/null | grep -v 'com.android.commands' | head -20 || true
   echo "--- end ---"; } | tee -a out/logs/shot-otp-scan.txt
}
errnodes(){ { echo "--- error-looking nodes on $1 ---"
  nodes "out/logs/ui-$1.xml" 'invalid'
  nodes "out/logs/ui-$1.xml" 'خطأ'
  nodes "out/logs/ui-$1.xml" 'غير صحيح'
  nodes "out/logs/ui-$1.xml" 'مش صح'
  nodes "out/logs/ui-$1.xml" 'id/error'
  echo "--- end ---"; } | tee -a out/logs/error-nodes.txt; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done
{ echo "android $(adb shell getprop ro.build.version.release | tr -d '\r')"; adb shell wm size; } | tee out/logs/device-teacher.txt

echo "== install the fixed teacher build =="
adb install -r "$APK" | tee out/logs/install-teacher.txt
{ echo "--- versionName/versionCode ---"
  adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode|firstInstallTime|lastUpdateTime' | head -6
  echo "--- ShOtp strings in the dex ---"
  for d in $(unzip -Z1 "$APK" 'classes*.dex'); do unzip -p "$APK" "$d" | strings | grep -o 'ShOtp[^ ]\{0,40\}' || true; done | sort -u | head -20; } | tee -a out/logs/install-teacher.txt

echo "== open the activation screen =="
adb root >/dev/null 2>&1 || true
sleep 2
adb wait-for-device
adb shell am start -n "$PKG/.OtpActivity" 2>&1 | tee out/logs/otp-start.txt
sleep 8
shot 20-otp; dump 20-otp
{ echo "== 20-otp =="; echo "focus: $(focus)"; echo "pid: $(apid)"; echo "ime: $(ime)"
  echo "--- verify ---"; nodes out/logs/ui-20-otp.xml 'id/verify'
  echo "--- code ---";   nodes out/logs/ui-20-otp.xml 'id/code'; } | tee out/logs/verify-node.txt

echo "== type 123456 (keyboard stays open) =="
CXY=$(center out/logs/ui-20-otp.xml 'com.shater.teacher:id/code')
if [ -n "$CXY" ]; then adb shell input tap $CXY; sleep 1; echo "tapped code field at $CXY"; fi
adb shell input text '123456'
sleep 2
shot 21-typed; dump 21-typed
echo "ime before the first tap: $(ime)" | tee -a out/logs/verify-node.txt
{ echo "--- verify node with the keyboard open ---"; nodes out/logs/ui-21-typed.xml 'id/verify'; } | tee -a out/logs/verify-node.txt

echo "== PHASE 1: tap «تأكيد» with the keyboard open (the exact failing case) =="
adb logcat -c || true
PID_BEFORE=$(apid); echo "pid before: $PID_BEFORE" | tee -a out/logs/verify-node.txt
VXY=$(center out/logs/ui-21-typed.xml 'com.shater.teacher:id/verify')
echo "verify center: ${VXY:-NONE}" | tee -a out/logs/verify-node.txt
if [ -n "$VXY" ]; then
  adb shell input tap $VXY
  echo "tapped verify (keyboard open) at $VXY" | tee -a out/logs/verify-node.txt
  sleep 0.4; shot 22-tap-kb-open-plus0
  sleep 1.6; shot 23-tap-kb-open-plus2
  sleep 3;   shot 24-tap-kb-open-plus5
fi
dump 25-after-tap1
adb logcat -d -v time > out/logs/logcat-tap1.txt || true
{ echo "== 25-after-tap1 =="; echo "focus: $(focus)"; echo "pid: $(apid) (before $PID_BEFORE)"; echo "ime: $(ime)"
  echo "--- whole screen ---"; cat out/logs/texts-25-after-tap1.txt; } | tee out/logs/after-tap1.txt
errnodes 25-after-tap1
scan tap1

echo "== PHASE 2: close the keyboard, then tap «تأكيد» again =="
adb shell input keyevent 111; sleep 1
echo "ime after ESC: $(ime)" | tee -a out/logs/verify-node.txt
shot 26-kb-closed; dump 26-kb-closed
VXY2=$(center out/logs/ui-26-kb-closed.xml 'com.shater.teacher:id/verify')
echo "verify center (kb closed): ${VXY2:-NONE}" | tee -a out/logs/verify-node.txt
adb logcat -c || true
if [ -n "$VXY2" ]; then
  adb shell input tap $VXY2
  echo "tapped verify (keyboard closed) at $VXY2" | tee -a out/logs/verify-node.txt
  sleep 0.4; shot 27-tap-kb-closed-plus0
  sleep 2;   shot 28-tap-kb-closed-plus2
fi
sleep 3; dump 29-after-tap2
adb logcat -d -v time > out/logs/logcat-tap2.txt || true
{ echo "== 29-after-tap2 =="; echo "focus: $(focus)"; echo "pid: $(apid)"; echo "ime: $(ime)"
  echo "--- whole screen ---"; cat out/logs/texts-29-after-tap2.txt; } | tee out/logs/after-tap2.txt
errnodes 29-after-tap2
scan tap2

echo "== PHASE 3: two taps back to back (does each tap reach the handler?) =="
adb logcat -c || true
VXY3=$(center out/logs/ui-29-after-tap2.xml 'com.shater.teacher:id/verify')
if [ -n "$VXY3" ]; then
  adb shell input tap $VXY3; adb shell input tap $VXY3
  echo "tapped verify twice at $VXY3" | tee -a out/logs/verify-node.txt
fi
sleep 4; shot 30-double-tap; dump 30-double-tap
adb logcat -d -v time > out/logs/logcat-double.txt || true
{ echo "== 30-double-tap =="; echo "focus: $(focus)"; echo "--- whole screen ---"; cat out/logs/texts-30-double-tap.txt; } | tee out/logs/after-double.txt
errnodes 30-double-tap
scan double

echo "== PHASE 4: does the resend button react? (control) =="
adb logcat -c || true
RXY=$(center out/logs/ui-30-double-tap.xml 'com.shater.teacher:id/resend')
echo "resend center: ${RXY:-NONE}" | tee out/logs/resend-test.txt
if [ -n "$RXY" ]; then
  adb shell input tap $RXY; echo "tapped resend at $RXY" | tee -a out/logs/resend-test.txt
  sleep 0.5; shot 31-resend-plus0
  sleep 2;   shot 32-resend-plus2
fi
sleep 2; dump 33-after-resend
{ echo "== 33-after-resend =="; echo "focus: $(focus)"
  echo "--- resend node ---"; nodes out/logs/ui-33-after-resend.xml 'id/resend'
  echo "--- whole screen ---"; cat out/logs/texts-33-after-resend.txt; } | tee -a out/logs/resend-test.txt
adb logcat -d -v time > out/logs/logcat-resend.txt || true
scan resend

echo "== back stack =="
adb shell dumpsys activity activities 2>/dev/null | grep -E 'Hist #|mResumedActivity|mFocusedApp' | head -10 | tee out/logs/activity-stack.txt
echo "== done =="
ls -l out | head -40
