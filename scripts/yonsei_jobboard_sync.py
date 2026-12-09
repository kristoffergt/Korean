#!/usr/bin/env python3
"""
Syncs the login-gated Yonsei GSIS CDC Job/Internship Board into the
Productivity Tracker app.

Signing in: the CDC session runs out, and Chrome no longer fills in a saved
password while it runs without a window, so the script signs in itself with
the CDC ID and password kept in the Mac's own Keychain (a generic password,
service "yonsei-cdc-jobboard"). They are read with /usr/bin/security only
when a sign-in is needed, typed into the login form and nothing else: never
written to disk, printed, logged or sent anywhere but the CDC's own login
page. Nothing secret is in this file (it is in a public repo). To save them,
run this yourself once in Terminal, with your CDC ID in place of YOUR_ID; it
asks for the password without showing it:
  security add-generic-password -s yonsei-cdc-jobboard -a YOUR_ID -T /usr/bin/security -w
(-T lets the security tool read it back without a Keychain prompt; to change
the password later, delete the item in Keychain Access and run it again.)

It uses a Chrome profile stored in a directory of its own
(CHROME_PROFILE_DIR below), completely separate from Chrome's normal
multi-profile folder (~/Library/Application Support/Google/Chrome). This
matters because Chrome's "only one process per profile" lock applies to that
whole shared folder, not per-profile -- so a profile living inside it would
still collide with your regular, everyday Chrome any time it happens to be
open. A fully separate directory has no such lock to collide with, so this
can run headless without ever touching or being blocked by your normal
browsing.

This is NOT scheduled by anything on this machine (no launchd/cron job) --
it's triggered on demand from the Productivity Tracker site itself, via a
yonseijobsync:// link that a tiny local launcher app
(~/Applications/YonseiJobSync.app) hands off to this script. That link
appears both as a manual "Update now" button and an automatic once-per-day
trigger, both gated client-side to a specific account.

One-time setup:
  1. pip install playwright
     playwright install chrome
  2. Save the CDC ID and password in the Keychain (the command above).
  3. That's it: every run signs in by itself when the session has run out.

Run manually:
  python3 yonsei_jobboard_sync.py
"""

import os
import re
import ssl
import sys
import json
import time
import base64
import subprocess
import urllib.request
import urllib.error

from playwright.sync_api import sync_playwright

# The python.org macOS installer (as opposed to Homebrew/system Python)
# doesn't wire up root certificates by default, which makes urllib's HTTPS
# verification fail with CERTIFICATE_VERIFY_FAILED. Using certifi's bundle
# explicitly sidesteps that regardless of how Python was installed, instead
# of relying on someone remembering to run "Install Certificates.command".
try:
    import certifi
    SSL_CONTEXT = ssl.create_default_context(cafile=certifi.where())
except ImportError:
    SSL_CONTEXT = None

LOGIN_URL = "https://gsis1.yonsei.ac.kr/cdc/member.asp?mid=n00_02"
BOARD_PAGE_URL = "https://gsis1.yonsei.ac.kr/cdc/board.asp?mid=n02_01&act=list&cmid=n02_01&page={page}"
# 10 listings/page -- pulls the 50 most recent; YONSEI_BOARD_PAGES reads more
# in one run (for a gap further down than the catch-up below reaches).
BOARD_PAGES = int(os.environ.get("YONSEI_BOARD_PAGES", "5"))
# After a stretch when it could not sign in, it keeps reading older pages
# while a page still holds listings the table did not have, or the table is
# missing a run of article numbers right below it (the ingest function
# answers both), up to this many pages in all.
CATCHUP_MAX_PAGES = 60
INGEST_URL = "https://kbqwitmxpmkueryjsyip.supabase.co/functions/v1/ingest-yonsei-jobboard"
# Each open posting's text and files, so the app can show it (see sync_details).
DETAIL_URL = "https://kbqwitmxpmkueryjsyip.supabase.co/functions/v1/ingest-yonsei-jobboard-detail"
# Postings read per run: the CDC adds about ten a day, and a first run on an
# empty table catches up over a few runs. YONSEI_DETAIL_PER_RUN changes it.
DETAIL_PER_RUN = int(os.environ.get("YONSEI_DETAIL_PER_RUN", "40"))
DETAIL_MAX_FILE_BYTES = 25 * 1024 * 1024

