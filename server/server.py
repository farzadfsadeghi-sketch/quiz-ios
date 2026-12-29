#!/usr/bin/env python3
"""Quiz iOS frame server. Stdlib only.

Receives a JPEG frame from the iOS broadcast extension, asks Ollama on
master, stores the latest answer for the app's PiP window to poll.
Bind to the Tailscale interface only in production (see README).
"""
import base64, json, os, threading, time, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

OLLAMA_URL = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434")
HOST = os.environ.get("QUIZ_HOST", "127.0.0.1")
PORT = int(os.environ.get("QUIZ_PORT", "8766"))
MAX_FRAME = 8 * 1024 * 1024
OPENAI_MODEL = os.environ.get("OPENAI_MODEL", "gpt-4.1-mini")
OPENAI_API_URL = os.environ.get("OPENAI_API_URL", "https://api.openai.com/v1/responses")
VALID_MODELS = {"qwen3-vl:8b", "qwen3-vl:32b", "qwen3-vl:30b-a3b-instruct", "qwen3-vl:32b-instruct", "chatgpt", "interview"}
INTERVIEW_MODEL = os.environ.get("QUIZ_INTERVIEW_MODEL", "qwen3-vl:32b-instruct")

PROMPT = (
    "This screenshot shows PMP exam-style practice question(s). Read the full "
    "scenario, chart or diagram, and every option carefully before answering. "
    "Answer ONLY the TOPMOST fully visible question. Use that question's own "
    "printed number exactly as shown; if no number is shown, reply with the "
    "answer alone. Reply with ONE answer only, no explanation: single-answer "
    "'N:B'; multiple-response 'N:A,C'; matching 'N: A-3 B-1 C-4 D-2'; "
    "ordering 'N: C>A>D>B'. Use option labels exactly as shown."
)

state = {
    "config": {"next_seconds": 3.0, "model": "qwen3-vl:32b-instruct"},
    "latest": {"answer": "", "seq": 0, "ts": 0.0, "error": ""},
}
lock = threading.Lock()
busy = threading.Lock()  # latest-only: one inference at a time


def ask_ollama(jpeg: bytes, model: str) -> str:
    body = json.dumps({
        "model": model, "prompt": PROMPT, "stream": False,
        "images": [base64.b64encode(jpeg).decode()],
        "options": {"temperature": 0},
    }).encode()
    req = urllib.request.Request(
        OLLAMA_URL.rstrip("/") + "/api/generate", data=body,
        headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=180) as r:
        return json.loads(r.read())["response"].strip()


def ask_chatgpt(jpeg: bytes) -> str:
    """Server-side API integration; ChatGPT web subscriptions are not API keys."""
    api_key = os.environ.get("OPENAI_API_KEY", "").strip()
    if not api_key:
        raise RuntimeError("ChatGPT API not configured: set OPENAI_API_KEY on master")
    payload = {
        "model": OPENAI_MODEL,
        "store": False,
        "input": [{
            "role": "user",
            "content": [
                {"type": "input_text", "text": PROMPT},
                {"type": "input_image", "image_url":
                 "data:image/jpeg;base64," + base64.b64encode(jpeg).decode(), "detail": "high"},
            ],
        }],
    }
    req = urllib.request.Request(
        OPENAI_API_URL, data=json.dumps(payload).encode(),
        headers={"Authorization": "Bearer " + api_key, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=180) as resp:
        data = json.loads(resp.read())
    parts = [
        chunk.get("text", "")
        for item in data.get("output", [])
        if item.get("type") == "message"
        for chunk in item.get("content", [])
        if chunk.get("type") == "output_text"
    ]
    answer = "\\n".join(parts).strip()
    if not answer:
        raise RuntimeError("ChatGPT API returned no answer text")
    return answer


def ask_interview(jpeg: bytes) -> str:
    """Distinct Interview mode uses the configured Ollama vision model."""
    return ask_ollama(jpeg, INTERVIEW_MODEL)


def answer_with_model(jpeg: bytes, model: str) -> str:
    if model == "chatgpt":
        return ask_chatgpt(jpeg)
    if model == "interview":
        return ask_interview(jpeg)
    if model not in VALID_MODELS:
        raise ValueError("Unsupported model: " + model)
    return ask_ollama(jpeg, model)


class Handler(BaseHTTPRequestHandler):
    def _json(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Next-Seconds", str(state["config"]["next_seconds"]))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/health":
            self._json(200, {"ok": True})
        elif self.path == "/config":
            self._json(200, state["config"])
        elif self.path == "/latest":
            with lock:
                self._json(200, dict(state["latest"]))
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        if self.path == "/config":
            try:
                cfg = json.loads(self.rfile.read(length) or b"{}")
                with lock:
                    if "next_seconds" in cfg:
                        state["config"]["next_seconds"] = max(1.0, float(cfg["next_seconds"]))
                    if cfg.get("model"):
                        selected = str(cfg["model"])
                        if selected not in VALID_MODELS:
                            raise ValueError("unsupported model")
                        state["config"]["model"] = selected
                self._json(200, state["config"])
            except Exception as e:
                self._json(400, {"error": str(e)})
            return
        if self.path != "/frame":
            self._json(404, {"error": "not found"}); return
        if length <= 0 or length > MAX_FRAME:
            self._json(413, {"error": "bad frame size"}); return
        jpeg = self.rfile.read(length)
        if not busy.acquire(blocking=False):
            self._json(409, {"error": "busy, frame dropped (latest-only)"}); return
        try:
            model = self.headers.get("X-Model") or state["config"]["model"]
            answer = answer_with_model(jpeg, model)
            with lock:
                state["latest"] = {"answer": answer,
                                    "seq": state["latest"]["seq"] + 1,
                                    "ts": time.time(), "error": ""}
            self._json(200, state["latest"])
        except Exception as e:
            with lock:
                state["latest"]["error"] = str(e)
            self._json(502, {"error": str(e)})
        finally:
            busy.release()

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    print(f"Quiz iOS server on {HOST}:{PORT}, Ollama {OLLAMA_URL}")
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
