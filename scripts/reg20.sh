#!/usr/bin/env bash
# A session through the login screen, then every screen the app opens.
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
typefield(){ local id="$1" val="$2" xy
  xy=$(python3 scripts/ui.py byid "out/logs/ui-$3.xml" "$id" 2>/dev/null || echo NOTFOUND)
  if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then echo "  no field $id"; return 1; fi
  adb shell input tap $xy; sleep 1
  adb shell input keyevent 123
  for i in $(seq 1 26); do adb shell input keyevent 67; done
  adb shell input text "$val"; sleep 1
  echo "  $id <- [$val]"; }
# the app asks for location after login; allow it so the screen underneath is reachable
allow_permissions(){ local i f
 for i in 1 2 3 4 5 6; do
   dump "perm-$i"
   if grep -q 'permission_allow_button' "out/logs/ui-perm-$i.xml" 2>/dev/null; then
     tapq "perm-$i" 'permission_allow_button' 3 || tapq "perm-$i" 'Allow' 3 || true
     sleep 3; continue
   fi
   if grep -qi 'permissioncontroller' <(focus); then
     adb shell input tap 400 900; sleep 3; continue
   fi
   return 0
 done; }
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
adb root >/dev/null 2>&1 || true
sleep 2; adb wait-for-device

echo "== login for a session =="
adb shell am start -n "$PKG/.LoginActivity" 2>&1 | tee out/logs/start-login.txt
sleep 6
screen "40-login" 40-login
typefield phone '${QA_PHONE:-0000000000}' 40-login || true
typefield password 'Test12345' 40-login || true
closekb
dump 40b-login-filled
LXY=$(python3 scripts/ui.py byid "out/logs/ui-40b-login-filled.xml" 'login' 2>/dev/null || echo NOTFOUND)
[ "$LXY" != "NOTFOUND" ] && adb shell input tap $LXY && sleep 8
echo "login POSTs: $(cnt 'login')" | tee out/logs/login.txt
allow_permissions
sleep 2
screen "50-home" 50-home

echo "== walk =="
CUR=50-home
for pair in "51-search:بحث" "52-map:الخريطة" "53-notifications:الإشعارات" "54-settings:الإعدادات" "55-requests:الطلبات" "56-account:حسابي" "57-home:الرئيسية"; do
  name=${pair%%:*}; label=${pair##*:}
  dump "$CUR"
  if has "$CUR" "$label"; then
    tapq "$CUR" "$label" 4; sleep 4; allow_permissions; screen "$name" "$name"; CUR="$name"
  else
    echo "  '$label' not on $CUR" | tee -a out/logs/walk-misses.txt
  fi
done

echo "== the first card =="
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
[ -n "$FIRST" ] && adb shell input tap $FIRST && sleep 6 && screen "58-first-card" 58-first-card

echo "== requests =="
sleep 1
kill $SRV 2>/dev/null || true
sleep 1
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
{ echo "total requests: $(grep -c '^=== ' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "all POSTs:"; grep '^=== POST' /tmp/fake.log 2>/dev/null || echo none; } | tee out/logs/requests.txt

echo "== index =="
{ for f in out/screens/*.txt; do echo "---- $f"; head -3 "$f"; done; } | tee out/logs/index.txt
echo "== redaction gate =="
bash scripts/redact2.sh out/logs | tee out/logs/redaction.txt
echo "== done =="
