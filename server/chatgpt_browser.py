#!/usr/bin/env python3
"""ChatGPT via a visible Edge browser profile on master (no API).

Uses Playwright with the installed Microsoft Edge (channel="msedge") and a
dedicated persistent profile next to this file. Farzad signs in once himself
(run open_chatgpt_setup.py on master); no password is handled or stored by
this code, and login/CAPTCHA screens are never bypassed -- if the composer
is not available, a clear sign-in-needed error is raised for /latest.
"""
import os, tempfile, time

PROFILE_DIR = os.environ.get(
    "QUIZ_CHATGPT_PROFILE",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "chatgpt-profile"))
CHATGPT_URL = os.environ.get("QUIZ_CHATGPT_URL", "https://chatgpt.com/")
TIMEOUT_S = float(os.environ.get("QUIZ_CHATGPT_TIMEOUT", "150"))

SIGN_IN_NEEDED = (
    "ChatGPT sign-in needed on master: run open_chatgpt_setup.py in "
    "C:\\Users\\farza\\quiz-ios-server, sign in to ChatGPT in the Edge "
    "window that opens, then try again.")


def _composer(page):
    for sel in ("#prompt-textarea",
                "div[contenteditable='true'][data-virtualkeyboard='true']",
                "div[contenteditable='true']",
                "textarea"):
        loc = page.locator(sel).first
        try:
            if loc.count() and loc.is_visible():
                return loc
        except Exception:
            continue
    return None


def ask_chatgpt(jpeg: bytes, prompt: str) -> str:
    try:
        from playwright.sync_api import sync_playwright
    except ImportError as e:
        raise RuntimeError(
            "Playwright is not installed on master "
            "(python -m pip install playwright).") from e

    tmp = None
    try:
        with tempfile.NamedTemporaryFile(
                suffix=".jpg", delete=False) as f:
            f.write(jpeg)
            tmp = f.name
        with sync_playwright() as pw:
            # Visible window on master: practice use only, nothing hidden.
            context = pw.chromium.launch_persistent_context(
                PROFILE_DIR, channel="msedge", headless=False,
                viewport={"width": 1280, "height": 900})
            try:
                page = context.pages[0] if context.pages else context.new_page()
                page.goto(CHATGPT_URL, wait_until="domcontentloaded",
                          timeout=60000)
                deadline = time.time() + 30
                composer = None
                while time.time() < deadline:
                    composer = _composer(page)
                    if composer is not None:
                        break
                    page.wait_for_timeout(1000)
                if composer is None:
                    raise RuntimeError(SIGN_IN_NEEDED)

                before = page.locator(
                    "[data-message-author-role='assistant']").count()

                file_input = page.locator("input[type='file']").first
                if file_input.count() == 0:
                    raise RuntimeError(
                        "ChatGPT upload control not found; the page layout "
                        "may have changed or sign-in is incomplete.")
                file_input.set_input_files(tmp)
                page.wait_for_timeout(2000)

                composer = _composer(page)
                if composer is None:
                    raise RuntimeError(SIGN_IN_NEEDED)
                composer.click()
                composer.fill(prompt)

                send = page.locator(
                    "button[data-testid='send-button'], "
                    "button[aria-label='Send prompt'], "
                    "button[aria-label='Send']").first
                if send.count() and send.is_enabled():
                    send.click()
                else:
                    page.keyboard.press("Enter")

                # Wait for a new assistant message, then for its text to
                # stop changing (streaming finished).
                deadline = time.time() + TIMEOUT_S
                last_text, stable_since = "", None
                while time.time() < deadline:
                    msgs = page.locator(
                        "[data-message-author-role='assistant']")
                    if msgs.count() > before:
                        text = msgs.nth(msgs.count() - 1).inner_text().strip()
                        if text and text == last_text:
                            if stable_since and time.time() - stable_since >= 3:
                                return text
                            stable_since = stable_since or time.time()
                        else:
                            last_text, stable_since = text, None
                    page.wait_for_timeout(1000)
                if last_text:
                    return last_text
                raise RuntimeError(
                    "ChatGPT did not return an answer in time; check the "
                    "Edge window on master.")
            finally:
                context.close()
    finally:
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass
