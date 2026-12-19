#!/usr/bin/env bash
# Diagnostic only: where does the /qa-4d7c1b9ae2f60c58/ path prefix come from?
# Four checks, no app work, no screenshots beyond the terminal state.
set -uo pipefail
APK="${1:-out/app.apk}"
LOG=out/logs
mkdir -p "$LOG"

echo "=== 1 settings get global http_proxy ==="
adb shell settings get global http_proxy | tr -d '\r' | tee "$LOG/proxy-global.txt"
echo "=== 2 getprop proxy/http ==="
adb shell getprop | grep -iE 'proxy|http' | tr -d '\r' | tee "$LOG/proxy-props.txt"
echo "=== 3 /etc/hosts ==="
adb shell cat /etc/hosts | tr -d '\r' | tee "$LOG/hosts.txt"
echo "=== 3b emulator dns / net.dns ==="
adb shell getprop | grep -iE 'dns|net\.' | tr -d '\r' | tee "$LOG/dns.txt"
echo "=== 3c is anything listening that could rewrite? (host side) ==="
(ss -ltnp 2>/dev/null || netstat -ltnp 2>/dev/null) | head -20 | tee "$LOG/listen-host.txt"
echo "=== 4 install and make ONE app request, then show what the app tried ==="
adb install -r "$APK" 2>&1 | tail -2 | tee "$LOG/install.txt"
adb root >/dev/null 2>&1; sleep 3; adb wait-for-device
adb logcat -c >/dev/null 2>&1 || true
adb logcat -v time > "$LOG/logcat.txt" 2>&1 &
LOGPID=$!
adb shell am start -n com.shater.parent/.LoginActivity >/dev/null 2>&1
sleep 12
adb shell am start -n com.shater.parent/.RegisterActivity >/dev/null 2>&1
sleep 8
kill $LOGPID 2>/dev/null || true
echo "--- logcat lines mentioning the api path ---" | tee "$LOG/api-lines.txt"
grep -iE 'api/index\.php|security-policy|app-config|qa-4d7c' "$LOG/logcat.txt" 2>/dev/null | head -20 | tee -a "$LOG/api-lines.txt"
echo "VERDICT: DIAG_DONE"
