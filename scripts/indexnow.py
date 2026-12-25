#!/usr/bin/env python3
"""Tell IndexNow search engines (Bing, Yandex, Naver, Seznam) about cloudfull.app URLs.

Reads docs/sitemap.xml, collects every <loc> URL, and POSTs one JSON body to
https://api.indexnow.org/indexnow. The key is the single docs/*.txt file whose
name (without .txt) is 32 hex characters and whose content equals its name.
The default is a dry run. Sending needs --send.

Examples:
  python3 scripts/indexnow.py                      # dry run, prints the JSON
  python3 scripts/indexnow.py --send https://cloudfull.app/guides/
"""
import argparse
import json
import re
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

HOST = "cloudfull.app"
ENDPOINT = "https://api.indexnow.org/indexnow"
DOCS = Path(__file__).resolve().parent.parent / "docs"
HEX32 = re.compile(r"^[0-9a-f]{32}$")

MEANINGS = {
    200: "OK: URLs submitted.",
    202: "Accepted: key validation is pending.",
    400: "Bad request: invalid format.",
    403: "Key not valid: key file missing or does not match.",
    422: "URLs do not match the host or the key schema.",
    429: "Too many requests: slow down.",
}


def find_key():
    keys = []
    for p in DOCS.glob("*.txt"):
        if HEX32.match(p.stem) and p.read_text(encoding="utf-8").strip() == p.stem:
            keys.append(p.stem)
    if len(keys) != 1:
        sys.exit("Expected exactly one valid key file in docs/, found %d." % len(keys))
    return keys[0]


def sitemap_urls():
    tree = ET.parse(DOCS / "sitemap.xml")
    return [e.text.strip() for e in tree.iter() if e.tag.endswith("}loc") or e.tag == "loc"]


def main():
    ap = argparse.ArgumentParser(description="Ping IndexNow with the site URLs.")
    ap.add_argument("urls", nargs="*", help="limit the list to these URLs")
    ap.add_argument("--dry-run", action="store_true", help="print the JSON, send nothing (default)")
    ap.add_argument("--send", action="store_true", help="really send the request")
    args = ap.parse_args()

    key = find_key()
    urls = args.urls or sitemap_urls()
    body = {
        "host": HOST,
        "key": key,
        "keyLocation": "https://%s/%s.txt" % (HOST, key),
        "urlList": urls,
    }
    payload = json.dumps(body, indent=2)
    if args.dry_run or not args.send:
        print(payload)
        print("Dry run: nothing sent. Use --send to send.")
        return
    req = urllib.request.Request(
        ENDPOINT,
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json; charset=utf-8"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            code = r.status
    except urllib.error.HTTPError as e:
        code = e.code
    print("HTTP %d: %s" % (code, MEANINGS.get(code, "Unexpected status.")))


if __name__ == "__main__":
    main()
