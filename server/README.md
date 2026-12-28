# Quiz iOS server

Stdlib-only Python. Endpoints: `GET /health`, `GET|POST /config`
(`next_seconds`, `model`), `POST /frame` (JPEG body → answer),
`GET /latest`.

Test: `python3 -m unittest test_server` (uses a fake Ollama).

## Deploy on master (needs Farzad's go-ahead — not done yet)
Exact changes required:
1. Copy this folder to master, e.g. `C:\Users\farza\quiz-ios-server\`.
2. Run bound to master's Tailscale IP only, never the LAN/internet:
   `set QUIZ_HOST=100.95.91.112 && python server.py`
   (Ollama is reached at `http://127.0.0.1:11434` by default.)
3. Windows Firewall: allow inbound TCP 8766 only on the Tailscale
   interface / from the phone's Tailscale IP `100.87.230.112`.
4. Optional autostart: a scheduled task at logon running the command
   above. Without it, start the server manually before a practice session.

No authentication is built in; the Tailscale-only bind + firewall rule is
the access control. Do not port-forward 8766.
