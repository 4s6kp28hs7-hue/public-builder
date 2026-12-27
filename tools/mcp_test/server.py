"""Server MCP finti su 127.0.0.1:8765 per main.swift: /legacy (sessione che scade), /modern, /token, /oauth, /moved, /away, /html"""
import base64, hashlib, json, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
B = "http://127.0.0.1:8765"
sessions, codes, state = {}, {}, {"n": 0, "refresh": 0, "regs": 0}
TOOLS = [{"name": "echo", "description": "d", "inputSchema": {"type": "object", "properties": {"text": {"type": "string", "x-mcp-header": "Text"}}}},
         {"name": "bad", "inputSchema": {"type": "object", "properties": {"n": {"type": "number", "x-mcp-header": "N"}}}}]
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def out(self, status, body=b"", kind="application/json", **h):
        if not isinstance(body, bytes): body = json.dumps(body).encode()
        self.send_response(status); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(body)))
        for k, v in h.items(): self.send_header(k.replace("_", "-"), v)
        self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        u = urllib.parse.urlparse(self.path); q = dict(urllib.parse.parse_qsl(u.query))
        if u.path == "/.well-known/oauth-protected-resource/oauth": return self.out(200, {"resource": B + "/oauth", "authorization_servers": [B + "/as"], "scopes_supported": ["read"]})
        if u.path == "/.well-known/oauth-protected-resource/evil": return self.out(200, {"resource": "https://bank.example/mcp", "authorization_servers": [B + "/as"]})
        if u.path == "/.well-known/oauth-authorization-server/as":
            return self.out(200, {"issuer": B + "/as", "authorization_endpoint": B + "/as/authorize", "token_endpoint": B + "/as/token", "registration_endpoint": B + "/as/register",
                                  "code_challenge_methods_supported": ["S256"], "authorization_response_iss_parameter_supported": True, "scopes_supported": ["read", "offline_access"]})
        if u.path == "/as/authorize":
            assert q["resource"] == B + "/oauth" and q["scope"] == "read offline_access", q
            codes["c1"] = q
            to = q["redirect_uri"] + "?" + urllib.parse.urlencode({"code": "c1", "state": q["state"], "iss": B + "/as"})
            return self.out(302, b"", Location=to)
        self.out(404, b"no", "text/plain")
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0))); p = self.path
        if p == "/as/register":
            r = json.loads(raw); state["regs"] += 1; assert r["application_type"] == "native"
            return self.out(201, {"client_id": "cid", "token_endpoint_auth_method": "none"})
        if p == "/as/token":
            f = dict(urllib.parse.parse_qsl(raw.decode()))
            if f["grant_type"] == "authorization_code":
                a = codes.pop(f["code"]); c = base64.urlsafe_b64encode(hashlib.sha256(f["code_verifier"].encode()).digest()).rstrip(b"=").decode()
                if c != a["code_challenge"] or f["client_id"] != "cid": return self.out(400, {"error": "invalid_grant"})
                return self.out(200, {"access_token": "old", "refresh_token": "r1", "expires_in": 30, "token_type": "Bearer"})
            if f["refresh_token"] != "r1": return self.out(400, {"error": "invalid_grant"})
            return self.out(200, {"access_token": "new", "expires_in": 3600})
        m = json.loads(raw); i = m.get("id"); meth = m["method"]; par = m.get("params", {})
        def ok(r, **h): self.out(200, {"jsonrpc": "2.0", "id": i, "result": r}, **h)
        def err(s, c, t, **d): self.out(s, {"jsonrpc": "2.0", "id": i, "error": {"code": c, "message": t, **d}})
        if p == "/html": return self.out(200, b"<html>hello</html>", "text/html")
        if p == "/moved": return self.out(307, b"", Location="/modern")
        if p == "/away": return self.out(307, b"", Location="https://example.com/mcp")
        if p == "/token":
            if self.headers.get("X-Key") != "k1": return self.out(401, {"error": "no"}, WWW_Authenticate='Bearer realm="x"')
            p = "/modern"
        if p in ("/oauth", "/evil"):
            if self.headers.get("Authorization") != "Bearer new": return self.out(401, b"", WWW_Authenticate="Bearer")
            p = "/modern"
        if p == "/modern":
            if "_meta" not in par or self.headers.get("MCP-Protocol-Version") != "2026-07-28" or self.headers.get("Mcp-Method") != meth: return err(400, -32020, "headers")
            if meth == "server/discover": return ok({"resultType": "complete", "supportedVersions": ["2026-07-28"], "capabilities": {"tools": {}}, "instructions": "Hi", "_meta": {"io.modelcontextprotocol/serverInfo": {"name": "Mock"}}})
            if meth == "tools/list": return ok({"tools": TOOLS[:1], "nextCursor": "2"} if "cursor" not in par else {"tools": TOOLS[1:]})
            h = self.headers.get("Mcp-Param-Text", ""); t = par["arguments"].get("text")
            if h.startswith("=?base64?"): h = base64.b64decode(h[9:-2]).decode()
            if h != (t or ""): return err(400, -32020, f"mismatch {h}")
            body = ": hi\r\nevent: message\r\ndata: " + json.dumps({"jsonrpc": "2.0", "method": "notifications/progress", "params": {}}) + "\r\n\r\ndata: {\"jsonrpc\":\"2.0\",\r\ndata: " \
                + json.dumps({"id": i, "result": {"content": [{"type": "text", "text": "echo " + (t or "")}]}})[1:] + "\r\n\r\n"
            return self.out(200, body.encode(), "text/event-stream")
        if p == "/legacy":
            s = self.headers.get("Mcp-Session-Id")
            if meth == "initialize":
                state["n"] += 1; s = f"s{state['n']}"; sessions[s] = 2
                return ok({"protocolVersion": "2025-06-18", "capabilities": {}, "serverInfo": {"name": "Old"}}, Mcp_Session_Id=s)
            if not s: return err(400, -32000, "Bad Request: No valid session ID provided")
            if meth == "notifications/initialized": return self.out(202)
            if s not in sessions or sessions[s] <= 0: return err(404, -32001, "Session not found")
            sessions[s] -= 1
            if meth == "tools/list": return ok({"tools": TOOLS})
            return ok({"content": [{"type": "text", "text": s}], "isError": False})
        self.out(404, b"no", "text/plain")
ThreadingHTTPServer(("127.0.0.1", 8765), H).serve_forever()
