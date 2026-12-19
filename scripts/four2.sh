#!/usr/bin/env bash
# Four fixes in one run, each with its own evidence:
#  1. the activation-code screen shows the server's Arabic message, not the raw code
#  2. a second quick tap with the same code does not send a second request (latch),
#     and a different code still goes out
#  3. the card number is masked on the registration screen
#  4. the referral-code field starts empty
set -uo pipefail
APK="${1:-out/app.apk}"
mkdir -p out/logs
PKG=com.shater.parent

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
has(){ python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" >/dev/null 2>&1; }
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
step(){ shot "$1"; dump "$1"; echo "focus: $(focus)"; }
tapq(){ local xy; xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 echo "no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
verifys(){ grep -c 'POST /api/index.php?r=otp/verify' /tmp/fake.log 2>/dev/null || echo 0; }
advance_permissions(){ local round j
 for round in 1 2 3 4 5; do
   step "p-$round"
   if ! has "p-$round" 'الأذونات اللي التطبيق محتاجها'; then echo "permissions explainer is gone"; return 0; fi
   tap_any "p-$round" 'متابعة' 'استمرار' 'التالي' 'Continue' || { echo "no continue button"; return 1; }
   sleep 4
   for j in 1 2 3; do
     step "p-$round-dlg-$j"
     if tapq "p-$round-dlg-$j" 'DENY' 3; then continue; fi
     if tapq "p-$round-dlg-$j" "DON'T ALLOW" 3; then continue; fi
     if tapq "p-$round-dlg-$j" 'ALLOW' 3; then continue; fi
     break
   done
 done
}

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== redacting fake server on 8080 =="
rm -f /tmp/fake.log
python3 -u scripts/fakesrv2.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s -o /dev/null -w 'self-check http_code=%{http_code}\n' http://127.0.0.1:8080/ | tee out/logs/selfcheck.txt
curl -s "http://127.0.0.1:8080/api/index.php?r=otp/verify" | tee -a out/logs/selfcheck.txt
echo | tee -a out/logs/selfcheck.txt

echo "== install =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" | tee out/logs/install.txt
adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode' | head -4 | tee -a out/logs/install.txt
{ echo "--- routing string in the dex ---"
  for d in $(unzip -Z1 "$APK" 'classes*.dex'); do unzip -p "$APK" "$d" | strings | grep -oE 'http://10\.0\.2\.2:8080/?'; done | sort | uniq -c; } | tee -a out/logs/install.txt
adb shell pm clear "$PKG" >/dev/null 2>&1 || true

echo "############ checks 3 and 4: the registration screen"
# the referral field was refilled with the same code on every run; test whether
# Android's autofill service is the one writing it by turning autofill off first
{ echo "autofill before: $(adb shell settings get secure autofill_service | tr -d '\r')"
  adb shell settings put secure autofill_service null
  echo "autofill after:  $(adb shell settings get secure autofill_service | tr -d '\r')"
  echo "autofill enabled: $(adb shell settings get secure autofill_enabled | tr -d '\r')"; } | tee out/logs/autofill.txt
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12
step 01-launch
tap_any 01-launch 'العربية' 'Arabic' >/dev/null 2>&1 || true
sleep 2
advance_permissions
step 02-login
tap_any 02-login 'سجّل دلوقتي' 'معندكش حساب' 'حساب جديد' 'إنشاء حساب' 'تسجيل' || echo "no register entry"
sleep 3
step 03-register
adb shell input swipe 360 1100 360 400 300; sleep 2
step 04-register-scrolled
{ echo "=== check 3: card number field ==="
  nodes out/logs/ui-03-register.xml 'id/cardNo'
  nodes out/logs/ui-04-register-scrolled.xml 'id/cardNo'
  echo "=== check 4: referral code field ==="
  nodes out/logs/ui-03-register.xml 'id/shRefCode'
  nodes out/logs/ui-04-register-scrolled.xml 'id/shRefCode'
  echo "=== whole scrolled screen ==="
  cat out/logs/texts-04-register-scrolled.txt; } | tee out/logs/register-fields.txt
CARD=$(nodes out/logs/ui-04-register-scrolled.xml 'id/cardNo')
REF=$(nodes out/logs/ui-04-register-scrolled.xml 'id/shRefCode')
echo "---" | tee -a out/logs/register-fields.txt
case "$CARD" in
  *'password="true"'*) echo "CHECK 3: PASS - the card field is a password field (masked)" ;;
  *'text="'*) echo "CHECK 3: see the node above - masking depends on the text value" ;;
  *) echo "CHECK 3: the card field was not on screen" ;;
esac | tee -a out/logs/register-fields.txt
case "$REF" in
  *'text=""'*) echo "CHECK 4: PASS - the referral field starts empty" ;;
  'NONE'*) echo "CHECK 4: the referral field was not on screen" ;;
  *) echo "CHECK 4: FAIL - the referral field has a value (see the node)" ;;
