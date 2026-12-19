#!/usr/bin/env bash
# One run, five checks on the parent build:
#   1 the activation screen answers a rejected code in Arabic, not "invalid_code"
#   2 one tap plus a quick second tap sends one request; a different code sends another
#   3 the national-ID field is masked (password=true, dots on screen)
#   4 the referral field is empty and its hint is the guidance text
#   5 a full registration with a valid referral code: did the POST arrive, does it carry ref
# Every verdict is counted from the fake server's own log.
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
fill_field(){ local id="$1" val="$2" try f xy x y res pre post
 for try in 1 2 3 4 5; do
   closekb
   f="ff-$id-$try"; dump "$f"
   pre=$(fieldval "out/logs/ui-$f.xml" "$PKG:id/$id")
   xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
   if [ -z "$xy" ] || [ "$xy" = "NOTFOUND" ]; then
     echo "  $id absent (try $try), scrolling"; adb shell input swipe 360 1000 360 600 300; sleep 2; continue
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
 done
 echo "  $id NOT FILLED"
 return 1
}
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
   echo "  cardNo method $m -> [${got}] (${#got} chars)"
   [ "${#got}" -eq 14 ] && { echo "  cardNo took via $m"; return 0; }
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
cnt(){ grep '^=== POST' /tmp/fake.log 2>/dev/null | grep -c "$1" || true; }
postlines(){ grep '^=== POST' /tmp/fake.log 2>/dev/null || echo none; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== fake server (real policy shape, valid referral, rejecting otp) =="
rm -f /tmp/fake.log
python3 -u scripts/fakesrv5.py > /tmp/fake-stdout.log 2>&1 &
SRV=$!
sleep 2
curl -s http://127.0.0.1:8080/api/security-policy | head -c 90 > out/logs/selfcheck.txt; echo >> out/logs/selfcheck.txt
curl -s "http://127.0.0.1:8080/api/index.php?r=referral/check&code=ABCDEFGH" >> out/logs/selfcheck.txt; echo >> out/logs/selfcheck.txt

echo "== install =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" 2>&1 | tee out/logs/install.txt
sha256sum "$APK" | tee -a out/logs/install.txt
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
step 10-register
if gate 10-register; then step 10-register; fi

echo "== CHECK 4: the referral field on a fresh screen =="
{ echo "shRefCodeLabel: $(nodeof out/logs/ui-10-register.xml "$PKG:id/shRefCodeLabel")"
  echo "shRefCode:      $(nodeof out/logs/ui-10-register.xml "$PKG:id/shRefCode")"
  echo "cardLabel:      $(nodeof out/logs/ui-10-register.xml "$PKG:id/cardLabel")"
  echo "cardNo:         $(nodeof out/logs/ui-10-register.xml "$PKG:id/cardNo")"; } | tee out/logs/check4.txt

echo "== fill the form =="
fill_field name 'QA%sTest'
fill_field phone '${QA_PHONE:-0000000000}'
fill_field email 'qa019@example.com'
fill_field username 'qa019test'
fill_field password 'Test12345'
fill_cardno cardNo '29001011234567'
closekb
step 11-card
echo "== CHECK 3: the national-ID field after typing 14 digits =="
python3 - out/logs/ui-11-card.xml "$PKG:id/cardNo" > out/logs/check3.txt <<'PYX'
import re,sys
f,rid=sys.argv[1],sys.argv[2]
s=open(f,encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<node[^>]*>',s):
    t=m.group(0)
    if 'resource-id="%s"'%rid in t:
        pw=re.search(r'password="([^"]*)"',t)
        tx=re.search(r'text="([^"]*)"',t)
        val=tx.group(1) if tx else ''
        dots=set(val) <= set('\u2022\u00b7*.')
        print("password=%s" % (pw.group(1) if pw else '?'))
        print("text_length=%d" % len(val))
        print("text_is_masked_dots=%s" % dots)
        print("class=%s" % (re.search(r'class="([^"]*)"',t).group(1)))
        print("importantForAutofill=%s" % ('yes' if 'importantForAutofill' in t else 'not in dump'))
        raise SystemExit
print("cardNo node not found")
PYX

echo "== referral code, then blur so the app checks it =="
fill_field shRefCode 'ABCDEFGH'
closekb
adb shell input tap 320 416; sleep 4
dump 12-refcheck
{ echo "shRefCode: [$(fieldval out/logs/ui-12-refcheck.xml "$PKG:id/shRefCode")]"
  echo "shRefState: [$(fieldval out/logs/ui-12-refcheck.xml "$PKG:id/shRefState")]"
  echo "shRefState node: $(nodeof out/logs/ui-12-refcheck.xml "$PKG:id/shRefState")"
  echo "referral/check requests so far: $(grep -c 'referral/check' /tmp/fake.log 2>/dev/null || echo 0)"; } | tee out/logs/check5-ref.txt

echo "== before submit =="
closekb
adb shell input swipe 360 500 360 1100 300; sleep 1
adb shell input swipe 360 500 360 1100 300; sleep 2
step 13-top
{ echo "name = [$(fieldval out/logs/ui-13-top.xml "$PKG:id/name")]"
  echo "phone = [$(fieldval out/logs/ui-13-top.xml "$PKG:id/phone")]"; } | tee out/logs/fields-top.txt
closekb
adb shell input swipe 360 1100 360 400 300; sleep 1
adb shell input swipe 360 1100 360 400 300; sleep 2
step 14-before-submit
{ echo "email = [$(fieldval out/logs/ui-14-before-submit.xml "$PKG:id/email")]"
  echo "username = [$(fieldval out/logs/ui-14-before-submit.xml "$PKG:id/username")]"
  echo "password = [$(fieldval out/logs/ui-14-before-submit.xml "$PKG:id/password")]"
  echo "cardNo = [$(fieldval out/logs/ui-14-before-submit.xml "$PKG:id/cardNo")]"
  echo "shRefCode = [$(fieldval out/logs/ui-14-before-submit.xml "$PKG:id/shRefCode")]"
  echo "register POSTs before submit: $(cnt 'register')"; } | tee out/logs/fields.txt

echo "== submit =="
closekb
XY=$(python3 scripts/ui.py find "out/logs/ui-14-before-submit.xml" 'إنشاء الحساب' 2>/dev/null || echo NOTFOUND)
echo "submit at: $XY" | tee -a out/logs/fields.txt
[ -n "$XY" ] && [ "$XY" != "NOTFOUND" ] && adb shell input tap $XY
sleep 2; shot 15-after-submit-plus2
sleep 7; step 15-after-submit
{ echo "error = [$(fieldval out/logs/ui-15-after-submit.xml "$PKG:id/error")]"
  echo "--- all POST lines after submit ---"; postlines; } | tee out/logs/check5.txt

echo "== the app should now be on the activation screen (otp/request answered ok) =="
sleep 6
step 20-otp
{ echo "focus: $(focus)"
  echo "otp/request POSTs: $(cnt 'otp/request')"
  echo "--- screen ---"; cat out/logs/texts-20-otp.txt; } | tee out/logs/check12.txt

OTP0=$(cnt 'otp/verify')
echo "otp/verify POSTs before: $OTP0" | tee -a out/logs/check12.txt
XY=$(python3 scripts/ui.py byid "out/logs/ui-20-otp.xml" 'code' 2>/dev/null || echo NOTFOUND)
[ "$XY" = "NOTFOUND" ] && XY=$(python3 scripts/ui.py byid "out/logs/ui-20-otp.xml" 'otpCode' 2>/dev/null || echo NOTFOUND)
echo "code field: $XY" | tee -a out/logs/check12.txt
[ "$XY" != "NOTFOUND" ] && adb shell input tap $XY && sleep 1 && adb shell input text '123456'
sleep 2; step 21-typed
V=$(python3 scripts/ui.py byid "out/logs/ui-21-typed.xml" 'verify' 2>/dev/null || echo NOTFOUND)
[ "$V" = "NOTFOUND" ] && V=$(python3 scripts/ui.py find "out/logs/ui-21-typed.xml" 'تأكيد' 2>/dev/null || echo NOTFOUND)
echo "verify button: $V" | tee -a out/logs/check12.txt
adb logcat -c || true
if [ "$V" != "NOTFOUND" ]; then
  adb shell input tap $V; echo "tap 1 at $V" | tee -a out/logs/check12.txt
  sleep 0.5
  adb shell input tap $V; echo "quick tap 2 at $V" | tee -a out/logs/check12.txt
  sleep 1; shot 22-plus1
  sleep 2; shot 23-plus3
  sleep 3; step 24-after-verify
fi
OTP1=$(cnt 'otp/verify')
adb logcat -d -v time > out/logs/logcat-verify.txt 2>/dev/null || true
grep 'ShOtp\|ShWait\|ShErrShow' out/logs/logcat-verify.txt > out/logs/shotp.txt 2>/dev/null || true
{ echo "otp/verify POSTs after the double tap: $OTP1 (delta $((OTP1-OTP0)))"
  echo "error = [$(fieldval out/logs/ui-24-after-verify.xml "$PKG:id/error")]"
  echo "--- nodes containing غير صحيح ---"; grep -o 'text="[^"]*غير صحيح[^"]*"' out/logs/ui-24-after-verify.xml || echo none
  echo "--- nodes containing invalid ---"; grep -o 'text="[^"]*invalid[^"]*"' out/logs/ui-24-after-verify.xml || echo none
  echo "--- screen ---"; cat out/logs/texts-24-after-verify.txt; } | tee -a out/logs/check12.txt

echo "== a different code that the server accepts =="
XY=$(python3 scripts/ui.py byid "out/logs/ui-24-after-verify.xml" 'code' 2>/dev/null || echo NOTFOUND)
[ "$XY" = "NOTFOUND" ] && XY=$(python3 scripts/ui.py byid "out/logs/ui-24-after-verify.xml" 'otpCode' 2>/dev/null || echo NOTFOUND)
[ "$XY" != "NOTFOUND" ] && adb shell input tap $XY && sleep 1 && clearcard && adb shell input text '111111'
sleep 2; step 25-second-code
V2=$(python3 scripts/ui.py byid "out/logs/ui-25-second-code.xml" 'verify' 2>/dev/null || echo NOTFOUND)
[ "$V2" = "NOTFOUND" ] && V2=$(python3 scripts/ui.py find "out/logs/ui-25-second-code.xml" 'تأكيد' 2>/dev/null || echo NOTFOUND)
[ "$V2" != "NOTFOUND" ] && adb shell input tap $V2
sleep 4; step 26-after-second
OTP2=$(cnt 'otp/verify')
echo "otp/verify POSTs after the accepted code: $OTP2 (delta $((OTP2-OTP1)))" | tee -a out/logs/check12.txt

echo "== the register call that follows a confirmed code =="
sleep 8
step 27-after-verify-ok
REG=$(cnt 'register')
{ echo "register POSTs: $REG"
  echo "--- every POST line ---"; postlines
  echo "--- bodies ---"; grep 'BODY' /tmp/fake.log 2>/dev/null || echo none
  echo "--- ref present: $(grep -c '\"ref\"' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "--- national_id present: $(grep -c 'national_id' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "--- screen now ---"; cat out/logs/texts-27-after-verify-ok.txt; } | tee out/logs/check5-full.txt

echo "== all requests =="
sleep 2
kill $SRV 2>/dev/null || true
sleep 1
cp /tmp/fake.log out/logs/fake-requests.txt 2>/dev/null || true
{ echo "total requests: $(grep -c '^=== ' /tmp/fake.log 2>/dev/null || echo 0)"
  echo "all POSTs:"; postlines
  echo "register POSTs: $REG"
  echo "otp/verify POSTs: $OTP2"
  echo "--- bodies ---"; grep 'BODY' /tmp/fake.log 2>/dev/null || echo none; } | tee out/logs/requests.txt

echo "== VERDICTS =="
{ echo "CHECK 1 (Arabic rejection message): error field = [$(fieldval out/logs/ui-24-after-verify.xml "$PKG:id/error")]"
  echo "CHECK 2 (latch): otp/verify POSTs = $((OTP1-OTP0)) after a double tap; accepted code added $((OTP2-OTP1))"
  echo "CHECK 3 (masked national id): $(cat out/logs/check3.txt | tr '\n' ' ')"
  echo "CHECK 4 (referral hint): $(nodeof out/logs/ui-10-register.xml "$PKG:id/shRefCode")"
  echo "CHECK 5 (registration POST): count=$REG, ref in body=$(grep -c '\"ref\"' /tmp/fake.log 2>/dev/null || echo 0)"
} | tee out/logs/verdict.txt

echo "== redaction gate =="
bash scripts/redact2.sh out/logs | tee out/logs/redaction.txt
echo "== done =="
