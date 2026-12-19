#!/usr/bin/env bash
# v2: capture the real headers of the referral-check request on the emulator.
# v1 failed for two script reasons: the tap on the referral field landed on the
# name field (stale dump taken before the scroll), and the mitm CA could not be
# written to /system (adb remount did not take). Both are fixed here.
set -uo pipefail
APK="${1:-out/app.apk}"
PKG=com.shater.parent
LOG=out/logs
mkdir -p "$LOG"

shot(){ adb exec-out screencap -p > "out/$1.png"; echo "shot $1"; }
dump(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
 adb pull /sdcard/ui.xml "$LOG/ui-$1.xml" >/dev/null 2>&1 || true
 python3 scripts/ui.py texts "$LOG/ui-$1.xml" > "$LOG/texts-$1.txt" 2>/dev/null || true; }
tapq(){ local xy; xy=$(python3 scripts/ui.py find "$LOG/ui-$1.xml" "$2" 2>/dev/null || echo NOTFOUND)
 if [ -n "$xy" ] && [ "$xy" != "NOTFOUND" ]; then adb shell input tap $xy; echo "tap '$2' -> $xy"; sleep "${3:-3}"; return 0; fi
 return 1; }
tap_any(){ local f=$1; shift; local k; for k in "$@"; do tapq "$f" "$k" "${TAPWAIT:-3}" && return 0; done; return 1; }

echo "=== 1 ABI ==="
{
  echo "abilist: $(adb shell getprop ro.product.cpu.abilist | tr -d '\r')"
  echo "abi: $(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
  echo "system32: $(adb shell 'ls /system/lib/libc.so 2>/dev/null' | tr -d '\r')"
} | tee "$LOG/abi.txt"
if ! grep -qE '(^|[ ,:])x86([ ,]|$)' "$LOG/abi.txt"; then echo "VERDICT: NO_32BIT_SUPPORT"; exit 3; fi

echo "=== 2 install ==="
adb install -r "$APK" 2>&1 | tee "$LOG/install.txt"
grep -qi 'Success' "$LOG/install.txt" || { echo "VERDICT: INSTALL_FAILED"; exit 4; }

echo "=== 3 writable system so the CA can be installed ==="
adb root >/dev/null 2>&1; sleep 3
adb disable-verity > "$LOG/verity.txt" 2>&1 || true
adb reboot >/dev/null 2>&1 || true
adb wait-for-device
sleep 25
for i in 1 2 3 4 5 6; do
  b=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$b" = "1" ] && break
  sleep 10
done
echo "boot_completed=$(adb shell getprop sys.boot_completed | tr -d '\r')" | tee -a "$LOG/verity.txt"
adb root >/dev/null 2>&1; sleep 4
adb remount > "$LOG/remount.txt" 2>&1 || true
cat "$LOG/remount.txt"
echo "system writable check: $(adb shell 'touch /system/etc/x 2>&1; ls /system/etc/x 2>/dev/null; rm -f /system/etc/x' | tr -d '\r')" | tee -a "$LOG/remount.txt"

echo "=== 4 mitm ==="
python3 -m pip install --quiet --break-system-packages mitmproxy 2>&1 | tail -2 | tee "$LOG/mitm-pip.txt" || true
if ! command -v mitmdump >/dev/null 2>&1; then python3 -m pip install --quiet mitmproxy 2>&1 | tail -2 | tee -a "$LOG/mitm-pip.txt" || true; fi
cat > /tmp/addon.py <<'PY'
from mitmproxy import http
def request(flow: http.HTTPFlow) -> None:
    with open('out/logs/headers.txt','a') as f:
        f.write(flow.request.method + ' ' + flow.request.pretty_url + '\n')
        for k, v in flow.request.headers.items():
            f.write('  ' + k + ': ' + v + '\n')
        f.write('\n')
def error(flow) -> None:
    with open('out/logs/mitm-errors.txt','a') as f:
        f.write(str(getattr(flow, 'error', '')) + '\n')
PY
: > "$LOG/headers.txt"; : > "$LOG/mitm-errors.txt"
if command -v mitmdump >/dev/null 2>&1; then MITM=mitmdump; else MITM="python3 -m mitmproxy.tools.main dump"; fi
echo "mitm cmd: $MITM" | tee -a "$LOG/mitm.txt"
$MITM -q -p 8080 -s /tmp/addon.py --set block_global=false >> "$LOG/mitm.txt" 2>&1 &
sleep 10
CA="$HOME/.mitmproxy/mitmproxy-ca-cert.pem"
HASH=$(openssl x509 -inform PEM -subject_hash_old -in "$CA" 2>/dev/null | head -1)
echo "ca=$CA hash=$HASH" | tee -a "$LOG/mitm.txt"
adb push "$CA" "/system/etc/security/cacerts/$HASH.0" 2>&1 | tail -1 | tee -a "$LOG/mitm.txt"
adb shell "chmod 644 /system/etc/security/cacerts/$HASH.0; ls -l /system/etc/security/cacerts/$HASH.0" 2>&1 | tee -a "$LOG/mitm.txt"
adb shell settings put global http_proxy 10.0.2.2:8080
echo "proxy: $(adb shell settings get global http_proxy | tr -d '\r')" | tee -a "$LOG/mitm.txt"
adb logcat -c >/dev/null 2>&1 || true
adb logcat -v time > "$LOG/logcat.txt" 2>&1 &
LOGPID=$!

