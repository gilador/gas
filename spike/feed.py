import hashlib, http.server, json, ssl, sys, threading, functools, os
cert_dir, log_path, name = sys.argv[1:4]
V = "9.9.9"
BODY = b"not an installer\n" * 1000
SUM = ("%s  %s\n" % (hashlib.sha256(b"something else").hexdigest(), name)).encode()
REL = {"tag_name": "v" + V, "html_url": f"https://github.com/gilador/gas/releases/tag/v{V}", "draft": False, "prerelease": False,
       "assets": [{"name": n, "browser_download_url": f"https://github.com/gilador/gas/releases/download/v{V}/{n}"} for n in (name, name + ".sha256")]}

def log(line):
    with open(log_path, "a") as f: f.write(line + "\n")

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def do_GET(self):
        host = self.headers.get("Host", "")
        log(f"{host} GET {self.path} {self.headers.get('User-Agent')}")
        code, body, extra = 404, b"", {}
        if host == "api.github.com" and self.path == "/repos/gilador/gas/releases/latest": code, body = 200, json.dumps(REL).encode()
        elif host == "github.com" and self.path.startswith(f"/gilador/gas/releases/download/v{V}/"):
            code, extra = 302, {"Location": "https://release-assets.githubusercontent.com/" + self.path.rsplit("/", 1)[1]}
        elif host == "release-assets.githubusercontent.com": code, body = 200, SUM if self.path.endswith(".sha256") else BODY
        self.send_response(code)
        for k, v in extra.items(): self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    do_POST = do_GET
    def log_message(self, *a): pass

class S(http.server.ThreadingHTTPServer):
    def handle_error(self, request, address): log(f"ERROR {sys.exc_info()[1]!r}")
    def finish_request(self, request, address):
        request.settimeout(20)
        super().finish_request(request, address)

ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(os.path.join(cert_dir, "server.pem"), os.path.join(cert_dir, "server.key"))
crl = functools.partial(http.server.SimpleHTTPRequestHandler, directory=cert_dir)
class C(crl.func):
    def __init__(self, *a, **k): super().__init__(*a, directory=cert_dir, **k)
    def log_message(self, f, *a): log("CRL " + f % a)
threading.Thread(target=http.server.ThreadingHTTPServer(("127.0.0.1", 8080), C).serve_forever, daemon=True).start()
port = int(os.environ.get("FEED_PORT", "443"))
s = S(("127.0.0.1", port), H)
s.socket = ctx.wrap_socket(s.socket, server_side=True, do_handshake_on_connect=False)
log("READY")
s.serve_forever()