esac | tee -a out/logs/register-fields.txt

echo "############ checks 1 and 2: the activation-code screen"
adb root >/dev/null 2>&1 || true
sleep 2
adb wait-for-device
adb shell am start -n "$PKG/.OtpActivity" 2>&1 | tee out/logs/otp-start.txt
sleep 8
step 20-otp
CXY=$(center out/logs/ui-20-otp.xml "$PKG:id/code")
[ -z "$CXY" ] && CXY=$(center out/logs/ui-20-otp.xml 'كود التحقق')
if [ -n "$CXY" ]; then adb shell input tap $CXY; sleep 1; fi
adb shell input text '123456'
sleep 2
step 21-typed

echo "-- first tap --"
adb logcat -c || true
V1=$(center out/logs/ui-21-typed.xml "$PKG:id/verify")
[ -z "$V1" ] && V1=$(center out/logs/ui-21-typed.xml 'تأكيد')
echo "verify center: ${V1:-NONE}" | tee -a out/logs/verify-node.txt
[ -n "$V1" ] && adb shell input tap $V1
sleep 1; shot 22-tap1-plus1
sleep 4; step 23-after-tap1
N1=$(verifys); echo "verify requests after tap 1: $N1" | tee -a out/logs/counts.txt
{ echo "=== check 1: what the screen shows ==="
  echo "--- id/error ---"; nodes out/logs/ui-23-after-tap1.xml 'id/error'
  echo "--- Arabic wording present? ---"; nodes out/logs/ui-23-after-tap1.xml 'غير صحيح'
  echo "--- raw code visible? ---"; nodes out/logs/ui-23-after-tap1.xml 'invalid_code'
  echo "--- whole screen ---"; cat out/logs/texts-23-after-tap1.txt; } | tee out/logs/check1.txt

echo "-- second quick tap, same code --"
V2=$(center out/logs/ui-23-after-tap1.xml "$PKG:id/verify")
[ -z "$V2" ] && V2=$(center out/logs/ui-23-after-tap1.xml 'تأكيد')
[ -n "$V2" ] && adb shell input tap $V2 && sleep 0.2 && adb shell input tap $V2
sleep 5; step 24-after-tap2
N2=$(verifys); echo "verify requests after the double tap: $N2" | tee -a out/logs/counts.txt
adb logcat -d -v time > out/logs/logcat-verify.txt || true
grep 'ShOtp\|latch\|busy' out/logs/logcat-verify.txt | head -20 | tee -a out/logs/counts.txt

echo "-- a different code must still go out --"
V3=$(center out/logs/ui-24-after-tap2.xml "$PKG:id/code")
[ -z "$V3" ] && V3=$(center out/logs/ui-24-after-tap2.xml 'كود التحقق')
if [ -n "$V3" ]; then
  adb shell input tap $V3; sleep 1
  adb shell input keyevent 123
  for i in $(seq 1 12); do adb shell input keyevent 67; done
  adb shell input text '654321'
  sleep 1
fi
step 25-other-code
V4=$(center out/logs/ui-25-other-code.xml "$PKG:id/verify")
[ -z "$V4" ] && V4=$(center out/logs/ui-25-other-code.xml 'تأكيد')
[ -n "$V4" ] && adb shell input tap $V4
sleep 1; shot 26-tap3-plus1
sleep 4; step 27-after-tap3
N3=$(verifys); echo "verify requests after a different code: $N3" | tee -a out/logs/counts.txt

{ echo "=== check 2: the latch ==="
  echo "after tap 1 (code 123456): $N1"
  echo "after a fast second tap, same code: $N2"
  echo "after a different code (654321): $N3"
  if [ "$N1" = "1" ] && [ "$N2" = "1" ] && [ "$N3" = "2" ]; then
    echo "CHECK 2: PASS - one request per code, and a new code still goes out"
  else
    echo "CHECK 2: see the numbers above"
  fi; } | tee out/logs/check2.txt

echo "== fake server log (redacted at the source) =="
srv_dump(){ { echo "--- $(date -u +%H:%M:%S) ($(wc -l < /tmp/fake.log) lines) ---"; cat /tmp/fake.log; } | tee out/logs/fake-log.txt >/dev/null; }
srv_dump
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
grep -c '^=== ' /tmp/fake.log | tee -a out/logs/counts.txt
kill $SRV 2>/dev/null || true
sleep 1

echo "== redaction gate before publishing =="
bash scripts/redact.sh out/logs | tee out/logs/redaction.txt
echo "== verdicts =="
cat out/logs/check1.txt out/logs/check2.txt out/logs/register-fields.txt out/logs/counts.txt > out/logs/summary.txt 2>/dev/null || true
grep -hE '^CHECK [0-9]|^after |verify requests' out/logs/summary.txt | tee out/logs/verdict.txt
echo "== done =="
ls -l out | head -40
