# Receives the widget pictures from the simulator or emulator: POST /name.png
import http.server, os, re, sys
folder = sys.argv[1]
os.makedirs(folder, exist_ok=True)
class Shots(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        name = re.sub(r'[^\w.-]', '_', self.path.strip('/'))
        data = self.rfile.read(int(self.headers['Content-Length']))
        open(os.path.join(folder, name), 'wb').write(data)
        self.send_response(200); self.end_headers()
http.server.HTTPServer(('0.0.0.0', 8099), Shots).serve_forever()
