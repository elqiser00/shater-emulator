#!/usr/bin/env bash
# Parent app: registration battery, with the keyboard dismissed and the button
# scrolled into view before every submit (that is what broke the last run).
set -uo pipefail
APK="${1:-out/parent.apk}"
mkdir -p out/logs
PKG="${PPKG:-com.shater.parent}"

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
tapq(){ local xy; xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 echo "no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
step(){ shot "$1"; dump "$1"; echo "focus: $(focus)"; }

closekb(){
 local i
 for i in 1 2 3; do
   case "$(ime)" in
     *mInputShown=true*) adb shell input keyevent 111; sleep 1 ;;
     *) echo "keyboard closed: $(ime)"; return 0 ;;
   esac
 done
 case "$(ime)" in *mInputShown=true*) adb shell input keyevent 4; sleep 1 ;; esac
 echo "keyboard state: $(ime)"
}
fillbyid(){
 local f="$1" id="$2" val="$3" xy
 xy=$(python3 scripts/ui.py byid "out/logs/ui-$f.xml" "$id" 2>/dev/null || echo NOTFOUND)
 if [ "$xy" = "NOTFOUND" ] || [ -z "$xy" ]; then echo "no field $id on $f"; return 1; fi
 adb shell input tap $xy; sleep 1
 adb shell input keyevent 123
 for i in $(seq 1 24); do adb shell input keyevent 67; done
 if [ -n "$val" ]; then adb shell input text "$val"; sleep 1; fi
}
fill_base(){ local f="$1" phone="$2" email="$3" card="$4"
 step "$f-a"
 fillbyid "$f-a" name 'اختبار آلي'
 fillbyid "$f-a" phone "$phone"
 fillbyid "$f-a" email "$email"
 fillbyid "$f-a" username 'qa019test'
 fillbyid "$f-a" password 'Test12345'
 closekb
 adb shell input swipe 360 1100 360 500 300; sleep 2
 step "$f-b"
 if [ -n "$card" ]; then fillbyid "$f-b" cardNo "$card"; fi
 closekb
 step "$f-c"
}
submit(){ local f="$1" i xy
 closekb
 for i in 1 2 3; do
   dump "$f-s$i"
   if python3 scripts/ui.py find "out/logs/ui-$f-s$i.xml" 'إنشاء الحساب' >/dev/null 2>&1; then break; fi
   echo "submit button not on screen, scrolling (try $i)"
   adb shell input swipe 360 1100 360 400 300; sleep 2
 done
 dump "$f-sub"
 { echo "== submit on $f =="; echo "focus: $(focus)"; echo "ime: $(ime)"
   echo "--- button node ---"; nodes "out/logs/ui-$f-sub.xml" 'إنشاء الحساب'; } | tee -a out/logs/submit-node.txt
 xy=$(python3 scripts/ui.py find "out/logs/ui-$f-sub.xml" 'إنشاء الحساب' 2>/dev/null || echo NOTFOUND)
 if [ "$xy" = "NOTFOUND" ] || [ -z "$xy" ]; then echo "FAIL: submit button not found on $f"; return 1; fi
 adb shell input tap $xy; echo "tapped submit at $xy"
 sleep 1; shot "$f-tap1s"
 sleep 4; step "$f-result"
 echo "focus after submit: $(focus)" | tee -a out/logs/submit-node.txt
}
open_register(){ local f="$1"
 adb shell am force-stop "$PKG"; sleep 1
 adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
 sleep 12
 step "$f-login"
 tap_any "$f-login" 'العربية' 'Arabic' >/dev/null 2>&1 || true
 sleep 2
 dump "$f-login2"
 tap_any "$f-login2" 'سجّل دلوقتي' 'معندكش حساب' 'حساب جديد' 'إنشاء حساب' 'تسجيل' || echo "no register entry"
 sleep 3
 step "$f-register"
}
errgrep(){ grep -i 'صحيح\|خطأ\|غلط\|مطلوب\|إيميل\|بريد\|بطاق\|11' "out/logs/texts-$1.txt" 2>/dev/null | head -8; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done
adb shell getprop ro.build.version.release | tee out/logs/device-parent.txt

echo "== build under test =="
for p in $(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater); do adb uninstall "$p" >/dev/null 2>&1 || true; done
adb install -r "$APK" | tee out/logs/install-parent.txt
PKG=$(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -iE 'shater' | grep -vi teacher | head -1)
echo "package=$PKG" | tee -a out/logs/install-parent.txt
[ -z "$PKG" ] && { echo "FAIL: no shater package"; exit 1; }
{ echo "--- phone regex inside the apk dex ---"
  for d in $(unzip -Z1 "$APK" 'classes*.dex'); do
    unzip -p "$APK" "$d" | strings | grep -o '01\[0125\]\[0-9\]{8}' || true
  done
  echo "--- email required flag strings ---"
  for d in $(unzip -Z1 "$APK" 'classes*.dex'); do
    unzip -p "$APK" "$d" | strings | grep -o 'هيتبعت عليه كود التحقق' || true
  done; } | sort -u | tee out/logs/apk-checks.txt

echo "== case 1: 019 phone, everything else valid =="
open_register k1
fill_base k1 '01912345678' 'qa019@example.com' '29001011234567'
submit k1-c
echo "--- texts mentioning an error ---"; errgrep k1-c-result
if grep -qi 'صحيح\|خطأ\|غلط' "out/logs/texts-k1-c-result.txt" 2>/dev/null; then echo "RESULT c1: an error is shown for the 019 number"; else echo "RESULT c1: no error text after submitting 019"; fi

echo "== case 2: valid 010 phone, invalid email =="
open_register k2
fill_base k2 '${QA_PHONE:-0000000000}' 'abc' '29001011234567'
submit k2-c
echo "--- texts mentioning an error ---"; errgrep k2-c-result
if grep -qi 'إيميل\|بريد\|email' "out/logs/texts-k2-c-result.txt" 2>/dev/null; then echo "RESULT c2: the app complains about the email, so the 010 phone passed"; else echo "RESULT c2: no email complaint after 010 + abc"; fi

echo "== case 3: everything valid except the card number =="
open_register k3
fill_base k3 '${QA_PHONE:-0000000000}' 'qa019@example.com' ''
submit k3-c
echo "--- texts mentioning an error ---"; errgrep k3-c-result
if grep -qi 'بطاق' "out/logs/texts-k3-c-result.txt" 2>/dev/null; then echo "RESULT c3: the card number is required"; else echo "RESULT c3: no card error after submitting without the card"; fi

echo "== case 4: everything valid except the email =="
open_register k4
fill_base k4 '${QA_PHONE:-0000000000}' '' '29001011234567'
submit k4-c
echo "--- texts mentioning an error ---"; errgrep k4-c-result
if grep -qi 'إيميل\|بريد\|email' "out/logs/texts-k4-c-result.txt" 2>/dev/null; then echo "RESULT c4: the email is required"; else echo "RESULT c4: no email error after submitting without the email"; fi

echo "== email required marker on the register screen =="
{ nodes out/logs/ui-k1-register.xml 'الإيميل'
  nodes out/logs/ui-k1-register.xml 'مطلوب'
  nodes out/logs/ui-k1-register.xml 'id/email'; } | tee out/logs/email-label.txt

echo "== done =="
ls -l out | head -40
