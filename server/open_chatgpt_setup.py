#!/usr/bin/env python3
"""One-time interactive ChatGPT sign-in (run locally on Master)."""
from playwright.sync_api import sync_playwright
from chatgpt_browser import PROFILE_DIR, CHATGPT_URL

with sync_playwright() as pw:
    browser = pw.chromium.launch_persistent_context(
        PROFILE_DIR, channel="msedge", headless=False)
    page = browser.pages[0] if browser.pages else browser.new_page()
    page.goto(CHATGPT_URL)
    print("Sign in to ChatGPT in Edge. Close that browser window when ready.")
    try:
        page.wait_for_event("close", timeout=0)
    except Exception:
        pass
    browser.close()
