#!/usr/bin/env bash
# Parent app routing proof: the build is said to point at http://10.0.2.2:8080/
# (the emulator's alias for the runner's loopback). Start a plain HTTP server on
# the runner BEFORE the install, open the app, and see whether any request lands.
set -uo pipefail
APK="${1:-out/parent.apk}"
mkdir -p out/logs

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "out/logs/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "out/logs/ui-$1.xml" > "out/logs/texts-$1.txt" 2>/dev/null || true; }
focus(){ adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r'; }
tapq(){ local xy; xy=$(python3 scripts/ui.py find "out/logs/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 echo "no node '$2' on $1"; return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do if tapq "$f" "$k" "${TAPWAIT:-4}"; then return 0; fi; done; return 1; }
step(){ shot "$1"; dump "$1"; echo "focus: $(focus)"; }
check(){ { echo "--- srv.log after: $1 (lines so far: $(wc -l < /tmp/srv.log 2>/dev/null || echo 0)) ---"
   head -5 /tmp/srv.log 2>/dev/null || true; } | tee -a out/logs/srv-log.txt; }

echo "== device =="
adb wait-for-device
for i in $(seq 1 200); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] && break; sleep 2; done
adb shell wm size 720x1280 || true
adb shell wm density 320 || true
sleep 2
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0 || true; done

echo "== start the server on the runner BEFORE the install =="
python3 -u -m http.server 8080 > /tmp/srv.log 2>&1 &
SRV=$!
sleep 2
echo "server pid=$SRV" | tee out/logs/srv-selfcheck.txt
curl -s -o /dev/null -w 'self-check http_code=%{http_code}\n' http://127.0.0.1:8080/ | tee -a out/logs/srv-selfcheck.txt
head -3 /tmp/srv.log | tee -a out/logs/srv-selfcheck.txt

echo "== install the routing build =="
adb install -r "$APK" | tee out/logs/install-routing.txt
PKG=$(adb shell pm list packages | tr -d '\r' | sed 's/^package://' | grep -iE 'shater' | grep -vi teacher | head -1)
echo "package=$PKG" | tee -a out/logs/install-routing.txt
{ echo "--- build facts ---"
  adb shell dumpsys package "$PKG" | grep -E 'versionName|versionCode|INTERNET|usesCleartextTraffic' | head -8
  echo "--- routing strings in the dex ---"
  for d in $(unzip -Z1 "$APK" 'classes*.dex'); do unzip -p "$APK" "$d" | strings | grep -oE 'http://10\.0\.2\.2:8080[^ ]{0,20}|SH_API_BASE|10\.0\.2\.2' || true; done | sort -u | head -10; } | tee -a out/logs/install-routing.txt

echo "== open the app and give it time to talk =="
adb logcat -c || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 8
step r1-launch
check "launch + 8s"
tap_any r1-launch 'العربية' 'Arabic' >/dev/null 2>&1 || true
sleep 3
step r2-language
check "language chosen"
tap_any r2-language 'متابعة' 'استمرار' 'التالي' 'Continue' 'تخطي' 'تخطّي' || echo "no continue button"
sleep 5
step r3-next
check "after continue + 5s"
for i in 1 2 3 4; do
  step "r4-perm-$i"
  if tapq "r4-perm-$i" 'DENY' 3; then check "perm denied"; continue; fi
  if tapq "r4-perm-$i" "DON'T ALLOW" 3; then check "perm denied"; continue; fi
  break
done
sleep 8
step r5-settled
check "settled + 8s"
adb logcat -d -v time > out/logs/logcat-routing.txt || true
{ echo "--- logcat lines mentioning the routing target or network errors ---"
  grep -nE '10\.0\.2\.2|8080|ShUrls|ShApi|SH_API_BASE|okhttp|OkHttp|Retrofit|Cleartext|cleartext|SSLHandshake|UnknownHost|ECONNREFUSED|Connection refused|SocketTimeout' out/logs/logcat-routing.txt | head -30 || echo "none"
  echo "--- total logcat lines: $(wc -l < out/logs/logcat-routing.txt) ---"
  echo "--- lines mentioning $PKG: $(grep -c "$PKG" out/logs/logcat-routing.txt) ---"; } | tee out/logs/routing-scan.txt

echo "== final server log =="
sleep 2
kill $SRV 2>/dev/null || true
sleep 1
{ echo "=== /tmp/srv.log (all lines: $(wc -l < /tmp/srv.log 2>/dev/null || echo 0)) ==="
  cat /tmp/srv.log 2>/dev/null | head -40
  echo "=== requests seen: $(grep -cE '"(GET|POST|HEAD|PUT|DELETE)' /tmp/srv.log 2>/dev/null || echo 0) ==="
  echo "=== bad-request (TLS or garbage) lines: $(grep -c 'Bad request' /tmp/srv.log 2>/dev/null || echo 0) ==="; } | tee out/logs/srv-final.txt
echo "== done =="
