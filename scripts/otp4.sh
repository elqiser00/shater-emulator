#!/usr/bin/env bash
# Teacher OTP screen against a fake server that rejects the code:
# does the app show its invalid-code message to the user?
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
errstate(){ { echo "== screen state: $1 =="
  echo "focus: $(focus)"
  echo "--- id/error ---";      nodes "out/logs/ui-$1.xml" 'id/error'
  echo "--- invalid/code msg ---"
  nodes "out/logs/ui-$1.xml" 'غير صحيح'
  nodes "out/logs/ui-$1.xml" 'مش صح'
  nodes "out/logs/ui-$1.xml" 'خطأ'
  nodes "out/logs/ui-$1.xml" 'invalid'
  echo "--- full screen ---"; cat "out/logs/texts-$1.txt"; } | tee -a out/logs/otp-error-state.txt; }
srvlog(){ { echo "--- fake server log so far ($(wc -l < /tmp/fake.log 2>/dev/null || echo 0) lines) ---"
  tail -40 /tmp/fake.log 2>/dev/null; } | tee -a out/logs/fake-log.txt; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== fake server on 8080 (rejects the code) =="
rm -f /tmp/fake.log
python3 -u scripts/fakesrv.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
echo "server pid=$SRV" | tee out/logs/fake-selfcheck.txt
curl -s -o /dev/null -w 'self-check http_code=%{http_code}\n' http://127.0.0.1:8080/ | tee -a out/logs/fake-selfcheck.txt
curl -s "http://127.0.0.1:8080/api/otp/verify" | tee -a out/logs/fake-selfcheck.txt
echo | tee -a out/logs/fake-selfcheck.txt

echo "== install =="
adb install -r "$APK" | tee out/logs/install-teacher.txt
adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode' | head -4 | tee -a out/logs/install-teacher.txt

echo "== open the activation screen =="
adb root >/dev/null 2>&1 || true
sleep 2
adb wait-for-device
adb shell am start -n "$PKG/.OtpActivity" 2>&1 | tee out/logs/otp-start.txt
sleep 8
shot 40-otp; dump 40-otp
{ echo "== 40-otp =="; echo "focus: $(focus)"; echo "ime: $(ime)"
  echo "--- verify ---"; nodes out/logs/ui-40-otp.xml 'id/verify'
  echo "--- code ---";   nodes out/logs/ui-40-otp.xml 'id/code'; } | tee out/logs/verify-node.txt
srvlog

echo "== type 123456 and press تأكيد =="
CXY=$(center out/logs/ui-40-otp.xml 'com.shater.teacher:id/code')
[ -n "$CXY" ] && adb shell input tap $CXY && sleep 1
adb shell input text '123456'
sleep 2
shot 41-typed; dump 41-typed
adb logcat -c || true
VXY=$(center out/logs/ui-41-typed.xml 'com.shater.teacher:id/verify')
echo "verify center: ${VXY:-NONE}" | tee -a out/logs/verify-node.txt
if [ -n "$VXY" ]; then
  adb shell input tap $VXY; echo "tapped verify at $VXY" | tee -a out/logs/verify-node.txt
  sleep 0.6; shot 42-verify-plus0
  sleep 1.4; shot 43-verify-plus2
  sleep 3;   shot 44-verify-plus5
fi
dump 45-after-verify
adb logcat -d -v time > out/logs/logcat-verify.txt || true
echo "ShOtp lines:" | tee -a out/logs/otp-error-state.txt
grep 'ShOtp' out/logs/logcat-verify.txt | tee -a out/logs/otp-error-state.txt
errstate 45-after-verify
srvlog

echo "== press again (does the message stay / change?) =="
VXY2=$(center out/logs/ui-45-after-verify.xml 'com.shater.teacher:id/verify')
if [ -n "$VXY2" ]; then adb shell input tap $VXY2; echo "tapped verify again at $VXY2" | tee -a out/logs/verify-node.txt; fi
sleep 1; shot 46-second-plus1
sleep 3; dump 47-after-second
adb logcat -d -v time > out/logs/logcat-second.txt || true
echo "ShOtp lines after the second tap:" | tee -a out/logs/otp-error-state.txt
grep 'ShOtp' out/logs/logcat-second.txt | tee -a out/logs/otp-error-state.txt
errstate 47-after-second
srvlog

echo "== verdict =="
if grep -qiE 'غير صحيح|مش صح|خطأ|invalid' out/logs/otp-error-state.txt; then
  echo "VERDICT: the app shows an invalid-code message to the user"
else
  echo "VERDICT: no invalid-code message on screen"
fi | tee out/logs/verdict.txt
grep -c 'verify' /tmp/fake.log | tee -a out/logs/verdict.txt

echo "== stop the server =="
kill $SRV 2>/dev/null || true
sleep 1
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
echo "== done =="
ls -l out | head -40
