#!/usr/bin/env python3
"""
Walks today's postings on the login-gated Yonsei GSIS CDC Job/Internship
Board one by one -- each posting's own detail page, not just the board's
list view -- and writes the full text of each into a local JSON file.
Nothing is written to Supabase or anywhere outside your own Mac.

Signs in the same way as yonsei_jobboard_sync.py, in the same isolated
Chrome profile: when the CDC session has run out, it reads the CDC ID and
password from the Mac's Keychain (service "yonsei-cdc-jobboard", through
that script's keychain_login) and types them into the login form, never
writing, printing or logging them. Chrome no longer fills a saved password
in while it runs without a window, so autofill alone stopped working. See
that script's docstring for saving the Keychain item once.

How it finds postings: it reads the board's list pages from the top (the
newest first), takes every posting whose Date column is today, and stops at
the first page that reaches an earlier date; then it opens each of those
postings' own detail page. It used to walk each detail page's "Next" link,
but it found that link by looking for the word "Next" anywhere on the page,
so a description containing the word sent it back to the list (8 Dec).
Only the CDC board's own pages are read, so the job board rows from the
other sources (Study in Korea, GCF, MOFA... see
supabase/functions/fetch-jobboard-sources) are never touched.

The detail page reads as Title/Type/Deadline/Date/Read, then the posting's
own text, then a List / Prev / Next row; checked against the real board on
8 Dec 2026. If a run finds no postings or cuts the text in the wrong place,
run once with YONSEI_HEADLESS=false to watch it.

Output: writes to
  /Users/kristoffertiedemann/Desktop/Personal/Job Related/Claude Jobbing/cdc_jobs_<today>.json
as a JSON array of {title, type_industry, deadline, date_posted, url, description}.

Run manually:
  python3 yonsei_jobboard_detail_fetch.py
"""

import os
import re
import sys
import json
import ssl
import datetime

from urllib.parse import urljoin
from playwright.sync_api import sync_playwright

from yonsei_jobboard_sync import KEYCHAIN_SERVICE, keychain_login

try:
    import certifi  # noqa: F401 -- not used for HTTP here, kept for parity with the sync script's env
except ImportError:
    pass

LOGIN_URL = "https://gsis1.yonsei.ac.kr/cdc/member.asp?mid=n00_02"
BOARD_PAGE_URL = "https://gsis1.yonsei.ac.kr/cdc/board.asp?mid=n02_01&act=list&cmid=n02_01&page={page}"

OUTPUT_DIR = "/Users/kristoffertiedemann/Desktop/Personal/Job Related/Claude Jobbing"

CHROME_PROFILE_DIR = os.environ.get(
    "YONSEI_CHROME_PROFILE_DIR",
    os.path.expanduser("~/.yonsei-jobboard-chrome-profile"),
)
HEADLESS = os.environ.get("YONSEI_HEADLESS", "true").strip().lower() != "false"
MAX_POSTINGS = int(os.environ.get("YONSEI_DETAIL_MAX", "60"))  # safety cap, not a normal stopping point
MAX_LIST_PAGES = 10  # 10 postings a page; also a safety cap


def log(msg: str) -> None:
    print(f"[yonsei_jobboard_detail_fetch] {msg}", flush=True)


def is_logged_in(page) -> bool:
    return page.locator('a[title="Logout"]').count() > 0


def login(context) -> "object":
    page = context.new_page()
    log("opening login page...")
    page.goto(LOGIN_URL, wait_until="networkidle")

    if is_logged_in(page):
        log("already logged in (session still valid)")
        return page

    creds = keychain_login()
    if creds:
        log("signing in with the CDC login from the Keychain...")
        page.fill("#id", creds[0])
        page.fill("#pw", creds[1])
        creds = None
        submit = page.locator('div.login_submit input[type="image"]')
        if submit.count() == 0:
            raise RuntimeError("login submit button not found -- page layout may have changed.")
        submit.first.click()
        page.wait_for_load_state("networkidle")
        if not is_logged_in(page):
            raise RuntimeError(
                "the CDC refused the Keychain login (wrong ID or password?). "
                f"Delete the '{KEYCHAIN_SERVICE}' item in Keychain Access and save it again."
            )
        log("login succeeded")
        return page

    page.wait_for_timeout(1500)
    id_filled = bool(page.locator("#id").input_value().strip())
    pw_filled = bool(page.locator("#pw").input_value().strip())

    if id_filled and pw_filled:
        log("autofill populated the login form, submitting...")
        submit = page.locator('div.login_submit input[type="image"]')
        if submit.count() == 0:
            raise RuntimeError("login submit button not found -- page layout may have changed.")
        submit.first.click()
        page.wait_for_load_state("networkidle")
    elif HEADLESS:
        raise RuntimeError(
            "not signed in, and no CDC login saved in the Keychain. Save it once in Terminal "
            f"(it asks for the password): security add-generic-password -s {KEYCHAIN_SERVICE} "
            "-a YOUR_ID -T /usr/bin/security -w"
        )
    else:
        log("No saved password yet -- please log in yourself in the window that opened.")
        page.wait_for_function(
            "document.querySelector('a[title=\"Logout\"]') !== null", timeout=180000,
        )

    if not is_logged_in(page):
        raise RuntimeError("login does not appear to have succeeded (no Logout link found).")
    log("login succeeded")
    return page


