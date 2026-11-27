from http.server import HTTPServer, BaseHTTPRequestHandler
import time

class SlowHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        time.sleep(10)

        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"Slow response")

server = HTTPServer(("0.0.0.0", 9000), SlowHandler)
print("Serveur lent demarre sur le port 9000...")
server.serve_forever()
