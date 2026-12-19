#!/usr/bin/env bash
# Registration screen, one field at a time, with the keyboard closed before every
# tap so the coordinates come from the layout that is actually on screen. Each
# field is read back from the dump after typing. The submit verdict is counted
# from the fake server's own log, never from anything this script prints.
set -o pipefail
APK="${1:-out/app.apk}"
mkdir -p out/logs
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
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 echo "no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
step(){ shot "$1"; dump "$1"; echo "focus: $(focus)"; }
gate(){ local f="$1"
 if has "$f" 'السيرفر عليه ضغط' || has "$f" 'الخدمة مش متاحة'; then
   echo "policy gate on $f - tapping كمّل"
   tapq "$f" 'كمّل' 5 || tapq "$f" 'حاول تاني' 5 || true
   sleep 3; step "$f-aftergate"; return 0
 fi
 return 1; }
fieldval(){ python3 - "$1" "$2" <<'PY'
import re,sys
f,q=sys.argv[1],sys.argv[2]
s=open(f,encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'resource-id="%s"'%q in t:
        v=re.search(r'text="([^"]*)"',t)
        print(v.group(1) if v else 'NONE'); sys.exit(0)
print('NOTFOUND')
PY
}
bounds(){ python3 - "$1" "$2" <<'PY'
import re,sys
f,q=sys.argv[1],sys.argv[2]
s=open(f,encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'resource-id="%s"'%q in t:
        b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',t)
        if b: print(*b.groups()); sys.exit(0)
print('NOTFOUND')
PY
}
# bring a field on screen, tap it, type, and read it back; retry when it did not take
checkval(){ python3 - "$1" "$2" "$3" <<'PYX'
import re,sys
f,rid,exp=sys.argv[1],sys.argv[2],sys.argv[3]
s=open(f,encoding='utf-8',errors='replace').read()
val=None
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'resource-id="%s"'%rid in t:
        v=re.search(r'text="([^"]*)"',t); val=v.group(1) if v else ''; break
if val is None:
    print('NOTFOUND'); raise SystemExit
tr=str.maketrans('\u0660\u0661\u0662\u0663\u0664\u0665\u0666\u0667\u0668\u0669','0123456789')
print('OK' if exp in val.translate(tr) else ('EMPTY' if val=='' else 'DIFF'))
PYX
}
fill_field(){ local id="$1" val="$2" try f xy x y res pre post
 for try in 1 2 3 4 5; do
   closekb
   f="ff-$id-$try"; dump "$f"
   pre=$(fieldval "out/logs/ui-$f.xml" "$PKG:id/$id")
   xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
   if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then
     echo "  $id absent from the screen (try $try), scrolling"
     adb shell input swipe 360 1000 360 600 300; sleep 2; continue
   fi
   x=${xy% *}; y=${xy#* }
   case "$y" in ''|*[!0-9]*) echo "  bad coords [$xy]"; continue;; esac
   if [ "$y" -lt 90 ] || [ "$y" -gt 1140 ]; then
     echo "  $id at y=$y off screen (try $try), scrolling"
     if [ "$y" -lt 90 ]; then adb shell input swipe 360 500 360 1000 300; else adb shell input swipe 360 1000 360 600 300; fi
     sleep 2; continue
   fi
   echo "  tap $id at $x,$y (before: [$pre])"
   adb shell input tap $x $y; sleep 1
   adb shell input keyevent 123
   for i in $(seq 1 30); do adb shell input keyevent 67; done
   adb shell input text "$val"; sleep 1
   closekb
   dump "fv-$id"
   post=$(fieldval "out/logs/ui-fv-$id.xml" "$PKG:id/$id")
   res=$(checkval "out/logs/ui-fv-$id.xml" "$PKG:id/$id" "$val")
   echo "  $id -> [$post] ($res)"
   [ "$res" = "OK" ] && return 0
   echo "  $id did not take, retrying"
 done
 echo "  $id NOT FILLED"
 return 1
}
fill_masked(){ local id="$1" val="$2" want=${#val} try f xy x y got len
 for try in 1 2 3; do
   closekb
   f="mf-$id-$try"; dump "$f"
   xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
   if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then
     echo "  $id absent (try $try), scrolling"; adb shell input swipe 360 1000 360 600 300; sleep 2; continue
   fi
   x=${xy% *}; y=${xy#* }
   case "$y" in ''|*[!0-9]*) continue;; esac
   if [ "$y" -lt 90 ] || [ "$y" -gt 1140 ]; then
     echo "  $id at y=$y off screen (try $try), scrolling"
     if [ "$y" -lt 90 ]; then adb shell input swipe 360 500 360 1000 300; else adb shell input swipe 360 1000 360 600 300; fi
     sleep 2; continue
   fi
   echo "  tap $id at $x,$y"
   adb shell input tap $x $y; sleep 2
   adb shell input keyevent 123
   for i in $(seq 1 24); do adb shell input keyevent 67; done
   sleep 1
   adb shell input text "$val"; sleep 3
   closekb
   dump "mv-$id"
   got=$(fieldval "out/logs/ui-mv-$id.xml" "$PKG:id/$id")
   len=${#got}
   echo "  $id -> $len chars (want $want)"
   [ "$len" = "$want" ] && return 0
   echo "  $id length mismatch, retrying"
 done
 echo "  $id NOT FILLED ($len of $want)"
 return 1
}
typedigits(){ local s="$1" i c code
 for ((i=0;i<${#s};i++)); do
   c=${s:i:1}
   case "$c" in [0-9]) code=$((7+c)) ;; *) continue ;; esac
   adb shell input keyevent $code; sleep 0.15
 done; }
clearcard(){ local i
 adb shell input keyevent 123
 for i in $(seq 1 26); do adb shell input keyevent 67; done
 sleep 1; }
# the card field takes 14 digits; three ways to get them in, first that lands wins
fill_cardno(){ local id="$1" val="$2" m got xy x y f
 for m in text digits chunks; do
   closekb
   f="cn-$m"; dump "$f"
   xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
   if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then echo "  cardNo absent, scrolling"; adb shell input swipe 360 1000 360 600 300; sleep 2; continue; fi
   x=${xy% *}; y=${xy#* }
   case "$y" in ''|*[!0-9]*) continue;; esac
   if [ "$y" -lt 90 ] || [ "$y" -gt 1140 ]; then
     if [ "$y" -lt 90 ]; then adb shell input swipe 360 500 360 1000 300; else adb shell input swipe 360 1000 360 600 300; fi
     sleep 2; continue
   fi
   adb shell input tap $x $y; sleep 2
   clearcard
   case "$m" in
     text)   adb shell input text "$val" ;;
     digits) typedigits "$val" ;;
     chunks) for c in 290 010 112 345 67; do adb shell input text "$c"; sleep 1; done ;;
   esac
   sleep 2; closekb
   dump "cnv-$m"
   got=$(fieldval "out/logs/ui-cnv-$m.xml" "$PKG:id/$id")
   echo "  method $m -> [$got] (${#got} chars, want 14)"
   [ "${#got}" -eq 14 ] && return 0
 done
 return 1
}
advance_permissions(){ local round j
 for round in 1 2 3 4 5; do
   step "p-$round"
   gate "p-$round" >/dev/null || true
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

echo "== fake server (real policy shape) =="
rm -f /tmp/fake.log
python3 -u scripts/fakesrv4.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s http://127.0.0.1:8080/api/security-policy | head -c 100 > out/logs/selfcheck.txt; echo >> out/logs/selfcheck.txt

echo "== install =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" 2>&1 | tee out/logs/install.txt
adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode' | head -4 | tee -a out/logs/install.txt
adb shell pm clear "$PKG" >/dev/null 2>&1 || true

echo "== open the registration form =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12
step 01-launch
tap_any 01-launch 'العربية' 'Arabic' >/dev/null 2>&1 || true
sleep 2
advance_permissions
step 02-login
gate 02-login >/dev/null || true
tap_any 02-login 'سجّل دلوقتي' 'معندكش حساب' 'حساب جديد' 'إنشاء حساب' 'تسجيل' || echo "no register entry"
sleep 3
step 03-register
if gate 03-register; then step 03-register; fi
{ echo "=== the referral field and its label on the screen as it opens ==="
  python3 - <<'PY'
import re
s=open('out/logs/ui-03-register.xml',encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'shRefCode' in t or 'cardNo' in t or 'cardLabel' in t:
        rid=re.search(r'resource-id="([^"]*)"',t); tx=re.search(r'text="([^"]*)"',t)
        b=re.search(r'bounds="([^"]*)"',t)
        print("id=%s text=%r bounds=%s" % (rid.group(1).split('/')[-1] if rid else '?', tx.group(1) if tx else '', b.group(1) if b else ''))
PY
  echo "=== the whole form ==="; cat out/logs/texts-03-register.txt; } | tee out/logs/before-fill.txt

echo "== the referral field is below the fold; its frame comes after the scroll =="

echo "== fill every field =="
fill_field name 'QA%sTest'
fill_field phone '${QA_PHONE:-0000000000}'
fill_field email 'qa019@example.com'
fill_field username 'qa019test'
fill_masked password 'Test12345'
fill_cardno cardNo '29001011234567'
fill_field shRefCode 'ABCDEFGH'
closekb
adb shell input tap 360 738; sleep 4
dump 05-refcheck
{ echo "=== referral check state ==="
  echo "shRefCode = [$(fieldval out/logs/ui-05-refcheck.xml "$PKG:id/shRefCode")]"
  echo "shRefState = [$(fieldval out/logs/ui-05-refcheck.xml "$PKG:id/shRefState")]"
  grep -i 'referral\|صالح\|كود' out/logs/texts-05-refcheck.txt || true; } | tee out/logs/refcheck.txt
adb shell input swipe 360 500 360 1100 300; sleep 1
adb shell input swipe 360 500 360 1100 300; sleep 2
step 06-top
{ echo "=== the top of the form ==="
  for f in name phone; do echo "$f = [$(fieldval out/logs/ui-06-top.xml "$PKG:id/$f")]"; done; } | tee out/logs/top.txt
closekb
adb shell input swipe 360 1100 360 400 300; sleep 1
adb shell input swipe 360 1100 360 400 300; sleep 2
step 06-filled
{ echo "=== every field value right before submit ==="
  for f in email username password cardNo shRefCode; do
    echo "$f = [$(fieldval out/logs/ui-06-filled.xml "$PKG:id/$f")]"
  done
  echo "=== the referral field after typing a code ==="
  python3 - <<'PY'
import re
s=open('out/logs/ui-06-filled.xml',encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'shRefCode' in t:
        rid=re.search(r'resource-id="([^"]*)"',t); tx=re.search(r'text="([^"]*)"',t)
        print("id=%s text=%r" % (rid.group(1).split('/')[-1] if rid else '?', tx.group(1) if tx else ''))
PY
  echo "=== screen ==="; cat out/logs/texts-06-filled.txt; } | tee out/logs/fields.txt

echo "== a frame of the referral field =="
B=$(bounds "out/logs/ui-06-filled.xml" "$PKG:id/shRefCode" || true)
echo "shRefCode bounds: [$B]" | tee out/logs/frame.txt
if [ -n "$B" ] && [ "$B" != "NOTFOUND" ]; then
  read -r X1 Y1 X2 Y2 <<< "$B"
  if [ -n "${X1:-}" ] && [ -n "${Y2:-}" ]; then
    CY1=$((Y1-70)); [ "$CY1" -lt 0 ] && CY1=0
    CX=$((X1-30)); [ "$CX" -lt 0 ] && CX=0
    CW=$((X2-X1+60)); CH=$((Y2-CY1+30))
    if command -v convert >/dev/null 2>&1; then
      convert out/06-filled.png -crop "${CW}x${CH}+${CX}+${CY1}" +repage -resize 200% out/ref-field.png \
        && echo "crop ok: ${CW}x${CH}+${CX}+${CY1}" | tee -a out/logs/frame.txt
    else
      echo "no imagemagick; keeping the full frame" | tee -a out/logs/frame.txt
    fi
  fi
fi

echo "== submit =="
closekb
XY=$(python3 scripts/ui.py find "out/logs/ui-06-filled.xml" 'إنشاء الحساب' 2>/dev/null || echo NOTFOUND)
if [ "$XY" = "NOTFOUND" ] || [ -z "$XY" ]; then
  adb shell input swipe 360 1100 360 400 300; sleep 2
  step 07-before-submit
  XY=$(python3 scripts/ui.py find "out/logs/ui-07-before-submit.xml" 'إنشاء الحساب' 2>/dev/null || echo NOTFOUND)
fi
echo "submit at: $XY" | tee -a out/logs/fields.txt
[ -n "$XY" ] && [ "$XY" != "NOTFOUND" ] && adb shell input tap $XY
sleep 2; shot 08-after-submit-plus2
sleep 7; step 09-result
gate 09-result >/dev/null || true
{ echo "=== the screen after submitting ==="
  python3 - <<'PY'
import re
s=open('out/logs/ui-09-result.xml',encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'id/error' in t:
        tx=re.search(r'text="([^"]*)"',t); print("error = %r" % (tx.group(1) if tx else ''))
PY
  cat out/logs/texts-09-result.txt; } | tee out/logs/after-submit.txt

echo "== what the server received =="
sleep 3
kill $SRV 2>/dev/null || true
sleep 1
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
POSTS=$(grep -c '^=== POST' /tmp/fake.log 2>/dev/null || echo 0)
REGPOSTS=$(grep '^=== POST' /tmp/fake.log 2>/dev/null | grep -ci 'register' || true)
{ echo "total requests: $(grep -c '^=== ' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "POST requests: $POSTS"
  echo "register POSTs: $REGPOSTS"
  echo "=== every POST line ==="; grep '^=== POST' /tmp/fake.log 2>/dev/null || echo "none"
  echo "=== every body ==="; grep 'BODY' /tmp/fake.log 2>/dev/null || echo "none"; } | tee out/logs/requests.txt

echo "== verdict =="
{ echo "referral field text on the form: [$(grep -m1 'shRefCode = ' out/logs/fields.txt | sed 's/.*\[\(.*\)\]/\1/')]"
  echo "phone field text: [$(grep -m1 'phone = ' out/logs/fields.txt | sed 's/.*\[\(.*\)\]/\1/')]"
  echo "register POSTs counted from the log: $REGPOSTS"
  echo "referral/check GETs: $(grep -c 'referral/check' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "ref in a body: $(grep -c '\"ref\"' /tmp/fake.log 2>/dev/null || echo 0)"
  if [ "$REGPOSTS" = "0" ]; then
    echo "VERDICT: no registration request reached the server, so nothing was sent"
  elif grep -q '"ref"' out/logs/requests.txt; then
    echo "VERDICT: a registration request went out and carried a ref field - read the bodies for the value"
  else
    echo "VERDICT: a registration request went out and carried no referral code"
  fi; } | tee out/logs/verdict.txt

echo "== redaction gate =="
bash scripts/redact2.sh out/logs | tee out/logs/redaction.txt
echo "== done =="
