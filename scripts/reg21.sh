#!/usr/bin/env bash
# A session through the login screen, then every screen the app opens.
# v2: the keyboard's own permission dialog used to eat the login step; every
# system dialog is now dismissed before we look for a field or a button, and
# the nav is discovered from the live dump instead of guessed labels.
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
# any system dialog (keyboard permissions, app permissions) gets out of the way
sysdialog(){ local i
 for i in 1 2 3; do
   case "$(focus)" in
     *permissioncontroller*)
       dump "sd-$i"
       if ! tapq "sd-$i" 'permission_allow_button' 3; then
         adb shell input tap 320 760; echo "  blind allow tap"; sleep 2
       fi;;
     *) return 0;;
   esac
 done; return 0; }
typefield(){ local id="$1" val="$2" xy
  sysdialog
  xy=$(python3 scripts/ui.py byid "out/logs/ui-$3.xml" "$id" 2>/dev/null || echo NOTFOUND)
  if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then echo "  no field $id"; return 1; fi
  adb shell input tap $xy; sleep 1
  sysdialog
  adb shell input keyevent 123
  for i in $(seq 1 26); do adb shell input keyevent 67; done
  adb shell input text "$val"; sleep 1
  echo "  $id <- [$val]"; }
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
navitems(){ python3 - "out/logs/ui-$1.xml" <<'PYX'
import re,sys
s=open(sys.argv[1],encoding='utf-8',errors='replace').read()
out=[]
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'clickable="true"' not in t: continue
    b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',t)
    if not b: continue
    x1,y1,x2,y2=map(int,b.groups())
    if y1 < 1040 or y2 > 1290: continue
    tx=re.search(r'text="([^"]*)"',t)
    cd=re.search(r'content-desc="([^"]*)"',t)
    label=(tx.group(1) if tx else '') or (cd.group(1) if cd else '')
    out.append("%d\t%d\t%s"%((x1+x2)//2,(y1+y2)//2,label))
print("\n".join(out))
PYX
}
at_home(){ dump "cur"; [ -n "$(navitems cur)" ]; }
home_back(){ local i
 for i in 1 2 3; do
   adb shell input keyevent 4; sleep 2; sysdialog
   if at_home; then return 0; fi
 done
 echo "  relaunching the app" | tee -a out/logs/walk-misses.txt
 adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
 sleep 5; allow_permissions; sleep 2; at_home; }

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

echo "== permissions granted up front so no dialog steals a tap =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -iE 'inputmethod|gboard|latin'); do
  adb shell pm grant "$p" android.permission.READ_CONTACTS 2>&1 | head -1
  echo "  granted contacts to $p"
done | tee out/logs/grants.txt
for perm in android.permission.ACCESS_FINE_LOCATION android.permission.ACCESS_COARSE_LOCATION android.permission.POST_NOTIFICATIONS; do
  adb shell pm grant "$PKG" "$perm" 2>&1 | head -1
done | tee -a out/logs/grants.txt

echo "== login for a session =="
adb shell am start -n "$PKG/.LoginActivity" 2>&1 | tee out/logs/start-login.txt
sleep 6
screen "40-login" 40-login
typefield phone '${QA_PHONE:-0000000000}' 40-login || true
typefield password 'Test12345' 40-login || true
closekb
shot 40b-login-filled; dump 40b-login-filled
LXY=$(python3 scripts/ui.py byid "out/logs/ui-40b-login-filled.xml" 'login' 2>/dev/null || echo NOTFOUND)
echo "login button: $LXY" | tee out/logs/login.txt
if [ "$LXY" != "NOTFOUND" ]; then adb shell input tap $LXY; sleep 10; fi
sysdialog
echo "login POSTs: $(cnt 'login')" | tee -a out/logs/login.txt
if [ "$(cnt 'login')" = "0" ]; then
  echo "  no login POST, one retry after a fresh dump" | tee -a out/logs/walk-misses.txt
  allow_permissions
  dump 40c-retry
  LXY=$(python3 scripts/ui.py byid "out/logs/ui-40c-retry.xml" 'login' 2>/dev/null || echo NOTFOUND)
  [ "$LXY" != "NOTFOUND" ] && adb shell input tap $LXY && sleep 10
  sysdialog
  echo "login POSTs after retry: $(cnt 'login')" | tee -a out/logs/login.txt
fi
allow_permissions
sleep 2
screen "50-home" 50-home

echo "== nav discovered from the live dump =="
dump 50-home
navitems 50-home | tee out/logs/nav-items.txt
if [ ! -s out/logs/nav-items.txt ]; then
  echo "  no bottom nav found on 50-home" | tee -a out/logs/walk-misses.txt
fi

echo "== walk =="
i=0
while IFS=$'\t' read -r x y label; do
  [ -z "$x" ] && continue
  i=$((i+1))
  name="5${i}-nav"
  if ! at_home; then home_back || break; fi
  dump "nav-pre-$i"
  adb shell input tap $x $y; echo "  nav tap [$label] -> $x,$y"; sleep 5
  sysdialog
  screen "$name" "$name"
  echo "  nav $i = $label" >> out/logs/nav.txt
  home_back
done < out/logs/nav-items.txt

echo "== the first card on home =="
at_home || home_back
dump 57-home-again
FIRST=$(python3 - "out/logs/ui-57-home-again.xml" <<'PYX'
import re,sys
s=open(sys.argv[1],encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'clickable="true"' not in t: continue
    b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',t)
    if not b: continue
    x1,y1,x2,y2=map(int,b.groups())
    if y1 < 250 or y1 > 1000: continue
    print((x1+x2)//2,(y1+y2)//2); break
PYX
)
echo "first card at: ${FIRST:-none}" | tee -a out/logs/walk-misses.txt
[ -n "$FIRST" ] && adb shell input tap $FIRST && sleep 6 && sysdialog && screen "58-first-card" 58-first-card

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
