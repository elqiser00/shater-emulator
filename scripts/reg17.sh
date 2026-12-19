#!/usr/bin/env bash
# Get the app past registration with a session, then walk and capture whatever
# screens it opens: the home screen, the bottom navigation and the first card.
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
fill_field(){ local id="$1" val="$2" try f xy x y
 for try in 1 2 3; do
   closekb
   f="ff-$id-$try"; dump "$f"
   xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
   if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then adb shell input swipe 360 1000 360 600 300; sleep 2; continue; fi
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
   echo "  $id <- [$(fieldval "out/logs/ui-fv-$id.xml" "$PKG:id/$id" 2>/dev/null)]"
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

echo "== fake server (accepts the registration and returns a token) =="
rm -f /tmp/fake.log /tmp/fake-mode
python3 -u scripts/fakesrv7.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s -o /dev/null -w 'policy %{http_code}\n' http://127.0.0.1:8080/api/security-policy

echo "== install =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" 2>&1 | tee out/logs/install.txt
sha256sum "$APK" | tee -a out/logs/install.txt
adb shell pm clear "$PKG" >/dev/null 2>&1 || true

echo "== register to get a session =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 10
dump 00-launch
tap_any 00-launch 'العربية' 'Arabic' >/dev/null 2>&1 || true
sleep 2
dump 01-start
if has 01-start 'الأذونات اللي التطبيق محتاجها'; then
  tap_any 01-start 'متابعة' 'استمرار' 'التالي' || true
  sleep 4
  for j in 1 2 3; do
    dump "01b-dialog-$j"
    if tapq "01b-dialog-$j" 'DENY' 3; then continue; fi
    if tapq "01b-dialog-$j" "DON'T ALLOW" 3; then continue; fi
    break
  done
fi
sleep 2; dump 02-login
tap_any 02-login 'سجّل دلوقتي' 'معندكش حساب' 'حساب جديد' 'إنشاء حساب' 'تسجيل' || echo "no register entry"
sleep 3; dump 03-register
fill_field name 'QA%sTest'
fill_field phone '${QA_PHONE:-0000000000}'
fill_field email 'qa019@example.com'
fill_field username 'qa019test'
fill_field password 'Test12345'
closekb
adb shell input swipe 360 1100 360 400 300; sleep 2
dump 04-filled
XY=$(python3 scripts/ui.py find "out/logs/ui-04-filled.xml" 'إنشاء الحساب' 2>/dev/null || echo NOTFOUND)
[ "$XY" != "NOTFOUND" ] && adb shell input tap $XY && sleep 8
dump 05-otp
CXY=$(python3 scripts/ui.py byid "out/logs/ui-05-otp.xml" 'code' 2>/dev/null || echo NOTFOUND)
[ "$CXY" != "NOTFOUND" ] && adb shell input tap $CXY && sleep 1 && adb shell input text '111111'
sleep 1
VXY=$(python3 scripts/ui.py byid "out/logs/ui-05-otp.xml" 'verify' 2>/dev/null || echo NOTFOUND)
[ "$VXY" != "NOTFOUND" ] && adb shell input tap $VXY && sleep 10
screen "10-after-verify" 10-after-verify
echo "register POSTs: $(cnt 'register')" | tee -a out/screens/10-after-verify.txt

echo "== walk the app =="
CUR=10-after-verify
for pair in "11-home:الرئيسية" "11b-search:بحث" "12-map:الخريطة" "13-notifications:الإشعارات" "14-settings:الإعدادات" "15-requests:الطلبات" "16-account:حسابي"; do
  name=${pair%%:*}; label=${pair##*:}
  dump "$CUR"
  if has "$CUR" "$label"; then
    tapq "$CUR" "$label" 4
    sleep 4
    screen "$name" "$name"
    CUR="$name"
  else
    echo "  '$label' not on $CUR" | tee -a out/logs/walk-misses.txt
  fi
done

echo "== try the first card =="
dump "$CUR"
FIRST=$(python3 - "out/logs/ui-$CUR.xml" <<'PYX'
import re,sys
s=open(sys.argv[1],encoding='utf-8',errors='replace').read()
skip={'simPick','register','toLogin','verify','resend','editEmail','exitOtp','error','root'}
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'clickable="true"' not in t: continue
    b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',t)
    if not b: continue
    x1,y1,x2,y2=map(int,b.groups())
    if y1 < 200: continue
    print((x1+x2)//2,(y1+y2)//2); break
PYX
)
echo "first card at: ${FIRST:-none}" | tee -a out/logs/walk-misses.txt
[ -n "$FIRST" ] && adb shell input tap $FIRST && sleep 5 && screen "17-teacher-page" 17-teacher-page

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
