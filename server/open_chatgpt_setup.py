#!/usr/bin/env python3
"""One-time ChatGPT sign-in for Quiz on master.

Opens the dedicated Edge profile used by chatgpt_browser.py at
chatgpt.com. Sign in yourself in that window (including any verification
code), then close the window. No password is read or stored by this script;
Edge keeps the session in the profile folder.
"""
from chatgpt_browser import PROFILE_DIR, CHATGPT_URL

from playwright.sync_api import sync_playwright

with sync_playwright() as pw:
    context = pw.chromium.launch_persistent_context(
        PROFILE_DIR, channel="msedge", headless=False,
        viewport={"width": 1280, "height": 900})
    page = context.pages[0] if context.pages else context.new_page()
    page.goto(CHATGPT_URL)
    print("Sign in to ChatGPT in the Edge window, then close it.")
    try:
        page.wait_for_event("close", timeout=0)
    except Exception:
        pass
    context.close()
print("Done. Quiz can now use the ChatGPT model option.")