echo "=== 5 open the registration screen ==="
adb shell am force-stop "$PKG" >/dev/null 2>&1
adb shell am start -n "$PKG/.RegisterActivity" 2>&1 | tee "$LOG/start-register.txt"
sleep 8
shot 01-register; dump 01-register
for r in 1 2 3; do
  tap_any "01-register" 'ALLOW' "DON'T ALLOW" 'DENY' 'متابعة' 'استمرار' >/dev/null 2>&1 || true
  dump "01b-$r"
done

echo "=== 6 find the referral field by its resource id and tap it ==="
FOUND=""
for s in 1 2 3 4; do
  adb shell input swipe 160 560 160 200 300; sleep 2
  dump "scroll-$s"
  LINE=$(grep -m1 'shRefCode' "$LOG/texts-scroll-$s.txt" 2>/dev/null || true)
  echo "scroll $s: ${LINE:-no shRefCode}" >> "$LOG/referral-node.txt"
  if [ -n "$LINE" ]; then
    Y1=$(printf '%s' "$LINE" | sed -n 's/^(\([0-9]*\), *\([0-9]*\), *\([0-9]*\), *\([0-9]*\)).*/\2/p')
    Y2=$(printf '%s' "$LINE" | sed -n 's/^(\([0-9]*\), *\([0-9]*\), *\([0-9]*\), *\([0-9]*\)).*/\4/p')
    XY=$(printf '%s' "$LINE" | sed -n 's/^(\([0-9]*\), *\([0-9]*\), *\([0-9]*\), *\([0-9]*\)).*/\1 \2 \3 \4/p' | awk '{print int(($1+$3)/2), int(($2+$4)/2)}')
    if [ -n "$XY" ] && [ "${Y1:-9999}" -lt 600 ] && [ "${Y2:-9999}" -lt 700 ]; then
      echo "tapping shRefCode at $XY" | tee -a "$LOG/referral-node.txt"
      adb shell input tap $XY; sleep 2; FOUND=1; break
    fi
  fi
done
shot 03-referral-focus; dump 03-referral-focus
adb shell input text 'QATEST1'; sleep 3
adb shell input keyevent 111; sleep 1
adb shell input tap 160 90; sleep 6
shot 04-after-code; dump 04-after-code
grep -m1 'shRefCode' "$LOG/texts-04-after-code.txt" 2>/dev/null | tee -a "$LOG/referral-node.txt"
grep -m1 'QATEST1' "$LOG/texts-04-after-code.txt" 2>/dev/null | tee -a "$LOG/referral-node.txt"
sleep 5
kill $LOGPID 2>/dev/null || true

echo "=== 7 headers captured ==="
grep -E '^(GET|POST|PUT|CONNECT)' "$LOG/headers.txt" 2>/dev/null | head -30 | tee "$LOG/request-lines.txt"
echo "elqiser mentions: $(grep -c elqiser "$LOG/headers.txt" 2>/dev/null || echo 0)"
BLOCK=$(awk '/referral\/check/{p=1} p&&/^$/{p=0} p' "$LOG/headers.txt" 2>/dev/null)
if [ -n "$BLOCK" ]; then
  printf '%s\n' "$BLOCK" > "$LOG/referral-headers.txt"
  echo "--- referral/check request ---"; cat "$LOG/referral-headers.txt"
  if printf '%s' "$BLOCK" | grep -qi 'ShaterApp'; then echo "VERDICT: UA_PRESENT"; else echo "VERDICT: UA_MISSING"; fi
  if printf '%s' "$BLOCK" | grep -qi 'X-Shater-Key'; then echo "VERDICT: KEY_PRESENT"; else echo "VERDICT: KEY_MISSING"; fi
elif [ -s "$LOG/headers.txt" ]; then
  echo "VERDICT: NO_REFERRAL_REQUEST_OTHER_TRAFFIC_CAPTURED"
else
  echo "VERDICT: NO_HEADERS_CAPTURED"
fi
echo "=== logcat referral lines ==="
grep -iE 'referral|ShaterApp|SSLHandshake|CertPathValidator' "$LOG/logcat.txt" 2>/dev/null | tail -20
echo "=== screens ==="; ls -l out/*.png 2>/dev/null | wc -l
