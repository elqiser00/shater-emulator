#!/usr/bin/env python3
# Fake server for the emulator. /api/security-policy returns the exact shape the
# live server returns (fetched from https://elqiser.alwaysdata.net/api/security-policy
# on 2026-12-18) with every check disabled, so the app's policy gate opens.
# Everything it logs is redacted before it is written.
import http.server, json, re

SECRET_HEADERS = ("x-shater-key", "authorization", "cookie", "set-cookie", "x-api-key")

POLICY = {
    "ok": True,
    "version": 2,
    "checks": [
        {"id": "adb", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: تصحيح USB شغال. اقفله وجرّب تاني."},
        {"id": "developer_options", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: وضع المطور شغال. اقفله وجرّب تاني."},
        {"id": "vpn", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: VPN شغال. اقفله وجرّب تاني."},
        {"id": "root", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: الجهاز معمول له روت."},
        {"id": "emulator", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: التطبيق شغال على محاكي."},
        {"id": "proxy", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: بروكسي شغال على الشبكة. اقفله وجرّب تاني."},
        {"id": "user_ca", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: فيه شهادة أمان مضافة على الجهاز. شيلها وجرّب تاني."},
        {"id": "debugger", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: التطبيق مفتوح تحته ديبجر. اقفله وافتح التطبيق تاني."},
        {"id": "hook", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: الجهاز فيه أداة تعديل شغالة."},
        {"id": "clone", "enabled": False, "message": "التطبيق مقفول حماية حسابك: التطبيق شغال من نسخة مستنسخة."},
        {"id": "private_dns", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: DNS خاص شغال."},
        {"id": "mock_location", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: الموقع المزيّف شغال."},
        {"id": "overlay", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: فيه تطبيق تاني بيرسم فوق الشاشة."},
        {"id": "hostname", "enabled": False, "message": "التطبيق مقفول لحماية حسابك: اسم الجهاز مش مطابق."},
    ],
    "server_flags": [],
}
REJECT = {"error": "invalid_code", "message": "الكود غير صحيح"}
OK = {"ok": True, "status": True, "success": True, "data": {}}


def redact(text):
    for h in SECRET_HEADERS:
        text = re.sub(r"(?i)(%s\s*:\s*).*" % re.escape(h), r"\1[REDACTED]", text)
    for k in ("code", "cardNo", "password", "pass", "pwd"):
        text = re.sub(r'"%s"\s*:\s*"[^"]*"' % k, '"%s":"[REDACTED]"' % k, text)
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
            log("    BODY %r" % body[:1500])
        low = self.path.lower()
        body_text = body.decode("utf-8", "replace") if body else ""
        if "security-policy" in low:
            payload = POLICY
        elif "referral/check" in low:
            payload = {"valid": True, "name": "QA Referrer"}
        elif "otp/request" in low:
            # a.b.b() wants 2xx and "ok":true; the email comes back in the body
            payload = {"ok": True, "email": "qa019@example.com", "purpose": "signup"}
        elif "login" in low:
            # LoginActivity wants ok + token + user{role:parent|admin}; anything else is refused
            payload = {"ok": True, "token": "qa-token", "refresh_token": "qa-refresh",
                       "user": {"id": 1, "name": "QA Test", "phone": "${QA_PHONE:-0000000000}",
                                "role": "parent", "email": "qa019@example.com"}}
        elif "register" in low:
            payload = {"ok": True, "token": "qa-token", "access_token": "qa-token",
                       "refresh_token": "qa-refresh", "name": "QA Test",
                       "phone": "${QA_PHONE:-0000000000}", "role": "parent",
                       "user": {"id": 1, "name": "QA Test", "phone": "${QA_PHONE:-0000000000}", "role": "parent"}}
        elif "otp/verify" in low:
            # one code is accepted so the flow can reach the register call, every other is refused
            payload = {"ok": True, "verify_token": "qa-verify-token"} if "111111" in body_text else REJECT
        else:
            payload = OK
        mode = ""
        try:
            mode = open("/tmp/fake-mode").read().strip()
        except Exception:
            mode = ""
        if mode == "503" and "security-policy" not in low:
            payload = {"ok": False, "maintenance": True}
            raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(503)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
            return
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
    log("### fake server up on 8080 (real policy, valid referral, otp/request ok, 111111 accepted)")
    http.server.HTTPServer(("0.0.0.0", 8080), H).serve_forever()
