#!/usr/bin/env bash
# The activation-code screen also exists in the PARENT app (com.shater.parent
# .OtpActivity, ShOtpBoxes, ShOtpGuard, "otp/verify", "otp_code_invalid"), and
# that build is already pointed at http://10.0.2.2:8080/. So the invalid-code
# path can be exercised there while the teacher build is being rebuilt.
set -uo pipefail
APK="${1:-out/parent.apk}"
mkdir -p out/logs
PKG=com.shater.parent

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
focus(){ adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r'; }
ime(){ adb shell dumpsys input_method 2>/dev/null | grep -o 'mInputShown=[a-z]*' | head -1; }
ids(){ python3 - "out/logs/ui-$1.xml" <<'PY'
import re,sys
s=open(sys.argv[1],encoding='utf-8',errors='replace').read()
seen=[]
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    r=re.search(r'resource-id="([^"]*)"',t)
    if r and r.group(1) and r.group(1) not in seen:
        seen.append(r.group(1))
print(' | '.join(seen) if seen else 'NONE')
PY
}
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
state(){ { echo "== state: $1 =="; echo "focus: $(focus)"
  echo "--- ids on screen ---"; ids "$1"
  echo "--- id/error ---"; nodes "out/logs/ui-$1.xml" 'id/error'
  echo "--- invalid-code wording ---"
  nodes "out/logs/ui-$1.xml" 'غير صحيح'
  nodes "out/logs/ui-$1.xml" 'invalid'
  nodes "out/logs/ui-$1.xml" 'الكود'
  echo "--- full screen ---"; cat "out/logs/texts-$1.txt"; } | tee -a out/logs/otp-error-state.txt; }
srvlog(){ { echo "--- fake server log ($(wc -l < /tmp/fake.log 2>/dev/null || echo 0) lines) ---"; tail -50 /tmp/fake.log 2>/dev/null; } | tee -a out/logs/fake-log.txt; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== fake server on 8080 (rejects otp/verify) =="
rm -f /tmp/fake.log
python3 -u scripts/fakesrv.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s -o /dev/null -w 'self-check http_code=%{http_code}\n' http://127.0.0.1:8080/ | tee out/logs/fake-selfcheck.txt
curl -s "http://127.0.0.1:8080/api/otp/verify" | tee -a out/logs/fake-selfcheck.txt
echo | tee -a out/logs/fake-selfcheck.txt

echo "== install the parent routing build =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" | tee out/logs/install.txt
adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode' | head -4 | tee -a out/logs/install.txt
{ echo "--- routing string in the dex ---"
  for d in $(unzip -Z1 "$APK" 'classes*.dex'); do unzip -p "$APK" "$d" | strings | grep -oE 'http://10\.0\.2\.2:8080[^ "]{0,12}'; done | sort -u; } | tee -a out/logs/install.txt

echo "== open the activation screen of the parent app =="
adb root >/dev/null 2>&1 || true
sleep 2
adb wait-for-device
adb shell am start -n "$PKG/.OtpActivity" 2>&1 | tee out/logs/otp-start.txt
sleep 8
shot 60-otp; dump 60-otp
state 60-otp
srvlog

echo "== type 123456 and press the confirm button =="
CXY=$(center out/logs/ui-60-otp.xml "$PKG:id/code")
[ -z "$CXY" ] && CXY=$(center out/logs/ui-60-otp.xml "$PKG:id/otpCode")
if [ -n "$CXY" ]; then adb shell input tap $CXY; sleep 1; else echo "no code field found"; fi
adb shell input text '123456'
sleep 2
shot 61-typed; dump 61-typed
adb logcat -c || true
VXY=$(center out/logs/ui-61-typed.xml "$PKG:id/verify")
[ -z "$VXY" ] && VXY=$(center out/logs/ui-61-typed.xml 'تأكيد')
echo "verify center: ${VXY:-NONE}" | tee -a out/logs/verify-node.txt
if [ -n "$VXY" ]; then
  adb shell input tap $VXY; echo "tapped at $VXY" | tee -a out/logs/verify-node.txt
  sleep 0.6; shot 62-verify-plus0
  sleep 1.4; shot 63-verify-plus2
  sleep 3;   shot 64-verify-plus5
fi
dump 65-after-verify
adb logcat -d -v time > out/logs/logcat-verify.txt || true
echo "ShOtp lines:" | tee -a out/logs/otp-error-state.txt
grep 'ShOtp' out/logs/logcat-verify.txt | tee -a out/logs/otp-error-state.txt
state 65-after-verify
srvlog

echo "== second tap =="
VXY2=$(center out/logs/ui-65-after-verify.xml "$PKG:id/verify")
[ -z "$VXY2" ] && VXY2=$(center out/logs/ui-65-after-verify.xml 'تأكيد')
if [ -n "$VXY2" ]; then adb shell input tap $VXY2; echo "tapped again at $VXY2"; fi
sleep 1; shot 66-second-plus1
sleep 3; dump 67-after-second
adb logcat -d -v time > out/logs/logcat-second.txt || true
grep 'ShOtp' out/logs/logcat-second.txt | tee -a out/logs/otp-error-state.txt
state 67-after-second
srvlog

echo "== verdict (from the error field only) =="
{
  echo "--- id/error node on 65-after-verify ---"; nodes out/logs/ui-65-after-verify.xml 'id/error'
  echo "--- id/error node on 67-after-second ---"; nodes out/logs/ui-67-after-second.xml 'id/error'
  echo "--- requests seen by the fake server ---"
  echo "total: $(grep -c '^=== ' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "curl self-checks: $(grep -c 'User-Agent: curl' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "--- anything from the app (non-curl) ---"
  grep -B2 -A6 'otp' /tmp/fake.log 2>/dev/null | grep -v 'User-Agent: curl' | head -30 || true
} | tee out/logs/verdict.txt

kill $SRV 2>/dev/null || true
sleep 1
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
echo "== done =="
