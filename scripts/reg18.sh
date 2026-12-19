#!/usr/bin/env bash
# A frame and a dump for every parent-app screen that needs no account:
# launch, permissions, login, register (empty and filled), activation code,
# a refused code, a dead network and a server that answers 503.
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
# one screen: frame + dump + the ids on it, so the name is backed by the dump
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
fill_field(){ local id="$1" val="$2" try f xy x y res pre post
 for try in 1 2 3; do
   closekb
   f="ff-$id-$try"; dump "$f"
   xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
   if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then
     echo "  $id absent (try $try), scrolling"; adb shell input swipe 360 1000 360 600 300; sleep 2; continue
   fi
   x=${xy% *}; y=${xy#* }
   case "$y" in ''|*[!0-9]*) continue;; esac
   if [ "$y" -lt 90 ] || [ "$y" -gt 1140 ]; then
     if [ "$y" -lt 90 ]; then adb shell input swipe 360 500 360 1000 300; else adb shell input swipe 360 1000 360 600 300; fi
     sleep 2; continue
   fi
   adb shell input tap $x $y; sleep 1
   adb shell input keyevent 123
   for i in $(seq 1 30); do adb shell input keyevent 67; done
   adb shell input text "$val"; sleep 1
   closekb
   post=$(fieldval "out/logs/ui-fv-$id.xml" "$PKG:id/$id" 2>/dev/null)
   echo "  $id <- [$post]"
   return 0
 done
 return 1
}
cnt(){ grep '^=== POST' /tmp/fake.log 2>/dev/null | grep -c "$1" || true; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== fake server =="
rm -f /tmp/fake.log /tmp/fake-mode
python3 -u scripts/fakesrv6.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s -o /dev/null -w 'policy %{http_code}\n' http://127.0.0.1:8080/api/security-policy | tee out/logs/selfcheck.txt

echo "== install =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" 2>&1 | tee out/logs/install.txt
sha256sum "$APK" | tee -a out/logs/install.txt
adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode' | head -4 | tee -a out/logs/install.txt
adb shell pm clear "$PKG" >/dev/null 2>&1 || true

echo "== 1. launch =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 10
screen "01-launch" 01-launch
tap_any 01-launch 'العربية' 'Arabic' >/dev/null 2>&1 || true
sleep 2

echo "== 2. permissions =="
screen "02-permissions" 02-permissions
if has 02-permissions 'الأذونات اللي التطبيق محتاجها'; then
  tap_any 02-permissions 'متابعة' 'استمرار' 'التالي' || true
  sleep 4
  for j in 1 2 3; do
    shot "02b-dialog-$j"; dump "02b-dialog-$j"
    if tapq "02b-dialog-$j" 'DENY' 3; then continue; fi
    if tapq "02b-dialog-$j" "DON'T ALLOW" 3; then continue; fi
    break
  done
  sleep 2
  screen "02c-after-permissions" 02c-after-permissions
fi

echo "== 3. login =="
if has 02c-after-permissions 'سجّل دخولك' || has 02-permissions 'سجّل دخولك' || has 01-launch 'سجّل دخولك'; then
  screen "03-login" 03-login
else
  step=02c-after-permissions; has "$step" 'دخول' && screen "03-login" "$step"
fi
F=$(for s in 03-login 02c-after-permissions 02-permissions 01-launch; do [ -f "out/logs/ui-$s.xml" ] && echo $s && break; done)
echo "current screen for the next tap: $F"

echo "== 4. register, empty =="
tap_any "$F" 'سجّل دلوقتي' 'معندكش حساب' 'حساب جديد' 'إنشاء حساب' 'تسجيل' || echo "  no register entry found"
sleep 3
screen "04-register-empty" 04-register

echo "== 5. register, filled =="
fill_field name 'QA%sTest'
fill_field phone '${QA_PHONE:-0000000000}'
fill_field email 'qa019@example.com'
fill_field username 'qa019test'
fill_field password 'Test12345'
closekb
adb shell input swipe 360 1100 360 400 300; sleep 2
dump 04c-card
CXY=$(python3 scripts/ui.py byid "out/logs/ui-04c-card.xml" 'cardNo' 2>/dev/null || echo NOTFOUND)
if [ "$CXY" != "NOTFOUND" ]; then
  adb shell input tap $CXY; sleep 1
  adb shell input keyevent 123
  for i in $(seq 1 26); do adb shell input keyevent 67; done
  adb shell input text '29001011234567'; sleep 2; closekb
fi
dump 04d-card-filled
echo "cardNo=[$(fieldval out/logs/ui-04d-card-filled.xml "$PKG:id/cardNo")]" | tee -a out/logs/card.txt
screen "05-register-filled" 05-register-filled

echo "== 6. activation code (after a submit) =="
XY=$(python3 scripts/ui.py find "out/logs/ui-05-register-filled.xml" 'إنشاء الحساب' 2>/dev/null || echo NOTFOUND)
[ "$XY" != "NOTFOUND" ] && adb shell input tap $XY && sleep 8
screen "06-otp" 06-otp
echo "otp/request POSTs: $(cnt 'otp/request')" | tee -a out/screens/06-otp.txt

echo "== 7. a refused code =="
CXY=$(python3 scripts/ui.py byid "out/logs/ui-06-otp.xml" 'code' 2>/dev/null || echo NOTFOUND)
[ "$CXY" != "NOTFOUND" ] && adb shell input tap $CXY && sleep 1 && adb shell input text '123456'
sleep 1
VXY=$(python3 scripts/ui.py byid "out/logs/ui-06-otp.xml" 'verify' 2>/dev/null || echo NOTFOUND)
[ "$VXY" != "NOTFOUND" ] && adb shell input tap $VXY && sleep 4
screen "07-otp-refused" 07-otp-refused

echo "== 8. the server answers 503 =="
echo 503 > /tmp/fake-mode
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 10
screen "08-server-503" 08-server-503
if has 08-server-503 'السيرفر عليه ضغط' || has 08-server-503 'الخدمة مش متاحة'; then
  tap_any 08-server-503 'كمّل' 'حاول تاني' >/dev/null 2>&1 || true
  sleep 4
  screen "08b-after-continue" 08b-after-continue
fi

echo "== 9. no network at all =="
rm -f /tmp/fake-mode
kill $SRV 2>/dev/null || true
sleep 1
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12
screen "09-network-down" 09-network-down
if has 09-network-down 'سجّل دخولك'; then
  tap_any 09-network-down 'سجّل دخولك' 'دخول' || true
  sleep 3
  F2=$(python3 scripts/ui.py byid "out/logs/ui-09-network-down.xml" 'phone' 2>/dev/null || echo NOTFOUND)
  [ "$F2" != "NOTFOUND" ] && adb shell input tap $F2 && sleep 1 && adb shell input text '${QA_PHONE:-0000000000}'
  P2=$(python3 scripts/ui.py byid "out/logs/ui-09-network-down.xml" 'password' 2>/dev/null || echo NOTFOUND)
  [ "$P2" != "NOTFOUND" ] && adb shell input tap $P2 && sleep 1 && adb shell input text 'Test12345'
  closekb
  dump 09b-login-filled
  B2=$(python3 scripts/ui.py find "out/logs/ui-09b-login-filled.xml" 'دخول' 2>/dev/null || echo NOTFOUND)
  [ "$B2" != "NOTFOUND" ] && adb shell input tap $B2 && sleep 6
  screen "09c-network-error" 09c-network-error
fi

echo "== index =="
{ for f in out/screens/*.txt; do echo "---- $f"; head -3 "$f"; done; } | tee out/logs/index.txt
echo "== redaction gate =="
bash scripts/redact2.sh out/logs | tee out/logs/redaction.txt
echo "== done =="
