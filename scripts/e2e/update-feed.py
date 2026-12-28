"""Stands in for GitHub on a test machine: the latest release of gas, its downloads, and nothing else."""
import argparse
import json
import re
import ssl
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from socketserver import TCPServer

REPO = "https://github.com/gilador/gas"


def version(text):
    if not re.fullmatch(r"\d+(\.\d+){1,3}", text):
        raise argparse.ArgumentTypeError(f"bad version '{text}'")
    return text


def number(text):
    parts = [int(part) for part in text.split(".")]
    return parts + [0] * (4 - len(parts))


def read_files(folder, release, corrupt):
    files = {file.name: file.read_bytes() for file in folder.iterdir() if file.is_file()}
    installers = [name for name in (f"gas-{release}.pkg", f"gas-{release}-windows-x64.exe") if name in files]
    if not installers:
        sys.exit(f"update-feed.py: no installer of {release} in {folder}")
    for name in installers:
        if name + ".sha256" not in files:
            sys.exit(f"update-feed.py: missing {name}.sha256")
        if corrupt:
            files[name] = files[name][:-1] + bytes([files[name][-1] ^ 0xFF])
    return files


def make_handler(release, files, log):
    downloads = f"/gilador/gas/releases/download/v{release}/"
    latest = json.dumps({
        "tag_name": f"v{release}", "html_url": f"{REPO}/releases/tag/v{release}", "draft": False, "prerelease": False,
        "assets": [{"name": name, "browser_download_url": f"{REPO}/releases/download/v{release}/{name}"} for name in sorted(files)],
    }).encode()

    def answer(host, path):
        name = path.rsplit("/", 1)[-1]
        if host == "api.github.com" and path == "/repos/gilador/gas/releases/latest":
            return 200, latest, None
        if host == "github.com" and path == "/gilador/gas/releases/latest":
            return 302, b"", f"{REPO}/releases/tag/v{release}"
        if host == "github.com" and path == downloads + name and name in files:
            return 302, b"", f"https://release-assets.githubusercontent.com/{name}"
        if host == "release-assets.githubusercontent.com" and path == "/" + name and name in files:
            return 200, files[name], None
        return 404, b"", None

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def do_GET(self):
            host = self.headers.get("Host", "").split(":")[0]
            log(f"{host} {self.command} {self.path} {self.headers.get('User-Agent', '')}")
            status, body, location = answer(host, self.path) if self.command == "GET" else (404, b"", None)
            self.send_response(status)
            if location:
                self.send_header("Location", location)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)

        do_POST = do_GET

        def log_message(self, *_):
            pass

    return Handler


def make_crl_handler(crl):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            found = self.path == "/ca.crl"
            self.send_response(200 if found else 404)
            self.send_header("Content-Length", str(len(crl) if found else 0))
            self.end_headers()
            if found:
                self.wfile.write(crl)

        def log_message(self, *_):
            pass

    return Handler


class Server(ThreadingHTTPServer):
    daemon_threads = True
    log = None

    def server_bind(self):
        # HTTPServer also looks up this machine's name, which can take many seconds on a Mac.
        TCPServer.server_bind(self)

    def finish_request(self, request, address):
        request.settimeout(20)
        super().finish_request(request, address)

    def handle_error(self, request, address):
        if self.log:
            self.log(f"ERROR {sys.exc_info()[1]!r}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True, type=version)
    parser.add_argument("--installed", required=True, type=version)
    parser.add_argument("--files", required=True, type=Path)
    parser.add_argument("--cert", required=True, type=Path)
    parser.add_argument("--log", required=True, type=Path)
    parser.add_argument("--port", type=int, default=443)
    parser.add_argument("--crl-port", type=int, default=8080)
    parser.add_argument("--corrupt", action="store_true")
    args = parser.parse_args()
    if number(args.version) <= number(args.installed):
        sys.exit(f"update-feed.py: {args.version} is not newer than {args.installed}")
    files = read_files(args.files, args.version, args.corrupt)

    lock = threading.Lock()

    def log(line):
        with lock, args.log.open("a", encoding="utf-8", newline="\n") as file:
            file.write(line + "\n")

    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(args.cert / "server.pem", args.cert / "server.key")
    crl = Server(("127.0.0.1", args.crl_port), make_crl_handler((args.cert / "ca.crl").read_bytes()))
    threading.Thread(target=crl.serve_forever, daemon=True).start()
    feed = Server(("127.0.0.1", args.port), make_handler(args.version, files, log))
    feed.log = log
    # The handshake waits for the client in the request's own thread, so a stuck one blocks nobody else.
    feed.socket = context.wrap_socket(feed.socket, server_side=True, do_handshake_on_connect=False)
    log("READY")
    feed.serve_forever()


if __name__ == "__main__":
    main()
