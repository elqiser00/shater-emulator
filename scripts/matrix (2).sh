#!/usr/bin/env bash
# Install and open both Shater APKs on one emulator image and record what
# happens: install result, first-run crash, and the registration screen.
set -uo pipefail
API="${3:-unknown}"
mkdir -p out/logs

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
        adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
        python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
step(){ shot "$1"; dump "$1"; echo "focus: $(adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r')"; }
findxy(){ python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND; }

advance_permissions(){
  local round j
  for round in 1 2 3 4; do
    step "expl-$round"
    if ! has "expl-$round" 'الأذونات اللي التطبيق محتاجها'; then echo "permissions explainer is gone"; return 0; fi
    if ! tap_any "expl-$round" 'متابعة' 'استمرار' 'التالي' 'Continue'; then echo "no continue button"; return 1; fi
    sleep 4
    for j in 1 2 3; do
      step "expl-$round-dlg-$j"
      if tapq "expl-$round-dlg-$j" 'DENY' 3; then continue; fi
      if tapq "expl-$round-dlg-$j" "DON'T ALLOW" 3; then continue; fi
      if tapq "expl-$round-dlg-$j" 'ALLOW' 3; then continue; fi
      break
    done
  done
}

tap_any(){ local f=$1; shift; local k xy; for k in "$@"; do
        xy=$(findxy "$f" "$k")
        if [ "$xy" != "NOTFOUND" ] && [ -n "$xy" ]; then adb shell input tap $xy; echo "tap '$k' -> $xy"; sleep 4; return 0; fi
        done; return 1; }

adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
echo "android $(adb shell getprop ro.build.version.release | tr -d '\r') api $API" | tee out/logs/android-version-$API.txt
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2

for APK in "$1" "$2"; do
  N=$(basename "$APK" .apk)
  echo "===== $N on API $API ====="
  adb install -r "$APK" > "out/logs/install-$N.txt" 2>&1
  echo "install: $(tr '\n' ' ' < out/logs/install-$N.txt)"
  PKG=$(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -i shater | head -1)
  echo "package=$PKG" | tee -a "out/logs/install-$N.txt"
  if [ -z "$PKG" ]; then echo "RESULT $N API $API: install failed"; continue; fi

  adb logcat -c || true
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
  sleep 20
  step "$N-launch"
  adb logcat -d > "out/logs/logcat-$N.txt" || true
  if grep -qE 'FATAL EXCEPTION' "out/logs/logcat-$N.txt"; then
    echo "RESULT $N API $API: CRASH"
    grep -A8 'FATAL EXCEPTION' "out/logs/logcat-$N.txt" | head -24
  else
    echo "RESULT $N API $API: launched, no FATAL EXCEPTION"
  fi

  echo "-- walk to registration --"
  tap_any "$N-launch" 'العربية' 'Arabic' || echo "no language button"
  step "$N-after-language"
  advance_permissions
  step "$N-after-permissions"
  tap_any "$N-after-permissions" 'سجّل دلوقتي' 'معندكش حساب' 'حساب جديد' 'إنشاء حساب' 'تسجيل' || echo "no register entry"
  step "$N-register"
  adb shell input swipe 320 1000 320 450 250; sleep 2
  step "$N-register-scrolled"
  adb shell dumpsys package "$PKG" | grep -i -E 'versionName|targetSdk|minSdk' | tee -a "out/logs/install-$N.txt" || true
done

echo "== done API $API =="
ls -l out out/logs | head -40
