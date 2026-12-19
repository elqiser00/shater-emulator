#!/usr/bin/env bash
# Does the referral code that appears in the field actually reach the server?
# Turns autofill off, fills the registration form, submits it to the throwaway
# server and reads the request body it captured.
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
tapq(){ local xy; xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 echo "no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
step(){ shot "$1"; dump "$1"; echo "focus: $(focus)"; }
closekb(){ local i
 for i in 1 2 3; do case "$(ime)" in *mInputShown=true*) adb shell input keyevent 111; sleep 1 ;; *) return 0 ;; esac; done
 case "$(ime)" in *mInputShown=true*) adb shell input keyevent 4; sleep 1 ;; esac; }
fillbyid(){ local f="$1" id="$2" val="$3" xy
 xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
 if [ "$xy" = "NOTFOUND" ] || [ -z "$xy" ]; then echo "no field $id on $f"; return 1; fi
 adb shell input tap $xy; sleep 1
 adb shell input keyevent 123
 for i in $(seq 1 24); do adb shell input keyevent 67; done
 if [ -n "$val" ]; then adb shell input text "$val"; sleep 1; fi; }
advance_permissions(){ local round j
 for round in 1 2 3 4 5; do
   step "p-$round"
   if ! has "p-$round" 'الأذونات اللي التطبيق محتاجها'; then return 0; fi
   tap_any "p-$round" 'متابعة' 'استمرار' 'التالي' 'Continue' || return 1
   sleep 4
   for j in 1 2 3; do
     step "p-$round-dlg-$j"
     if tapq "p-$round-dlg-$j" 'DENY' 3; then continue; fi
     if tapq "p-$round-dlg-$j" "DON'T ALLOW" 3; then continue; fi
     if tapq "p-$round-dlg-$j" 'ALLOW' 3; then continue; fi
     break
   done
 done; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== fake server =="
rm -f /tmp/fake.log
python3 -u scripts/fakesrv2.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s -o /dev/null -w 'self-check http_code=%{http_code}\n' http://127.0.0.1:8080/ | tee out/logs/selfcheck.txt

echo "== install =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" 2>&1 | tee out/logs/install.txt
adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode' | head -4 | tee -a out/logs/install.txt
adb shell pm clear "$PKG" >/dev/null 2>&1 || true

echo "== autofill off =="
{ echo "autofill before: $(adb shell settings get secure autofill_service | tr -d '\r')"
  adb shell settings put secure autofill_service null
  echo "autofill after:  $(adb shell settings get secure autofill_service | tr -d '\r')"; } | tee out/logs/autofill.txt

echo "== open the registration form =="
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
fillbyid 03-register name 'QA%sTest'
fillbyid 03-register phone '${QA_PHONE:-0000000000}'
fillbyid 03-register email 'qa019@example.com'
fillbyid 03-register username 'qa019test'
fillbyid 03-register password 'Test12345'
closekb
adb shell input swipe 360 1100 360 500 300; sleep 2
step 04-scrolled
fillbyid 04-scrolled cardNo '29001011234567'
closekb
step 05-filled
{ echo "=== the referral field right before submit ==="
  nodes out/logs/ui-05-filled.xml 'id/shRefCode'
  echo "=== the card field ==="; nodes out/logs/ui-05-filled.xml 'id/cardNo'
  echo "=== the whole form ==="; cat out/logs/texts-05-filled.txt; } | tee out/logs/before-submit.txt

echo "== submit =="
closekb
XY=$(python3 scripts/ui.py find "out/logs/ui-05-filled.xml" 'إنشاء الحساب' 2>/dev/null || echo NOTFOUND)
if [ "$XY" = "NOTFOUND" ] || [ -z "$XY" ]; then
  adb shell input swipe 360 1100 360 400 300; sleep 2
  step 06-before-submit
  XY=$(python3 scripts/ui.py find "out/logs/ui-06-before-submit.xml" 'إنشاء الحساب' 2>/dev/null || echo NOTFOUND)
fi
echo "submit at: $XY" | tee -a out/logs/before-submit.txt
[ -n "$XY" ] && [ "$XY" != "NOTFOUND" ] && adb shell input tap $XY
sleep 2; shot 07-after-submit-plus2
sleep 6; step 08-result
{ echo "=== what the screen says after submitting ==="
  nodes out/logs/ui-08-result.xml 'id/error'
  cat out/logs/texts-08-result.txt; } | tee out/logs/after-submit.txt

echo "== what the server received =="
sleep 2
kill $SRV 2>/dev/null || true
sleep 1
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
{ echo "=== every request line ==="; grep '^=== ' /tmp/fake.log
  echo "=== every body ==="; grep 'BODY' /tmp/fake.log
  echo "=== register requests ==="; grep -c 'register' /tmp/fake.log; } | tee out/logs/requests.txt

echo "== verdict =="
{ echo "--- referral field before submit ---"; grep -A1 'id/shRefCode' out/logs/before-submit.txt | head -3
  echo "--- request bodies that reached the server ---"; grep 'BODY' out/logs/requests.txt
  if grep -q 'ZQPRWJBT' out/logs/requests.txt; then
    echo "VERDICT: the referral code ZQPRWJBT WAS sent to the server"
  elif grep -qi '"ref' out/logs/requests.txt; then
    echo "VERDICT: a ref field was sent, but not the prefilled code - read the bodies"
  elif grep -qi 'register' out/logs/requests.txt; then
    echo "VERDICT: a register request was sent and it carried no referral code"
  else
    echo "VERDICT: no register request reached the server - nothing was sent"
  fi; } | tee out/logs/verdict.txt

echo "== redaction gate =="
bash scripts/redact2.sh out/logs | tee out/logs/redaction.txt
echo "== done =="
