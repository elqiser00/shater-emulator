#!/usr/bin/env bash
# Two things in one run:
#   A. the activation screen and its refused state, opened directly so the
#      update gate cannot swallow the run
#   B. a session through the login screen against a server that answers with a
#      token, then walk whatever the app opens
set -o pipefail
APK="${1:-out/app.apk}"
mkdir -p out/logs out/screens
PKG=com.shater.parent

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
focus(){ adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r'; }
ime(){ adb shell dumpsys input_method 2>/dev/null | grep -o 'mInputShown=[a-z]*' | head -1; }
closekb(){ local i
 for i in 1 2 3; do case "$(ime)" in *mInputShown=true*) adb shell input keyevent 111; sleep 1 ;; *) return 0 ;; esac; done
 case "$(ime)" in *mInputShown=true*) adb shell input keyevent 4; sleep 1 ;; esac; }
has(){ python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" >/dev/null 2>&1; }
tapq(){ local xy; xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "  tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 echo "  no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
screen(){ local name="$1" step="$2"
  shot "$step"; dump "$step"
  { echo "== $name ($step) =="
    echo "focus: $(focus)"
    echo "--- ids on screen ---"
    python3 scripts/ui.py texts "out/logs/ui-$step.xml" 2>/dev/null | awk -F'\t' '{print $5}' | sed 's/.*\///' | grep -v '^$' | sort -u | tr '\n' ' '
    echo
    echo "--- text ---"
    cat "out/logs/texts-$step.txt" 2>/dev/null; } > "out/screens/$name.txt"
  echo "  captured $name ($step)"; }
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
typefield(){ local id="$1" val="$2" xy
  xy=$(python3 scripts/ui.py byid "out/logs/ui-$3.xml" "$id" 2>/dev/null || echo NOTFOUND)
  if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then echo "  no field $id"; return 1; fi
  adb shell input tap $xy; sleep 1
  adb shell input keyevent 123
  for i in $(seq 1 26); do adb shell input keyevent 67; done
  adb shell input text "$val"; sleep 1
  echo "  $id <- [$val]"; }
cnt(){ grep '^=== POST' /tmp/fake.log 2>/dev/null | grep -c "$1" || true; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== fake server (token on login) =="
rm -f /tmp/fake.log /tmp/fake-mode
python3 -u scripts/fakesrv8.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s -o /dev/null -w 'policy %{http_code}\n' http://127.0.0.1:8080/api/security-policy

echo "== install =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" 2>&1 | tee out/logs/install.txt
sha256sum "$APK" | tee -a out/logs/install.txt
adb shell pm clear "$PKG" >/dev/null 2>&1 || true

echo "===== A. the activation screen, opened directly ====="
adb root >/dev/null 2>&1 || true
sleep 2; adb wait-for-device
adb shell am start -n "$PKG/.OtpActivity" 2>&1 | tee out/logs/start-otp.txt
sleep 8
screen "30-otp" 30-otp
CXY=$(python3 scripts/ui.py byid "out/logs/ui-30-otp.xml" 'code' 2>/dev/null || echo NOTFOUND)
[ "$CXY" != "NOTFOUND" ] && adb shell input tap $CXY && sleep 1 && adb shell input text '123456'
sleep 1
dump 30b-typed
VXY=$(python3 scripts/ui.py byid "out/logs/ui-30b-typed.xml" 'verify' 2>/dev/null || echo NOTFOUND)
[ "$VXY" != "NOTFOUND" ] && adb shell input tap $VXY && sleep 4
screen "31-otp-refused" 31-otp-refused
echo "otp/verify POSTs: $(cnt 'otp/verify')" | tee -a out/screens/31-otp-refused.txt

echo "== and with no server at all =="
kill $SRV 2>/dev/null || true
sleep 1
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.OtpActivity" >/dev/null 2>&1
sleep 6
CXY=$(python3 scripts/ui.py byid "out/logs/ui-31-otp-refused.xml" 'code' 2>/dev/null || echo NOTFOUND)
[ "$CXY" != "NOTFOUND" ] && adb shell input tap $CXY && sleep 1 && adb shell input text '123456'
sleep 1
dump 32-typed-offline
VXY=$(python3 scripts/ui.py byid "out/logs/ui-32-typed-offline.xml" 'verify' 2>/dev/null || echo NOTFOUND)
[ "$VXY" != "NOTFOUND" ] && adb shell input tap $VXY && sleep 6
screen "33-otp-no-network" 33-otp-no-network

echo "===== B. a session through the login screen ====="
python3 -u scripts/fakesrv8.py > /tmp/fake-stdout2.log 2>&1 &
SRV2=$!
sleep 2
curl -s -o /dev/null -w 'policy again %{http_code}\n' http://127.0.0.1:8080/api/security-policy
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.LoginActivity" 2>&1 | tee out/logs/start-login.txt
sleep 6
screen "40-login" 40-login
typefield phone '${QA_PHONE:-0000000000}' 40-login || true
typefield password 'Test12345' 40-login || true
closekb
dump 40b-login-filled
LXY=$(python3 scripts/ui.py byid "out/logs/ui-40b-login-filled.xml" 'login' 2>/dev/null || echo NOTFOUND)
[ "$LXY" != "NOTFOUND" ] && adb shell input tap $LXY && sleep 10
screen "41-after-login" 41-after-login
echo "login POSTs: $(cnt 'login')" | tee -a out/screens/41-after-login.txt

echo "== walk whatever opened =="
CUR=41-after-login
for pair in "42-home:الرئيسية" "43-search:بحث" "44-map:الخريطة" "45-notifications:الإشعارات" "46-settings:الإعدادات" "47-requests:الطلبات" "48-account:حسابي"; do
  name=${pair%%:*}; label=${pair##*:}
  dump "$CUR"
  if has "$CUR" "$label"; then
    tapq "$CUR" "$label" 4; sleep 4; screen "$name" "$name"; CUR="$name"
  else
    echo "  '$label' not on $CUR" | tee -a out/logs/walk-misses.txt
  fi
done

echo "== the first card, if any =="
dump "$CUR"
FIRST=$(python3 - "out/logs/ui-$CUR.xml" <<'PYX'
import re,sys
s=open(sys.argv[1],encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'clickable="true"' not in t: continue
    b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',t)
    if not b: continue
    x1,y1,x2,y2=map(int,b.groups())
    if y1 < 250: continue
    print((x1+x2)//2,(y1+y2)//2); break
PYX
)
echo "first card at: ${FIRST:-none}" | tee -a out/logs/walk-misses.txt
[ -n "$FIRST" ] && adb shell input tap $FIRST && sleep 5 && screen "49-first-card" 49-first-card

echo "== requests =="
sleep 1
kill $SRV2 2>/dev/null || true
sleep 1
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
{ echo "total requests: $(grep -c '^=== ' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "all POSTs:"; grep '^=== POST' /tmp/fake.log 2>/dev/null || echo none; } | tee out/logs/requests.txt

echo "== index =="
{ for f in out/screens/*.txt; do echo "---- $f"; head -3 "$f"; done; } | tee out/logs/index.txt
echo "== redaction gate =="
bash scripts/redact2.sh out/logs | tee out/logs/redaction.txt
echo "== done =="
