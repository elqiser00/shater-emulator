#!/usr/bin/env bash
set -euo pipefail
APK="${1:-out/app.apk}"
PKG="${2:-com.shater.parent}"
mkdir -p out/logs

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
        adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
        python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
LAST="01-launch"
step(){ LAST="$1"; shot "$1"; dump "$1"; }
tapq(){ local xy
        xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
        if [ "$xy" != "NOTFOUND" ] && [ -n "$xy" ]; then adb shell input tap $xy; echo "tapped '$2' at $xy"; sleep "${3:-4}"; return 0; fi
        echo "no node for '$2' on $1"; return 1; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 150); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 1080x1920 || true
adb shell wm density 420 || true
sleep 3
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true
adb shell wm size | tee out/logs/device.txt
adb shell getprop ro.build.version.release | tee -a out/logs/device.txt

echo "== install =="
adb install -r -g "$APK" | tee out/logs/install.txt
adb shell dumpsys package "$PKG" | grep -i -E 'camera|CAMERA' | tee out/logs/camera-perm.txt || true
adb shell dumpsys package "$PKG" | grep -i -E 'requested permissions' -A 20 | tee -a out/logs/camera-perm.txt || true
adb shell pm revoke "$PKG" android.permission.CAMERA >/dev/null 2>&1 || true

echo "== launch =="
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 14
step 01-launch
adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tee -a out/logs/install.txt || true

echo "== choose language =="
tapq 01-launch 'العربية' 6 || tapq 01-launch 'Arabic' 6 || true
step 02-after-language

echo "== look for signup / next =="
for k in 'تسجيل' 'حساب جديد' 'إنشاء حساب' 'متابعة' 'التالي' 'دخول'; do
  if tapq 02-after-language "$k" 6; then step "03-step-$k"; break; fi
done

echo "== look for card / camera =="
for k in 'بطاقة' 'كاميرا' 'تصوير' 'صورة'; do
  if tapq "$LAST" "$k" 5; then break; fi
done
step 04-after-card-tap

adb logcat -d -t 800 > out/logs/logcat.txt || true
ls -l out out/logs | head -40
