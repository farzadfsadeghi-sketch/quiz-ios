#!/usr/bin/env python3
"""ChatGPT web backend for Quiz on Master, without OpenAI API.

Visible Edge browser, a dedicated local profile, and Playwright.
A human must sign in on the Master desktop the first time. Never
automates login, CAPTCHA, or authentication challenges.
"""
import os
import tempfile
import time
from pathlib import Path

PROFILE_DIR = os.environ.get(
    "QUIZ_CHATGPT_PROFILE", str(Path(__file__).parent / "chatgpt-profile"))
CHATGPT_URL = os.environ.get("QUIZ_CHATGPT_URL", "https://chatgpt.com/")
TIMEOUT_S = float(os.environ.get("QUIZ_CHATGPT_TIMEOUT", "90"))


def composer(page):
    for selector in ("#prompt-textarea",
                     "div[contenteditable='true'][data-virtualkeyboard='true']",
                     "div[contenteditable='true']", "textarea"):
        element = page.locator(selector).first
        try:
            if element.count() and element.is_visible():
                return element
        except Exception:
            continue
    return None


def ask_chatgpt(jpeg: bytes, prompt: str) -> str:
    from playwright.sync_api import sync_playwright

    with tempfile.NamedTemporaryFile(suffix=".jpg", delete=False) as f:
        f.write(jpeg)
        filepath = f.name
    try:
        with sync_playwright() as pw:
            # Each inference uses the same saved login session. The window is
            # visible to the signed-in user on the Master desktop.
            browser = pw.chromium.launch_persistent_context(
                PROFILE_DIR, channel="msedge", headless=False,
                viewport={"width": 1280, "height": 900})
            try:
                page = browser.pages[0] if browser.pages else browser.new_page()
                page.goto(CHATGPT_URL, wait_until="domcontentloaded", timeout=60000)
                deadline = time.monotonic() + 25
                while time.monotonic() < deadline and composer(page) is None:
                    page.wait_for_timeout(1000)
                if composer(page) is None:
                    raise RuntimeError(
                        "ChatGPT login needed on Master: run "
                        "open_chatgpt_setup.py and sign in in the Edge window")

                before = page.locator("[data-message-author-role='assistant']").count()
                uploader = page.locator("input[type='file']").first
                if uploader.count() == 0:
                    raise RuntimeError("ChatGPT image upload field not found")
                uploader.set_input_files(filepath)
                page.wait_for_timeout(1800)
                entry = composer(page)
                if entry is None:
                    raise RuntimeError("ChatGPT composer disappeared")
                entry.fill(prompt)
                send = page.locator(
                    "button[data-testid='send-button'], "
                    "button[aria-label='Send prompt'], "
                    "button[aria-label='Send']").first
                if send.count() and send.is_enabled():
                    send.click()
                else:
                    entry.press("Enter")

                end = time.monotonic() + TIMEOUT_S
                last = ""
                stable_at = None
                while time.monotonic() < end:
                    replies = page.locator("[data-message-author-role='assistant']")
                    if replies.count() > before:
                        text = replies.last.inner_text().strip()
                        if text and text == last:
                            if stable_at is not None and time.monotonic() - stable_at >= 4:
                                return text
                            if stable_at is None:
                                stable_at = time.monotonic()
                        else:
                            last, stable_at = text, None
                    page.wait_for_timeout(1000)
                if last:
                    return last
                raise RuntimeError("No ChatGPT response; inspect Edge window on Master")
            finally:
                browser.close()
    finally:
        try:
            os.unlink(filepath)
        except OSError:
            pass