# Same anon key already embedded (public, safe to be so) in index.html.
SUPABASE_ANON_KEY = (
    "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9."
    "eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImticXdpdG14cG1rdWVyeWpzeWlwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODU1NzIxNjUsImV4cCI6MjEwMTE0ODE2NX0."
    "hOuxXxjfPemuSpthbMAD7tz30oxBkI3CyyZ8fwgwZTc"
)


def load_dotenv(path: str) -> None:
    """Minimal .env loader (no external dependency) -- reads KEY=VALUE lines
    from a gitignored local file and sets them into os.environ if not
    already set there. The ingest secret must never be hardcoded in this
    script, since this scripts/ folder is part of a public git repo -- it
    only ever lives in this untracked file (see .env.example) or in your
    shell environment."""
    if not os.path.isfile(path):
        return
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, _, value = line.partition("=")
            os.environ.setdefault(key.strip(), value.strip())


load_dotenv(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".env"))

INGEST_SECRET = os.environ.get("YONSEI_INGEST_SECRET")

# A dedicated, self-contained profile directory -- deliberately NOT inside
# Chrome's normal ~/Library/Application Support/Google/Chrome tree (see the
# module docstring for why). Safe to leave outside the git repo too, since
# it'll contain cookies/cache once used.
CHROME_PROFILE_DIR = os.environ.get(
    "YONSEI_CHROME_PROFILE_DIR",
    os.path.expanduser("~/.yonsei-jobboard-chrome-profile"),
)
# Headless by default (no visible window). The one-time setup run needs
# YONSEI_HEADLESS=false so you can actually see and use the login page.
HEADLESS = os.environ.get("YONSEI_HEADLESS", "true").strip().lower() != "false"


def log(msg: str) -> None:
    print(f"[yonsei_jobboard_sync] {msg}", flush=True)


def post_html_to_ingest(html: str):
    """Sends one list page; returns (listings on it, how many were new,
    whether older listings right below it are missing from the table)."""
    body = json.dumps({"html": html}).encode("utf-8")
    req = urllib.request.Request(
        INGEST_URL,
        data=body,
        method="POST",
        headers={
            "Content-Type": "application/json",
            "apikey": SUPABASE_ANON_KEY,
            "X-Ingest-Secret": INGEST_SECRET,
        },
    )
    with urllib.request.urlopen(req, timeout=30, context=SSL_CONTEXT) as resp:
        result = json.loads(resp.read().decode("utf-8"))
    if not result.get("ok"):
        raise RuntimeError(f"ingest endpoint reported failure: {result}")
    count = result.get("count", 0)
    fresh = result.get("fresh", 0)
    gap_below = bool(result.get("gapBelow", False))
    log(f"ingested {count} listing(s), {fresh} new" + (", older ones missing below" if gap_below else ""))
    return count, fresh, gap_below


def post_detail(payload: dict) -> dict:
    data = json.dumps(payload).encode("utf-8")
    # A connection that drops or a handshake that times out is tried again
    # (seen once on the first catch-up run, 9 Dec); a refusal is not.
    for attempt in range(3):
        req = urllib.request.Request(
            DETAIL_URL,
            data=data,
            method="POST",
            headers={
                "Content-Type": "application/json",
                "apikey": SUPABASE_ANON_KEY,
                "X-Ingest-Secret": INGEST_SECRET,
            },
        )
        try:
            with urllib.request.urlopen(req, timeout=120, context=SSL_CONTEXT) as resp:
                result = json.loads(resp.read().decode("utf-8"))
            break
        except urllib.error.HTTPError:
            raise
        except (urllib.error.URLError, TimeoutError, ConnectionError) as err:
            if attempt == 2:
                raise
            log(f"posting details: network error ({err}), trying again")
            time.sleep(3 * (attempt + 1))
    if not result.get("ok"):
        raise RuntimeError(f"detail endpoint reported failure: {result.get('message')}")
    return result


