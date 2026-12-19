#!/usr/bin/env python3
# Throwaway server for the emulator. Logs every request the app makes, and
# answers the activation-code verify endpoint with an explicit rejection so the
# app's own invalid-code path is exercised.
import http.server, json

REJECT = {
    "status": False, "ok": False, "success": False, "valid": False,
    "code": "invalid_code", "error": "invalid_code", "error_code": "invalid_code",
    "message": "الكود غير صحيح", "msg": "الكود غير صحيح",
    "data": {"valid": False, "code": "invalid_code", "message": "الكود غير صحيح"},
    "errors": {"code": ["الكود غير صحيح"]},
}
OK = {"status": True, "ok": True, "success": True, "data": {}}


def log(line):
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
        payload = REJECT if ("verify" in low or "otp" in low or "code" in low) else OK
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
