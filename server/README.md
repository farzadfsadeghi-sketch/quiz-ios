# Quiz iOS server

Python + Playwright (only for the ChatGPT option). Endpoints:
`GET /health`, `GET|POST /config` (`next_seconds`, `model`),
`POST /frame` (JPEG body → answer), `GET /latest`.

Models: `qwen3-vl:8b`, `qwen3-vl:32b`, `qwen3-vl:30b-a3b-instruct`,
`qwen3-vl:32b-instruct` (Ollama on master), and `chatgpt`.

Test: `python3 -m unittest test_server` (uses a fake Ollama and a stubbed
ChatGPT route).

## ChatGPT option (browser on master, no API)
`chatgpt_browser.py` uses Playwright with the installed Microsoft Edge
(`channel="msedge"`, no browser download) and a dedicated persistent
profile in `chatgpt-profile\` beside the server. The Edge window is
visible on master while it works.

One-time setup on master (Farzad signs in himself; no password is read or
stored by this code, and login/CAPTCHA is never bypassed):

1. `python -m pip install playwright`
2. `python C:\Users\farza\quiz-ios-server\open_chatgpt_setup.py`
3. Sign in to ChatGPT in the Edge window that opens, then close it.

Until that sign-in exists, ChatGPT frames return a clear
"ChatGPT sign-in needed on master" error in `/latest`; the local Ollama
models keep working regardless.

## Deploy on master
1. Copy this folder to `C:\Users\farza\quiz-ios-server\`.
2. Run bound to master's Tailscale IP only, never the LAN/internet:
   `set QUIZ_HOST=100.95.91.112 && set QUIZ_PORT=8766 && python server.py`
   (Ollama is reached at `http://127.0.0.1:11434` by default.)
   The `QuizIOSServer` scheduled task (interactive, at logon) runs this.
3. Windows Firewall: allow inbound TCP 8766 only from the phone's
   Tailscale IP `100.87.230.112`.

No authentication is built in; the Tailscale-only bind + firewall rule is
the access control. Do not port-forward 8766.