# Read inside the posting's own page: the text (#boardcontent, with every
# address made absolute and scripts left out) and the attached files
# (#BBSBoardViewAttach). The CDC writes file names as escaped, decomposed
# Hangul ("&#4369;..."), so they are decoded and recomposed here.
DETAIL_JS = """() => {
  const box = document.getElementById('boardcontent');
  let html = '';
  if (box) {
    const c = box.cloneNode(true);
    c.querySelectorAll('script, style').forEach(e => e.remove());
    c.querySelectorAll('[src]').forEach(e => e.setAttribute('src', e.src));
    c.querySelectorAll('a[href]').forEach(e => e.setAttribute('href', e.href));
    html = c.innerHTML.trim();
  }
  const files = [...document.querySelectorAll('#BBSBoardViewAttach a[href*="downloadfile.asp"]')].map(a => ({
    no: (a.href.match(/[?&]uid=(\\d+)/) || [])[1] || '',
    name: a.textContent.replace(/&#(\\d+);/g, (_, d) => String.fromCodePoint(+d)).replace(/\\s+/g, ' ').trim().normalize('NFC'),
    href: a.href,
  })).filter(f => f.no && f.name);
  return { found: !!box, html, files };
}"""


def sync_details(page) -> None:
    """Copies the text and files of open postings that have none yet into the
    app (ingest-yonsei-jobboard-detail decides which), in this signed-in
    browser, since the CDC's posting pages and downloads need the login."""
    todo = post_detail({"op": "todo", "limit": DETAIL_PER_RUN})
    items = todo.get("items", [])
    if not items:
        log("posting details: nothing new to copy")
        return
    log(f"posting details: copying {len(items)} of {todo.get('waiting', len(items))} waiting")
    done = misses = failed = 0
    for it in items:
        try:
            outcome = copy_posting(page, it)
        except Exception as err:  # one posting never stops the others
            failed += 1
            log(f"posting details: {it['idx']} failed: {err}")
            if failed >= 3:
                log("posting details: three postings failed, stopping until the next sync")
                break
            continue
        if outcome == "signed-out":
            log("posting details: signed out of the CDC partway, stopping")
            break
        if outcome == "no-content":
            misses += 1
            log(f"posting details: {it['idx']} has no content box, skipped")
            if misses >= 3:
                log("posting details: three pages without content, stopping (layout change?)")
                break
            continue
        failed = 0
        done += 1
        page.wait_for_timeout(400)
    log(f"posting details: copied {done}")


def copy_posting(page, it) -> str:
    """Copies one posting; returns "done", "signed-out" or "no-content"."""
    idx = it["idx"]
    page.goto(it["link"], wait_until="networkidle")
    if not is_logged_in(page):
        return "signed-out"
    data = page.evaluate(DETAIL_JS)
    if not data.get("found"):
        return "no-content"
    files = []
    for f in data.get("files", []):
        try:
            resp = page.context.request.get(f["href"], timeout=60000)
            body = resp.body() if resp.ok else b""
            if not body or len(body) > DETAIL_MAX_FILE_BYTES:
                log(f"posting details: {idx} file {f['no']} skipped ({len(body)} bytes, status {resp.status})")
                continue
            stored = post_detail({
                "op": "file", "idx": idx, "no": f["no"], "name": f["name"],
                "type": resp.headers.get("content-type", ""),
                "b64": base64.b64encode(body).decode("ascii"),
            })
            files.append(stored["file"])
        except Exception as err:  # one file never stops the posting
            log(f"posting details: {idx} file {f['no']} failed: {err}")
    post_detail({"op": "store", "idx": idx, "html": data.get("html", ""), "files": files})
    return "done"


def is_logged_in(page) -> bool:
    return page.locator('a[title="Logout"]').count() > 0


KEYCHAIN_SERVICE = "yonsei-cdc-jobboard"


def keychain_login():
    """The CDC ID and password from the Keychain, or None when no item is
    saved. The password stays in memory only."""
    try:
        attrs = subprocess.run(
            ["/usr/bin/security", "find-generic-password", "-s", KEYCHAIN_SERVICE],
            capture_output=True, text=True, timeout=15,
        )
        if attrs.returncode != 0:
            return None
        m = re.search(r'"acct"<blob>="([^"]*)"', attrs.stdout)
        secret = subprocess.run(
            ["/usr/bin/security", "find-generic-password", "-s", KEYCHAIN_SERVICE, "-w"],
            capture_output=True, text=True, timeout=15,
        )
        if secret.returncode != 0 or not m:
            return None
        password = secret.stdout.rstrip("\n")
        return (m.group(1), password) if m.group(1) and password else None
    except Exception:
        return None


