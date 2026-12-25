"""Loopback fixture for Discovery, OAuth2 refresh, and API calls."""
import json
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, unquote, urlsplit


class Handler(BaseHTTPRequestHandler):
    def send_payload(self, status, payload=None, raw=None):
        body = raw if raw is not None else (
            json.dumps(payload, ensure_ascii=False).encode("utf-8")
            if payload is not None else b""
        )
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/discovery":
            self.send_payload(200, {
                "kind": "discovery#restDescription",
                "rootUrl": f"http://127.0.0.1:{self.server.server_port}/",
                "servicePath": "v1/",
                "parameters": {"tag": {"location": "query", "repeated": True}},
                "schemas": {"Item": {"type": "object", "properties": {
                    "name": {"type": "string"},
                }}},
                "methods": {
                    "status": {"id": "mock.status", "path": "status", "httpMethod": "GET"},
                },
                "resources": {"catalog": {"resources": {"items": {"methods": {
                    "get": {
                        "id": "mock.catalog.items.get", "path": "items/{name}",
                        "httpMethod": "GET",
                        "parameters": {"name": {"location": "path", "required": True}},
                        "response": {"$ref": "Item"},
                    },
                    "create": {
                        "id": "mock.catalog.items.create", "path": "{+parent}/items",
                        "httpMethod": "POST",
                        "parameters": {"parent": {"location": "path", "required": True}},
                        "request": {"$ref": "Item"},
                    },
                }}}}},
            })
        elif url.path == "/v1/status":
            self.send_payload(204)
        elif (url.path == "/v1/items/private"
              and self.headers.get("Authorization") == "Bearer mock-access"):
            self.send_payload(403, {"error": {"message": "Insufficient scope"}})
        elif url.path == "/v1/items/missing":
            self.send_payload(404, {"error": {"message": "Item not found"}})
        elif url.path == "/v1/items/bad-response":
            self.send_payload(200, raw=b"<not JSON>")
        elif url.path == "/v1/items/unavailable":
            self.send_payload(503, raw=b"Unavailable")
        elif url.path.startswith("/v1/items/"):
            self.send_payload(200, {
                "name": unquote(url.path.removeprefix("/v1/items/")),
                "tags": parse_qs(url.query).get("tag", []),
            })
        else:
            self.send_payload(404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.path == "/token" and parse_qs(body.decode()).get("refresh_token") == ["mock-refresh"]:
            self.send_payload(200, {"access_token": "mock-access", "expires_in": 3600})
        elif self.path == "/v1/catalog/demo/items":
            if self.headers.get("Authorization") == "Bearer mock-access":
                self.send_payload(201, {"name": json.loads(body)["name"], "authorized": True})
            else:
                self.send_payload(401, {"error": {"message": "Bearer token missing"}})
        else:
            self.send_payload(404)


if __name__ == "__main__":
    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        print(server.server_port, flush=True)
        server.serve_forever()
