#!/usr/bin/env bash
# A session through the login screen, then every screen the app opens.
# v3: the soft keyboard moved the layout under the tap, so the password went
# into the phone field ("اكتب كلمة السر"). Now the IME is disabled first, every
# tap is aimed from a dump taken right before it, and the focused field is
# checked by id before anything is typed. Nothing outside the app is captured.
set -o pipefail
APK="${1:-out/app.apk}"
mkdir -p out/logs out/screens
PKG=com.shater.parent

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
focus(){ adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r'; }
inapp(){ case "$(focus)" in *"$PKG"*) return 0 ;; *) return 1 ;; esac; }
onlogin(){ focus | grep -q LoginActivity; }
tapq(){ local xy; xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "  tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 echo "  no node '$2' on $1"; return 1; }
screen(){ local name="$1" step="$2"
  if ! inapp; then
    echo "  REFUSED $name: focus is outside the app -> $(focus)" | tee -a out/logs/walk-misses.txt
    return 1
  fi
  shot "$step"; dump "$step"
  { echo "== $name ($step) =="
    echo "focus: $(focus)"
    echo "--- ids on screen ---"
    python3 scripts/ui.py texts "out/logs/ui-$step.xml" 2>/dev/null | awk -F'\t' '{print $5}' | sed 's/.*\///' | grep -v '^$' | sort -u | tr '\n' ' '
    echo
    echo "--- text ---"
    cat "out/logs/texts-$step.txt" 2>/dev/null; } > "out/screens/$name.txt"
  echo "  captured $name ($step)"; }
fieldid(){ python3 - "out/logs/ui-$1.xml" <<'PYX'
import re,sys
s=open(sys.argv[1],encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'focused="true"' in t:
        r=re.search(r'resource-id="([^"]*)"',t)
        print(r.group(1) if r else 'none'); sys.exit(0)
print('none')
PYX
}
fieldtext(){ python3 - "out/logs/ui-$1.xml" "$2" <<'PYX'
import re,sys
s=open(sys.argv[1],encoding='utf-8',errors='replace').read()
want=sys.argv[2]
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'resource-id="com.shater.parent:id/%s"'%want in t:
        v=re.search(r'text="([^"]*)"',t)
        print(v.group(1) if v else 'EMPTY'); sys.exit(0)
print('NOTFOUND')
PYX
}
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
# aim from a dump taken right before the tap, and check the field is the one we wanted
fillfield(){ local id="$1" val="$2" step="$3" i xy f
 for i in 1 2 3 4; do
   dump "$step-$i"
   xy=$(python3 scripts/ui.py byid "out/logs/ui-$step-$i.xml" "$id" 2>/dev/null || echo NOTFOUND)
   if [ "$xy" = "NOTFOUND" ]; then echo "  no field $id (try $i)"; sleep 1; continue; fi
   adb shell input tap $xy; sleep 1
   dump "$step-$i-f"
   f=$(fieldid "$step-$i-f")
   echo "  [$id] tap $xy -> focus [$f]"
   if [ "$f" = "com.shater.parent:id/$id" ]; then
     adb shell input keyevent 123
     for k in $(seq 1 30); do adb shell input keyevent 67; done
     adb shell input text "$val"; sleep 1
     dump "$step-$i-t"
     echo "  [$id] value now: [$(fieldtext "$step-$i-t" "$id")]"
     return 0
   fi
 done
 echo "  COULD NOT FOCUS $id" | tee -a out/logs/walk-misses.txt
 return 1; }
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
    if 'com.shater.parent:id/' not in t: continue
    tx=re.search(r'text="([^"]*)"',t)
    cd=re.search(r'content-desc="([^"]*)"',t)
    label=(tx.group(1) if tx else '') or (cd.group(1) if cd else '')
    out.append("%d\t%d\t%s"%((x1+x2)//2,(y1+y2)//2,label))
print("\n".join(out))
PYX
}
at_home(){ dump "cur"; [ -n "$(navitems cur)" ]; }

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

echo "== no soft keyboard, no permission dialogs =="
{ for im in $(adb shell ime list -s 2>/dev/null | tr -d '\r'); do adb shell ime disable "$im"; echo "ime disabled: $im"; done
  for perm in android.permission.ACCESS_FINE_LOCATION android.permission.ACCESS_COARSE_LOCATION android.permission.POST_NOTIFICATIONS; do
    adb shell pm grant "$PKG" "$perm" 2>&1 | head -1; echo "grant $perm";
  done; } | tee out/logs/grants.txt
adb shell settings put secure show_ime_with_hard_keyboard 0 || true

echo "== login for a session =="
adb shell am start -n "$PKG/.LoginActivity" 2>&1 | tee out/logs/start-login.txt
sleep 6
screen "40-login" 40-login
fillfield phone '${QA_PHONE:-0000000000}' 41-phone || true
fillfield password 'Test12345' 42-pass || true
shot 43-filled; dump 43-filled
echo "phone=[$(fieldtext 43-filled phone)] password=[$(fieldtext 43-filled password)]" | tee out/logs/login.txt
LXY=$(python3 scripts/ui.py byid "out/logs/ui-43-filled.xml" 'login' 2>/dev/null || echo NOTFOUND)
echo "login button: $LXY" | tee -a out/logs/login.txt
if [ "$LXY" != "NOTFOUND" ]; then adb shell input tap $LXY; sleep 10; fi
sysdialog
echo "login POSTs: $(cnt 'login')" | tee -a out/logs/login.txt
if [ "$(cnt 'login')" = "0" ]; then
  echo "  no login POST after the tap" | tee -a out/logs/walk-misses.txt
  allow_permissions
  dump 44-retry
  LXY=$(python3 scripts/ui.py byid "out/logs/ui-44-retry.xml" 'login' 2>/dev/null || echo NOTFOUND)
  [ "$LXY" != "NOTFOUND" ] && adb shell input tap $LXY && sleep 10
  sysdialog
  echo "login POSTs after retry: $(cnt 'login')" | tee -a out/logs/login.txt
fi
allow_permissions
sleep 2

if inapp && ! onlogin; then
  screen "50-home" 50-home
else
  echo "  STILL ON THE LOGIN SCREEN: focus -> $(focus)" | tee -a out/logs/walk-misses.txt
  screen "49-login-error" 49-login-error
fi

if inapp && ! onlogin; then
  echo "== nav discovered from the live dump =="
  dump 50-home
  navitems 50-home | tee out/logs/nav-items.txt
  [ -s out/logs/nav-items.txt ] || echo "  no bottom nav found on 50-home" | tee -a out/logs/walk-misses.txt

  echo "== walk =="
  i=0
  while IFS=$'\t' read -r x y label; do
    [ -z "$x" ] && continue
    i=$((i+1)); name="5${i}-nav"
    if ! at_home; then
      adb shell input keyevent 4; sleep 2
      if ! at_home; then echo "  cannot get back to home, stopping the walk" | tee -a out/logs/walk-misses.txt; break; fi
    fi
    dump "nav-pre-$i"
    adb shell input tap $x $y; echo "  nav tap [$label] -> $x,$y"; sleep 5
    sysdialog
    screen "$name" "$name"
    echo "  nav $i = $label" >> out/logs/nav.txt
    adb shell input keyevent 4; sleep 2
  done < out/logs/nav-items.txt

  echo "== the first card on home =="
  at_home || { adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 5; allow_permissions; sleep 2; }
  dump 57-home-again
  FIRST=$(python3 - "out/logs/ui-57-home-again.xml" <<'PYX'
import re,sys
s=open(sys.argv[1],encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'clickable="true"' not in t: continue
    if 'com.shater.parent:id/' not in t: continue
    b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',t)
    if not b: continue
    x1,y1,x2,y2=map(int,b.groups())
    if y1 < 250 or y1 > 1000: continue
    print((x1+x2)//2,(y1+y2)//2); break
PYX
)
  echo "first card at: ${FIRST:-none}" | tee -a out/logs/walk-misses.txt
  [ -n "$FIRST" ] && adb shell input tap $FIRST && sleep 6 && sysdialog && screen "58-first-card" 58-first-card
fi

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
