#!/usr/bin/env bash
# Capture the real headers of the referral-check request on the emulator.
# Answers one question: does the request carry "ShaterApp" in User-Agent and X-Shater-Key?
# Fails fast (seconds) if the emulator cannot run a 32-bit x86 APK.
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
 echo "no node '$2' on $1"; return 1; }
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

echo "=== 3 mitm ==="
python3 -m pip install --quiet --break-system-packages mitmproxy 2>&1 | tail -2 | tee "$LOG/mitm-pip.txt" || true
if ! command -v mitmdump >/dev/null 2>&1; then
  python3 -m pip install --quiet mitmproxy 2>&1 | tail -2 | tee -a "$LOG/mitm-pip.txt" || true
fi
cat > /tmp/addon.py <<'PY'
from mitmproxy import http
def request(flow: http.HTTPFlow) -> None:
    with open('out/logs/headers.txt','a') as f:
        f.write(flow.request.method + ' ' + flow.request.pretty_url + '\n')
        for k, v in flow.request.headers.items():
            f.write('  ' + k + ': ' + v + '\n')
        f.write('\n')
PY
: > "$LOG/headers.txt"
if command -v mitmdump >/dev/null 2>&1; then MITM=mitmdump; else MITM="python3 -m mitmproxy.tools.main dump"; fi
echo "mitm cmd: $MITM" | tee -a "$LOG/mitm.txt"
$MITM -q -p 8080 -s /tmp/addon.py --set block_global=false >> "$LOG/mitm.txt" 2>&1 &
sleep 10
CA="$HOME/.mitmproxy/mitmproxy-ca-cert.pem"
if [ ! -f "$CA" ]; then echo "no CA at $CA" | tee -a "$LOG/mitm.txt"; fi
HASH=$(openssl x509 -inform PEM -subject_hash_old -in "$CA" 2>/dev/null | head -1)
echo "ca=$CA hash=$HASH" | tee -a "$LOG/mitm.txt"
adb root >/dev/null 2>&1; sleep 3
adb remount >/dev/null 2>&1 || true
adb push "$CA" "/system/etc/security/cacerts/$HASH.0" 2>&1 | tail -1 | tee -a "$LOG/mitm.txt"
adb shell "chmod 644 /system/etc/security/cacerts/$HASH.0" 2>&1 | tee -a "$LOG/mitm.txt"
adb shell settings put global http_proxy 10.0.2.2:8080
echo "proxy: $(adb shell settings get global http_proxy | tr -d '\r')" | tee -a "$LOG/mitm.txt"

echo "=== 4 open the registration screen ==="
adb shell am force-stop "$PKG" >/dev/null 2>&1
adb shell am start -n "$PKG/.RegisterActivity" 2>&1 | tee "$LOG/start-register.txt"
sleep 8
shot 01-register; dump 01-register
for r in 1 2 3; do
  tap_any "01-register" 'ALLOW' "DON'T ALLOW" 'DENY' 'متابعة' 'استمرار' >/dev/null 2>&1 || true
  dump "01b-$r"
done
shot 02-register-ready; dump 02-register-ready

echo "=== 5 type a referral code ==="
adb shell input swipe 320 520 320 180 300; sleep 2
dump 03-scrolled
for k in 'ZQPRWJBT' 'كود الإحالة' 'كود' 'الإحالة' 'Referral' 'ref'; do
  if tapq "03-scrolled" "$k" 2; then echo "referral field tapped via '$k'" | tee "$LOG/referral-node.txt"; break; fi
done
adb shell input text 'QATEST1'; sleep 3
adb shell input keyevent 111; sleep 1
adb shell input tap 320 90; sleep 6
shot 04-after-code; dump 04-after-code
sleep 4
echo "=== 6 headers captured ==="
grep -c . "$LOG/headers.txt" 2>/dev/null | sed 's/^/header lines: /'
grep -E '^(GET|POST|PUT)' "$LOG/headers.txt" 2>/dev/null | head -20 | tee "$LOG/request-lines.txt"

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
echo "=== screens ==="; ls -l out/*.png 2>/dev/null | wc -l
