#!/usr/bin/env bash
# Five checks on the activation screen of one APK, each with a dump:
#   1 six digits typed: no message, no red boxes
#   2 a tap with a refused code: only "الكود غير صحيح"
#   3 change one digit: the message and the red boxes go away with no tap
#   4 two quick taps: one request
#   5 five digits and a tap: "اكتب الكود المكوّن من ٦ أرقام"
set -o pipefail
APK="${1:-out/app.apk}"
mkdir -p out/logs
PKG=com.shater.parent

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
step(){ shot "$1"; dump "$1"; }
fieldval(){ python3 - "$1" "$2" <<'PYX'
import re,sys
f,q=sys.argv[1],sys.argv[2]
s=open(f,encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'resource-id="%s"'%q in t:
        v=re.search(r'text="([^"]*)"',t)
        print(v.group(1) if v else 'NONE'); sys.exit(0)
print('NOTFOUND')
PYX
}
nodeof(){ python3 - "$1" "$2" <<'PYX'
import re,sys
f,q=sys.argv[1],sys.argv[2]
s=open(f,encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'resource-id="%s"'%q in t:
        print(t); sys.exit(0)
print('NONE')
PYX
}
errstate(){ python3 - "$1" <<'PYX'
import re,sys
f=sys.argv[1]
s=open(f,encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'id/error"' in t:
        v=re.search(r'text="([^"]*)"',t)
        print("error_text=[%s]" % (v.group(1) if v else ''))
        raise SystemExit
print("error_node=absent")
PYX
}
clearcard(){ local i
 adb shell input keyevent 123
 for i in $(seq 1 10); do adb shell input keyevent 67; done
 sleep 1; }
cnt(){ grep '^=== POST' /tmp/fake.log 2>/dev/null | grep -c "$1" || true; }
postlines(){ grep '^=== POST' /tmp/fake.log 2>/dev/null || echo none; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== fake server =="
rm -f /tmp/fake.log
python3 -u scripts/fakesrv5.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s http://127.0.0.1:8080/api/security-policy | head -c 60 > out/logs/selfcheck.txt; echo >> out/logs/selfcheck.txt

echo "== install =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" 2>&1 | tee out/logs/install.txt
sha256sum "$APK" | tee -a out/logs/install.txt
adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode' | head -4 | tee -a out/logs/install.txt
adb shell pm clear "$PKG" >/dev/null 2>&1 || true

echo "== open the activation screen =="
adb root >/dev/null 2>&1 || true
sleep 2; adb wait-for-device
adb shell am start -n "$PKG/.OtpActivity" 2>&1 | tee out/logs/start.txt
sleep 8
step 01-otp
{ echo "== baseline =="; errstate out/logs/ui-01-otp.xml
  echo "code=[$(fieldval out/logs/ui-01-otp.xml "$PKG:id/code")]"
  cat out/logs/texts-01-otp.txt; } | tee out/logs/check0-baseline.txt

CODE=$(python3 scripts/ui.py byid "out/logs/ui-01-otp.xml" 'code' 2>/dev/null || echo NOTFOUND)
VER=$(python3 scripts/ui.py byid "out/logs/ui-01-otp.xml" 'verify' 2>/dev/null || echo NOTFOUND)
echo "code field: $CODE / verify: $VER" | tee -a out/logs/check0-baseline.txt

echo "== CHECK 1: six digits, no tap =="
P0=$(cnt 'otp/verify')
[ "$CODE" != "NOTFOUND" ] && adb shell input tap $CODE && sleep 1 && adb shell input text '123456'
sleep 2
step 02-typed
{ echo "== check 1 =="; errstate out/logs/ui-02-typed.xml
  echo "code=[$(fieldval out/logs/ui-02-typed.xml "$PKG:id/code")]"
  echo "otp/verify POSTs: $(cnt 'otp/verify') (was $P0)"; } | tee out/logs/check1.txt

echo "== CHECK 2: one tap with a refused code =="
P1=$(cnt 'otp/verify')
[ "$VER" != "NOTFOUND" ] && adb shell input tap $VER
sleep 4
step 03-after-tap
{ echo "== check 2 =="; errstate out/logs/ui-03-after-tap.xml
  echo "code=[$(fieldval out/logs/ui-03-after-tap.xml "$PKG:id/code")]"
  echo "otp/verify POSTs: $(cnt 'otp/verify'), before the tap: $P1"; } | tee out/logs/check2.txt

echo "== CHECK 3: change one digit, no tap =="
CODE=$(python3 scripts/ui.py byid "out/logs/ui-03-after-tap.xml" 'code' 2>/dev/null || echo NOTFOUND)
[ "$CODE" != "NOTFOUND" ] && adb shell input tap $CODE && sleep 1
adb shell input keyevent 123
adb shell input keyevent 67
sleep 1
step 03b-after-delete
{ echo "== check 3 (right after the delete, before typing the new digit) =="; errstate out/logs/ui-03b-after-delete.xml
  echo "code=[$(fieldval out/logs/ui-03b-after-delete.xml "$PKG:id/code")]"; } | tee out/logs/check3.txt
adb shell input text '7'
sleep 1
step 03c-after-new-digit
{ echo "== check 3 (after typing the new digit) =="; errstate out/logs/ui-03c-after-new-digit.xml
  echo "code=[$(fieldval out/logs/ui-03c-after-new-digit.xml "$PKG:id/code")]" | sed 's/code=.*/code=[changed, see dump]/'
  echo "otp/verify POSTs: $(cnt 'otp/verify')"; } | tee -a out/logs/check3.txt

echo "== CHECK 4: two quick taps =="
P3=$(cnt 'otp/verify')
VER=$(python3 scripts/ui.py byid "out/logs/ui-03c-after-new-digit.xml" 'verify' 2>/dev/null || echo NOTFOUND)
[ "$VER" != "NOTFOUND" ] && adb shell input tap $VER && sleep 0.4 && adb shell input tap $VER
sleep 5
step 04-double-tap
P4=$(cnt 'otp/verify')
{ echo "== check 4 =="; echo "otp/verify POSTs before: $P3, after the double tap: $P4, delta: $((P4-P3))"
  errstate out/logs/ui-04-double-tap.xml
  cat out/logs/texts-04-double-tap.txt; } | tee out/logs/check4.txt

echo "== CHECK 5: five digits and a tap =="
CODE=$(python3 scripts/ui.py byid "out/logs/ui-04-double-tap.xml" 'code' 2>/dev/null || echo NOTFOUND)
P5=$(cnt 'otp/verify')
[ "$CODE" != "NOTFOUND" ] && adb shell input tap $CODE && sleep 1 && clearcard && adb shell input text '12345'
sleep 2
step 05-five-digits
VER=$(python3 scripts/ui.py byid "out/logs/ui-05-five-digits.xml" 'verify' 2>/dev/null || echo NOTFOUND)
[ "$VER" != "NOTFOUND" ] && adb shell input tap $VER
sleep 3
step 06-after-five
P6=$(cnt 'otp/verify')
{ echo "== check 5 =="; errstate out/logs/ui-06-after-five.xml
  echo "otp/verify POSTs before: $P5, after: $P6, delta: $((P6-P5))"
  cat out/logs/texts-06-after-five.txt; } | tee out/logs/check5.txt

echo "== all requests =="
sleep 1
kill $SRV 2>/dev/null || true
sleep 1
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
{ echo "total requests: $(grep -c '^=== ' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "all POSTs:"; postlines; } | tee out/logs/requests.txt

echo "== VERDICTS =="
{ echo "1) after typing six digits: $(errstate out/logs/ui-02-typed.xml)"
  echo "2) after one tap with a refused code: $(errstate out/logs/ui-03-after-tap.xml)"
  echo "3) after deleting one digit: $(errstate out/logs/ui-03b-after-delete.xml) / after the new digit: $(errstate out/logs/ui-03c-after-new-digit.xml)"
  echo "4) double tap: $((P4-P3)) otp/verify request(s)"
  echo "5) five digits and a tap: $(errstate out/logs/ui-06-after-five.xml), $((P6-P5)) request(s)"
} | tee out/logs/verdict.txt

echo "== redaction gate =="
bash scripts/redact2.sh out/logs | tee out/logs/redaction.txt
echo "== done =="
