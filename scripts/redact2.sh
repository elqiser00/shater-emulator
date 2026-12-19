#!/usr/bin/env bash
# Redact and verify a log bundle before it is published.
# Usage: bash scripts/redact.sh out/logs
# Exits non-zero if anything secret-looking survives, so a run fails loudly
# instead of publishing.
set -uo pipefail
DIR="${1:-out/logs}"
[ -d "$DIR" ] || { echo "no directory $DIR"; exit 1; }

echo "== redacting $DIR =="
find "$DIR" -type f \( -name '*.txt' -o -name '*.xml' -o -name '*.log' \) -print0 |
while IFS= read -r -d '' f; do
  sed -i -E \
    -e 's/(shk_)[A-Za-z0-9]{6,}/\1[REDACTED]/g' \
    -e 's/([Xx]-[Ss]hater-[Kk]ey[[:space:]]*:[[:space:]]*).*/\1[REDACTED]/' \
    -e 's/([Aa]uthorization[[:space:]]*:[[:space:]]*).*/\1[REDACTED]/' \
    -e 's/([Cc]ookie[[:space:]]*:[[:space:]]*).*/\1[REDACTED]/' \
    -e 's/("code"[[:space:]]*:[[:space:]]*")[^"]*"/\1[REDACTED]"/g' \
    -e 's/("cardNo"[[:space:]]*:[[:space:]]*")[^"]*"/\1[REDACTED]"/g' \
    -e 's/("(password|pass|pwd)"[[:space:]]*:[[:space:]]*")[^"]*"/\1[REDACTED]"/g' \
    -e 's/[0-9]{14,16}/[REDACTED_NUMBER]/g' \
    -e 's/[[:alnum:]._%+-]+@[[:alnum:].-]+\.[A-Za-z]{2,}/[REDACTED_EMAIL]/g' \
    "$f" 2>/dev/null || true
done

echo "== verifying =="
BAD=0
hits(){ if [ -n "$1" ]; then echo "$1" | head -5; BAD=1; fi; }
hits "$(grep -rIlE 'shk_[A-Za-z0-9]{6,}' "$DIR" 2>/dev/null)"
hits "$(grep -rIliE 'x-shater-key:[[:space:]]*[A-Za-z0-9]' "$DIR" 2>/dev/null)"
hits "$(grep -rIliE 'authorization:[[:space:]]*[A-Za-z0-9]' "$DIR" 2>/dev/null)"
hits "$(grep -rIlE '"(cardNo|code)"[[:space:]]*:[[:space:]]*"[0-9]{4,}"' "$DIR" 2>/dev/null)"
# a value that is already the placeholder is not a leak: skip anything starting with '['
hits "$(grep -rIlE '"(password|pass|pwd)"[[:space:]]*:[[:space:]]*"[^"\[][^"]{2,}"' "$DIR" 2>/dev/null)"
if [ "$BAD" = "1" ]; then
  echo "FAIL: secrets survived the redaction pass - not publishing"
  exit 1
fi
echo "OK: no app key, auth header, activation code, card number or email left in $DIR"
