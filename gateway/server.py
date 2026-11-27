import argparse
import json
import os
import socket
import ssl
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from .contracts import GatewayError, REQUESTS, parse_json, validate_request, validate_result
from .provider import OpenAIProvider
from .state import GatewayState


class GatewayServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, state, provider, telemetry=True):
        self.state = state
        self.provider = provider
        self.telemetry = telemetry
        self.capacity = threading.BoundedSemaphore(4)
        super().__init__(address, GatewayHandler)


class GatewayHandler(BaseHTTPRequestHandler):
    server_version = "Transformation"
    sys_version = ""

    def setup(self):
        self.request.settimeout(12)
        super().setup()

    def log_message(self, *args):
        # Access logs must never include photo data, text, credentials or addresses.
        pass

    def _respond(self, status, data):
        encoded = json.dumps(data, ensure_ascii=False, allow_nan=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(encoded)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(encoded)

    def _body(self, maximum):
        if self.headers.get("Transfer-Encoding") or self.headers.get_content_type() != "application/json":
            raise GatewayError(415, "json_required")
        lengths = self.headers.get_all("Content-Length", [])
        if len(lengths) != 1 or not lengths[0].isdigit() or len(lengths[0]) > 9:
            raise GatewayError(400, "invalid_request")
        size = int(lengths[0])
        if not 1 <= size <= maximum:
            raise GatewayError(413, "request_too_large")
        try:
            supplied = self.rfile.read(size)
            if len(supplied) != size:
                raise ValueError("short body")
            return parse_json(supplied.decode("utf-8"))
        except socket.timeout:
            raise GatewayError(408, "request_timeout") from None
        except (ValueError, UnicodeError, RecursionError):
            raise GatewayError(400, "invalid_request") from None

    def _installation(self):
        authorization = self.headers.get_all("Authorization", [])
        return self.server.state.authenticate(authorization[0] if len(authorization) == 1 else None)

    def _dispatch(self):
        if self.path == "/v1/enroll":
            data = self._body(400)
            if type(data) is not dict or set(data) != {"code"}:
                raise GatewayError(400, "invalid_request")
            return self.server.state.enroll(data["code"])
        if self.path == "/v1/session":
            return {"schema_version": 1, "installation_id": self._installation()}
        if self.path not in REQUESTS:
            raise GatewayError(404, "route_unavailable")
        install = self._installation()
        limit = 880_000 if self.path == "/v1/food/parse" else 24_000
        request = validate_request(self.path, self._body(limit))
        if not self.server.capacity.acquire(blocking=False):
            raise GatewayError(503, "gateway_busy")
        try:
            self.server.state.reserve(install, request["request_id"])
            result = self.server.provider.run(self.path, request)
            return validate_result(self.path, result, request)
        finally:
            self.server.capacity.release()

    def do_POST(self):
        started = time.monotonic()
        status = 200
        try:
            data = self._dispatch()
        except GatewayError as error:
            status = error.status
            data = {"error": {"code": error.code}}
        except Exception:
            status = 500
            data = {"error": {"code": "gateway_error"}}
        try:
            self._respond(status, data)
        except (OSError, TimeoutError):
            pass
        if self.server.telemetry:
            route = self.path if self.path in {*REQUESTS, "/v1/enroll", "/v1/session"} else "unknown"
            print(json.dumps({"route": route, "status": status, "ms": round(1000 * (time.monotonic() - started))}),
                  flush=True)


def main():
    cli = argparse.ArgumentParser(description="Transformation private AI gateway")
    cli.add_argument("--state", default=os.environ.get("TRANSFORMATION_GATEWAY_DB", ".transformation-gateway/state.sqlite3"))
    commands = cli.add_subparsers(dest="command", required=True)
    commands.add_parser("create-enrollment")
    revoke = commands.add_parser("revoke")
    revoke.add_argument("installation_id")
    serve = commands.add_parser("serve")
    serve.add_argument("--host", default="127.0.0.1")
    serve.add_argument("--port", type=int, default=8443)
    serve.add_argument("--tls-cert")
    serve.add_argument("--tls-key")
    serve.add_argument("--behind-proxy", action="store_true")
    serve.add_argument("--install-daily", type=int, default=30)
    serve.add_argument("--gateway-daily", type=int, default=120)
    args = cli.parse_args()
    if args.command == "create-enrollment":
        print(GatewayState(args.state).create_code())
        return
    if args.command == "revoke":
        if not GatewayState(args.state).revoke(args.installation_id):
            cli.exit(1, "Installation not found.\n")
        print("Installation revoked.")
        return

    if args.behind_proxy and (args.host not in ("127.0.0.1", "localhost") or args.tls_cert or args.tls_key):
        cli.error("Proxy mode requires a plain loopback listener behind HTTPS.")
    if not args.behind_proxy and not (args.tls_cert and args.tls_key):
        cli.error("Supply a TLS certificate and its key, or use a trusted HTTPS reverse proxy.")
    if args.install_daily <= 0 or args.gateway_daily <= 0:
        cli.error("Daily quotas must be positive.")
    key = os.environ.get("OPENAI_API_KEY", "").strip()
    if not key:
        cli.error("Set OPENAI_API_KEY in the gateway process environment.")
    state = GatewayState(args.state, install_daily=args.install_daily, gateway_daily=args.gateway_daily)
    with GatewayServer((args.host, args.port), state, OpenAIProvider(key)) as server:
        if not args.behind_proxy:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.minimum_version = ssl.TLSVersion.TLSv1_2
            context.load_cert_chain(args.tls_cert, args.tls_key)
            server.socket = context.wrap_socket(server.socket, server_side=True)
        print(f"Transformation gateway listening on {args.host}:{args.port}.", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
