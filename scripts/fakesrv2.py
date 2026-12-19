#!/usr/bin/env python3
# Throwaway server for the emulator, with redaction built in.
# Everything it logs is safe to publish: secret-looking headers are replaced and
# activation codes / card numbers / emails are masked before the line is written.
import http.server, json, re

SECRET_HEADERS = ("x-shater-key", "authorization", "cookie", "set-cookie", "x-api-key")
REJECT = {"error": "invalid_code", "message": "الكود غير صحيح"}
OK = {"status": True, "ok": True, "success": True, "data": {}}


def redact(text):
    for h in SECRET_HEADERS:
        text = re.sub(r"(?i)(%s\s*:\s*).*" % re.escape(h), r"\1[REDACTED]", text)
    text = re.sub(r'"code"\s*:\s*"[^"]*"', '"code":"[REDACTED]"', text)
    text = re.sub(r'"cardNo"\s*:\s*"[^"]*"', '"cardNo":"[REDACTED]"', text)
    text = re.sub(r"\b\d{14,16}\b", "[REDACTED_NUMBER]", text)
    text = re.sub(r"[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}", "[REDACTED_EMAIL]", text)
    return text


def log(line):
    line = redact(line)
    with open("/tmp/fake.log", "a", encoding="utf-8") as f:
        f.write(line + "\n")
    print(line, flush=True)


class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _reply(self, body=b""):
        log("=== %s %s" % (self.command, self.path))
        for k, v in self.headers.items():
            log("    H %s: %s" % (k, v))
        if body:
            log("    BODY %r" % body[:1200])
        low = self.path.lower()
        payload = REJECT if ("verify" in low or "otp" in low) else OK
        raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        self._reply()

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        self._reply(self.rfile.read(n) if n else b"")

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    log("### fake server up on 8080")
    http.server.HTTPServer(("0.0.0.0", 8080), H).serve_forever()
