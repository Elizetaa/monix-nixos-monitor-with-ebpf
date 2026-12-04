"""HTTP apenas consulta bytes já publicados; requisições não coletam hardware."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlsplit

PROMETHEUS_CONTENT_TYPE = "text/plain; version=0.0.4; charset=utf-8"
JSON_CONTENT_TYPE = "application/json; charset=utf-8"


def servidor(monitor, host="127.0.0.1", port=9108):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = urlsplit(self.path).path
            content_type = JSON_CONTENT_TYPE
            if path == "/api/metrics":
                body = monitor.snapshot()
                status = 200 if body is not None else 503
                if body is None:
                    body = b'{"status":"pending","error":"Primeira coleta em andamento"}'
            elif path == "/metrics":
                body = monitor.prometheus()
                if body is not None:
                    status = 200
                    content_type = PROMETHEUS_CONTENT_TYPE
                else:
                    status = 503
                    content_type = "text/plain; charset=utf-8"
                    body = b"# Primeira coleta em andamento\n"
            elif path == "/healthz":
                ready = monitor.snapshot() is not None
                status = 200 if ready else 503
                body = b'{"status":"ok"}' if ready else b'{"status":"pending"}'
            else:
                status, body = 404, b'{"error":"Endpoint inexistente"}'
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

    return HTTPServer((host, port), Handler)
