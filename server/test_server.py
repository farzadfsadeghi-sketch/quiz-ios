import json, os, threading, unittest, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# Fake Ollama
class FakeOllama(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert body["model"] == "qwen3-vl:32b-instruct"
        assert body["images"] and "TOPMOST" in body["prompt"]
        data = json.dumps({"response": " 12:B "}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(data)))
        self.end_headers(); self.wfile.write(data)
    def log_message(self, *a): pass

fake = ThreadingHTTPServer(("127.0.0.1", 0), FakeOllama)
threading.Thread(target=fake.serve_forever, daemon=True).start()
os.environ["OLLAMA_URL"] = f"http://127.0.0.1:{fake.server_port}"

import server
srv = ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"

def call(path, data=None, ctype="application/json"):
    req = urllib.request.Request(BASE + path, data=data,
                                 headers={"Content-Type": ctype})
    with urllib.request.urlopen(req, timeout=5) as r:
        return r.status, json.loads(r.read())

class TestServer(unittest.TestCase):
    def test_health_config_frame_latest(self):
        self.assertEqual(call("/health")[1], {"ok": True})
        self.assertEqual(call("/config")[1]["next_seconds"], 3.0)
        _, cfg = call("/config", json.dumps({"next_seconds": 5}).encode())
        self.assertEqual(cfg["next_seconds"], 5.0)
        call("/config", json.dumps({"next_seconds": 3}).encode())
        before = call("/latest")[1]["seq"]
        status, latest = call("/frame", b"\xff\xd8fakejpeg", "image/jpeg")
        self.assertEqual((status, latest["answer"], latest["seq"]),
                         (200, "12:B", before + 1))
        self.assertEqual(call("/latest")[1]["answer"], "12:B")

    def test_chatgpt_routing_and_model_allowlist(self):
        seen = {}
        original = server.ask_chatgpt
        server.ask_chatgpt = lambda jpeg: seen.update(jpeg=jpeg) or "3:A"
        try:
            _, cfg = call("/config", json.dumps({"model": "chatgpt"}).encode())
            self.assertEqual(cfg["model"], "chatgpt")
            status, latest = call("/frame", b"\xff\xd8chatgpt", "image/jpeg")
            self.assertEqual((status, latest["answer"]), (200, "3:A"))
            self.assertEqual(seen["jpeg"], b"\xff\xd8chatgpt")
            # Unknown models are not saved.
            _, cfg = call("/config", json.dumps({"model": "nope"}).encode())
            self.assertEqual(cfg["model"], "chatgpt")
        finally:
            server.ask_chatgpt = original
            call("/config", json.dumps(
                {"model": "qwen3-vl:32b-instruct"}).encode())

if __name__ == "__main__":
    unittest.main()