# Parses the board's own English date format, e.g. "Aug 20, 2026".
def parse_board_date(text: str):
    text = text.strip()
    for fmt in ("%b %d, %Y", "%B %d, %Y"):
        try:
            return datetime.datetime.strptime(text, fmt).date()
        except ValueError:
            continue
    return None


def find_value_after_label(lines, label):
    for i, l in enumerate(lines):
        if l == label and i + 1 < len(lines):
            return lines[i + 1]
    return None


def parse_detail_page(page) -> dict:
    text = page.locator("body").inner_text()
    lines = [l.strip() for l in text.split("\n") if l.strip()]

    title = find_value_after_label(lines, "Title")
    type_industry = find_value_after_label(lines, "Type")
    deadline = find_value_after_label(lines, "Deadline")
    date_posted = find_value_after_label(lines, "Date")

    read_idx = next((i for i, l in enumerate(lines) if l == "Read"), None)
    desc_start = (read_idx + 2) if read_idx is not None else 0
    # The posting's text ends at the List / Prev / Next row under it.
    desc_end = next(
        (i for i in range(desc_start, len(lines) - 1)
         if lines[i] == "List" and lines[i + 1] in ("Prev", "Next")),
        len(lines),
    )
    description = "\n".join(lines[max(desc_start, 0):desc_end]).strip()

    return {
        "title": title,
        "type_industry": type_industry,
        "deadline": deadline,
        "date_posted": date_posted,
        "url": page.url,
        "description": description,
    }


def todays_postings(page, today):
    """The detail page URL of every posting dated today, newest first, read
    from the board's list pages (a row's date is its first cell that reads as
    one; the empty No cell before it is not always a td)."""
    urls = []
    for n in range(1, MAX_LIST_PAGES + 1):
        page.goto(BOARD_PAGE_URL.format(page=n), wait_until="networkidle")
        rows = page.locator("#BBSBoard tr")
        reached_older = False
        for i in range(rows.count()):
            row = rows.nth(i)
            link = row.locator('a[href*="act=view"]')
            if link.count() == 0:
                continue
            dates = [parse_board_date(c) for c in row.locator("td, th").all_inner_texts()]
            posted = next((d for d in dates if d is not None), None)
            if posted is None:
                continue
            if posted < today:
                reached_older = True
                break
            if posted == today:
                href = link.first.get_attribute("href")
                if href:
                    urls.append(urljoin(page.url, href))
        if reached_older:
            break
    else:
        log(f"read all {MAX_LIST_PAGES} list pages without reaching an earlier date -- stopping there.")
    return urls


def main() -> int:
    today = datetime.date.today()
    log(f"today (local date) is {today.isoformat()}")

    with sync_playwright() as p:
        context = p.chromium.launch_persistent_context(
            CHROME_PROFILE_DIR,
            channel="chrome",
            headless=HEADLESS,
        )
        try:
            page = login(context)

            log("reading today's postings from the job board list...")
            urls = todays_postings(page, today)
            if not urls:
                log("no postings dated today on the board.")
            if len(urls) > MAX_POSTINGS:
                log(f"{len(urls)} postings today; reading the newest {MAX_POSTINGS} (safety cap).")
                urls = urls[:MAX_POSTINGS]

            results = []
            for i, url in enumerate(urls):
                page.goto(url, wait_until="networkidle")
                record = parse_detail_page(page)
                log(f"[{i+1}/{len(urls)}] {record['title']!r} -- {record['date_posted']} -- {len(record['description'])} chars")
                results.append(record)

        finally:
            context.close()

    if not results:
        # Leaves an earlier file from today alone rather than emptying it.
        log("nothing to write.")
        return 0
    os.makedirs(OUTPUT_DIR, exist_ok=True)
    out_path = os.path.join(OUTPUT_DIR, f"cdc_jobs_{today.isoformat()}.json")
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(results, f, ensure_ascii=False, indent=2)
    log(f"wrote {len(results)} posting(s) to {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