def main() -> int:
    if not INGEST_SECRET:
        log("ERROR: YONSEI_INGEST_SECRET is not set.")
        log("Copy .env.example to .env in this folder and fill in the real secret,")
        log("or export YONSEI_INGEST_SECRET in your shell before running this script.")
        return 1

    first_run = not os.path.isdir(CHROME_PROFILE_DIR)

    with sync_playwright() as p:
        context = p.chromium.launch_persistent_context(
            CHROME_PROFILE_DIR,
            channel="chrome",
            headless=HEADLESS,
        )
        try:
            page = context.new_page()
            log("opening login page...")
            page.goto(LOGIN_URL, wait_until="networkidle")

            creds = None if is_logged_in(page) else keychain_login()
            if is_logged_in(page):
                log("already logged in (session still valid)")
            elif creds:
                log("signing in with the CDC login from the Keychain...")
                page.fill("#id", creds[0])
                page.fill("#pw", creds[1])
                creds = None
                submit = page.locator('div.login_submit input[type="image"]')
                if submit.count() == 0:
                    log("ERROR: login submit button not found -- page layout may have changed.")
                    return 1
                submit.first.click()
                page.wait_for_load_state("networkidle")
                if not is_logged_in(page):
                    log("ERROR: the CDC refused the Keychain login (wrong ID or password?).")
                    log(f"Delete the '{KEYCHAIN_SERVICE}' item in Keychain Access and save it again.")
                    return 1
                log("login succeeded")
            else:
                page.wait_for_timeout(1500)
                id_filled = bool(page.locator("#id").input_value().strip())
                pw_filled = bool(page.locator("#pw").input_value().strip())

                if id_filled and pw_filled:
                    log("autofill populated the login form, submitting...")
                    submit = page.locator('div.login_submit input[type="image"]')
                    if submit.count() == 0:
                        log("ERROR: login submit button not found -- page layout may have changed.")
                        return 1
                    submit.first.click()
                    page.wait_for_load_state("networkidle")
                elif HEADLESS:
                    log("ERROR: not signed in, and no CDC login saved in the Keychain.")
                    log("Save it once in Terminal (it asks for the password):")
                    log(f"  security add-generic-password -s {KEYCHAIN_SERVICE} -a YOUR_ID -T /usr/bin/security -w")
                    return 1
                else:
                    log("No saved password yet -- please log in yourself in the window that opened.")
                    log("Waiting up to 3 minutes for you to log in...")
                    try:
                        page.wait_for_function(
                            "document.querySelector('a[title=\"Logout\"]') !== null",
                            timeout=180000,
                        )
                    except Exception:
                        log("ERROR: didn't detect a successful login within 3 minutes. Try again.")
                        return 1

                if not is_logged_in(page):
                    log("ERROR: login does not appear to have succeeded (no Logout link found).")
                    return 1
                log("login succeeded" + (" -- password now saved for future headless runs" if first_run else ""))

            total = 0
            total_fresh = 0
            page_num = 0
            while True:
                page_num += 1
                log(f"opening job board page {page_num}...")
                page.goto(BOARD_PAGE_URL.format(page=page_num), wait_until="networkidle")
                html = page.content()
                count, fresh, gap_below = post_html_to_ingest(html)
                total += count
                total_fresh += fresh
                if count == 0:
                    break  # past the last page, or nothing readable on it
                if page_num >= BOARD_PAGES and fresh == 0 and not gap_below:
                    break  # caught up with what the table already had
                if page_num >= max(CATCHUP_MAX_PAGES, BOARD_PAGES):
                    log(f"stopped at the {max(CATCHUP_MAX_PAGES, BOARD_PAGES)}-page cap; listings older than that are not read.")
                    break
                page.wait_for_timeout(800)  # brief pause between pages
            log(f"done -- {total} listing(s) ingested across {page_num} page(s), {total_fresh} new")
            # The listings are in; copying the postings themselves is extra,
            # so a failure there never fails the sync.
            try:
                sync_details(page)
            except Exception as err:
                log(f"posting details stopped: {err}")
            return 0
        finally:
            context.close()


if __name__ == "__main__":
    sys.exit(main())
