#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Reads the UsageSession records for one month from the CloudKit
public database and prints a report.

Setup, once per Mac:
  xcrun cktool save-token          # Gets a CloudKit management token
                                    # from https://icloud.developer.apple.com, under Manage Tokens.
Usage:
  python3 scripts/usage_report.py                       # This month, development environment.
  python3 scripts/usage_report.py --env production --month YYYY-MM
  python3 scripts/usage_report.py --env production --channel appStore   # App Store installs only.
  python3 scripts/usage_report.py --env production --channel appStore --since 2026-12 --month 2026-12   # Several months: from --since through --month.
      # The "Onboarding change" block needs --since 2026-12 in every later month: flow 1 began with
      # version 1.2 on 2026-12-07, and a pull that starts after that day cuts flow 1.

fetch() has two ways to reach CloudKit:
  - By default (a Mac with Xcode), it shells out to `xcrun cktool`, as above.
  - If the environment variable CLOUDKIT_KEY_ID is set, it instead calls
    CloudKit Web Services directly over HTTPS with a server-to-server key,
    so this same script also runs on Linux (a cloud job, no Xcode) with no
    other change. Set:
      CLOUDKIT_KEY_ID    The key ID for the server-to-server key, from
                         CloudKit Console -> your container -> Server-
                         to-Server Keys.
      CLOUDKIT_KEY_PATH    Path to the key's private key PEM file, OR
      CLOUDKIT_KEY_PEM     the private key's PEM text itself, in the
                           environment, OR
      CLOUDKIT_KEY_PEM_B64 the private key's PEM text, base64-encoded, in
                           the environment (handy when a secrets store
                           will not keep embedded newlines).
                           Exactly one of these three is needed.
                           CLOUDFULL_TEAM_ID is NOT needed on this path. The
                           key is never printed or logged.
    Requests are signed with the `cryptography` package when it is
    installed, and with the system `openssl` binary otherwise -- either
    is enough; no extra dependency has to be installed for this to work.
"""
import argparse, base64, hashlib, json, os, re, subprocess, sys, tempfile, collections, datetime, math, statistics
import urllib.error, urllib.request

CONTAINER = "iCloud.com.cloudfull.app"

# Your Apple Developer Team ID. Only needed for the `xcrun cktool` path
# above -- set it in the environment before you run this script, unless
# CLOUDKIT_KEY_ID is set (the CloudKit Web Services path below never
# needs a team ID).
TEAM = None
if not os.environ.get("CLOUDKIT_KEY_ID") and not any(a in ("-h", "--help") for a in sys.argv[1:]):
    TEAM = os.environ.get("CLOUDFULL_TEAM_ID") or sys.exit("Set CLOUDFULL_TEAM_ID to your Apple Developer Team ID.")


def _record_from_fields(record_name, fields):
    # Builds this script's own per-session dict from one record's
    # `fields`, in the exact shape `xcrun cktool`'s JSON already gives:
    # each field is {"value": ...}. Shared by both fetch paths below so
    # a Web Services record and a cktool record can never drift into two
    # different shapes -- the Web Services path only has to normalize
    # its own raw fields (see _normalize_ws_fields) into this same input
    # shape first.
    g = lambda k: fields.get(k, {}).get("value")
    started = g("startedAt")
    return {
        "id": record_name, "install": g("installId"),
        "startedAt": started, "day": (started or "")[:10],
        "coldStart": g("coldStart"), "app": g("app"), "ios": g("ios"), "device": g("device"),
        "libraryCount": g("libraryCount"), "sessionSeconds": g("sessionSeconds"), "daysSinceInstall": g("daysSinceInstall"), "country": g("country"),
        "photoPermissionAtStart": g("photoPermissionAtStart"), "endReason": g("endReason"), "schema": g("schema"),
        "counts": json.loads(g("counts") or "{}"), "facts": json.loads(g("facts") or "{}"),
    }


def _fetch_cktool(env, lo, hi):
    # `cktool` needs the TIMESTAMP filter as a number in milliseconds.
    out, cursor = [], None
    while True:
        cmd = ["xcrun", "cktool", "query-records", "--team-id", TEAM, "--container-id", CONTAINER,
               "--database-type", "public", "--environment", env, "--zone-name", "_defaultZone",
               "--record-type", "UsageSession", "--limit", "200",
               "--filters", f"startedAt >= {lo}", "--filters", f"startedAt < {hi}"]
        if cursor: cmd += ["--continuation-token", cursor]
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"cktool failed: {r.stderr.strip()}\n(run `xcrun cktool save-token` once)")
        try:
            data = json.loads(r.stdout)
        except json.JSONDecodeError:
            sys.exit("cktool returned something that is not JSON — first lines:\n" + "\n".join(r.stdout.splitlines()[:5]))
        for rec in data.get("records", []):
            out.append(_record_from_fields(rec.get("recordName"), rec.get("fields", {})))
        cursor = data.get("continuationToken")
        if not cursor: break
    return out


def _ws_timestamp_to_iso(ms):
    # CloudKit Web Services gives a TIMESTAMP field as milliseconds
    # since the epoch (a number). cktool gives the same kind of field as
    # an ISO 8601 string with milliseconds, e.g. "2026-10-29T05:46:20.261Z"
    # -- and the rest of this file (the `day = startedAt[:10]` slice,
    # sorting sessions by `startedAt`) expects that string shape.
    # Converts with integer arithmetic, never a float division, so a
    # millisecond is never rounded away.
    ms = int(ms)
    secs, msec = divmod(ms, 1000)
    dt = datetime.datetime.fromtimestamp(secs, tz=datetime.timezone.utc)
    return dt.strftime("%Y-%m-%dT%H:%M:%S.") + f"{msec:03d}Z"


def _normalize_ws_fields(fields):
    # Converts one Web Services record's raw `fields` into the shape
    # _record_from_fields() expects -- the same shape cktool's own JSON
    # already has. Only a TIMESTAMP value needs converting; every other
    # type (STRING, INT64) already comes through as the right Python
    # value.
    out = {}
    for k, v in fields.items():
        val = v.get("value")
        if v.get("type") == "TIMESTAMP" and isinstance(val, (int, float)):
            val = _ws_timestamp_to_iso(val)
        out[k] = {"value": val}
    return out


def _load_cloudkit_key():
    # Returns (pem_bytes, keyfile_path_or_None). keyfile_path is set only
    # when CLOUDKIT_KEY_PATH named a real file on disk, so the openssl
    # fallback below can sign straight from it without ever writing the
    # key out to a new file. pem_bytes lets the `cryptography` path load
    # the key straight from memory. Neither is ever printed or logged.
    path = os.environ.get("CLOUDKIT_KEY_PATH")
    if path:
        path = os.path.expanduser(path)
        with open(path, "rb") as f:
            return f.read(), path
    pem = os.environ.get("CLOUDKIT_KEY_PEM")
    if pem:
        return pem.encode(), None
    pem_b64 = os.environ.get("CLOUDKIT_KEY_PEM_B64")
    if pem_b64:
        return base64.b64decode(pem_b64), None
    sys.exit("Set CLOUDKIT_KEY_PATH, CLOUDKIT_KEY_PEM, or CLOUDKIT_KEY_PEM_B64 to your CloudKit Web Services private key.")


def _sign(payload):
    # Signs `payload` (bytes) with the CloudKit Web Services private key
    # and returns a DER-encoded ECDSA P-256 / SHA-256 signature -- using
    # the `cryptography` package when it's installed, or the system
    # `openssl` binary otherwise. Both produce the same DER signature
    # shape CloudKit expects in X-Apple-CloudKit-Request-SignatureV1.
    pem_bytes, keyfile = _load_cloudkit_key()
    try:
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import ec
    except ImportError:
        pass
    else:
        key = serialization.load_pem_private_key(pem_bytes, password=None)
        return key.sign(payload, ec.ECDSA(hashes.SHA256()))
    tmp_path = None
    try:
        if keyfile is None:
            # Only CLOUDKIT_KEY_PEM was set -- openssl needs a file, so
            # make one it can read, locked to this user, and remove it
            # the moment signing is done.
            fd, tmp_path = tempfile.mkstemp(prefix="cloudkit-s2s-")
            os.chmod(tmp_path, 0o600)
            with os.fdopen(fd, "wb") as f:
                f.write(pem_bytes)
            keyfile = tmp_path
        r = subprocess.run(["openssl", "dgst", "-sha256", "-sign", keyfile], input=payload, capture_output=True)
        if r.returncode != 0:
            sys.exit(f"openssl signing failed: {r.stderr.decode(errors='replace').strip()}")
        return r.stdout
    finally:
        if tmp_path: os.remove(tmp_path)


def _web_services_request(env, body_obj):
    key_id = os.environ.get("CLOUDKIT_KEY_ID") or sys.exit("Set CLOUDKIT_KEY_ID to your CloudKit Web Services key ID.")
    subpath = f"/database/1/{CONTAINER}/{env}/public/records/query"
    body = json.dumps(body_obj).encode()
    date = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    body_hash = base64.b64encode(hashlib.sha256(body).digest()).decode()
    sig = base64.b64encode(_sign(f"{date}:{body_hash}:{subpath}".encode())).decode()
    req = urllib.request.Request(
        "https://api.apple-cloudkit.com" + subpath, data=body, method="POST",
        headers={
            "Content-Type": "application/json",
            "X-Apple-CloudKit-Request-KeyID": key_id,
            "X-Apple-CloudKit-Request-ISO8601Date": date,
            "X-Apple-CloudKit-Request-SignatureV1": sig,
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            return json.loads(resp.read())
    except urllib.error.HTTPError as e:
        sys.exit(f"CloudKit Web Services request failed: {e.code} {e.reason}\n{e.read().decode(errors='replace')}")
    except OSError as e:
        # Covers urllib.error.URLError and a bare socket timeout (both
        # are OSError subclasses) -- a clear message and a non-zero
        # exit instead of a long hang or a raw traceback.
        sys.exit(f"CloudKit Web Services request failed (network/timeout): {e}")


def _fetch_web_services(env, lo, hi):
    out, marker = [], None
    query = {
        "zoneID": {"zoneName": "_defaultZone"},
        "resultsLimit": 200,
        "query": {
            "recordType": "UsageSession",
            "filterBy": [
                {"fieldName": "startedAt", "comparator": "GREATER_THAN_OR_EQUALS", "fieldValue": {"value": lo, "type": "TIMESTAMP"}},
                {"fieldName": "startedAt", "comparator": "LESS_THAN", "fieldValue": {"value": hi, "type": "TIMESTAMP"}},
            ],
        },
    }
    while True:
        body = dict(query)
        if marker: body["continuationMarker"] = marker
        data = _web_services_request(env, body)
        for rec in data.get("records", []):
            code = rec.get("serverErrorCode")
            if code:
                # A per-record error inside an otherwise-200 response --
                # never silently dropped. No record name or id in the
                # message, only the code and reason CloudKit gave.
                sys.exit(f"CloudKit Web Services returned a record error: {code} ({rec.get('reason', 'no reason given')})")
            out.append(_record_from_fields(rec.get("recordName"), _normalize_ws_fields(rec.get("fields", {}))))
        marker = data.get("continuationMarker")
        if not marker: break
    return out


def fetch(env, month):
    # Limits the query to one month on the server, so the report does
    # not download all records. Both CloudKit paths need the TIMESTAMP
    # filter as a number in milliseconds.
    y, m = int(month[:4]), int(month[5:7])
    lo = int(datetime.datetime(y, m, 1, tzinfo=datetime.timezone.utc).timestamp()) * 1000
    hi = int(datetime.datetime(y + (m == 12), (m % 12) + 1, 1, tzinfo=datetime.timezone.utc).timestamp()) * 1000
    if os.environ.get("CLOUDKIT_KEY_ID"):
        return _fetch_web_services(env, lo, hi)
    return _fetch_cktool(env, lo, hi)

DEVICE_NAMES = {
    # Codes from Xcode 27.1's simulator device profiles.
    "iPhone19,2": "iPhone 18 Pro", "iPhone19,3": "iPhone 18 Pro Max", "iPhone19,4": "iPhone Duo", "iPhone18,5": "iPhone 17e",
    "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
    "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e",
    "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max", "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
    "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max", "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
    "arm64": "Simulator",
}
def device_name(ident): return DEVICE_NAMES.get(ident, ident)

def pct(n, d): return f"{(100*n/d):.0f}%" if d else "–"
def avg(xs): return f"{sum(xs)/len(xs):.0f}" if xs else "–"

NO_KEYWORD = "(no keyword: Search Match or Apple Ads Basic)"

# The first app version that asks Apple (version 1.1, build 4). Older builds never ask, so their
# installs are "not asked", not "Apple has not answered yet".
APPLE_ADS_FIRST_APP = (1, 1, 4)

def asks_apple(app):
    """True when a session's `app` text ("1.1 (4)") is a build that asks Apple. Unknown: False."""
    import re
    m = re.match(r"^\s*(\d+)\.(\d+)(?:\.\d+)?\s*\((\d+)\)", app or "")
    return bool(m) and (int(m.group(1)), int(m.group(2)), int(m.group(3))) >= APPLE_ADS_FIRST_APP

def apple_ads_tables(S):
    """Which Apple Ads campaign and keyword brought the people who paid.

    One row per install, not per session. An install's Apple Ads answer is the
    newest session in S that carries `appleAds.attribution` (the app writes it
    into every session after Apple answered, like `installChannel`). An install
    is a buyer when any of its sessions in S has `purchase.monthly.success` or
    `purchase.lifetime.success` above 0. The numbers hold no person: Apple's
    record has no user or device identifier.
    Returns a dict, used by this script and by usage_dashboard.py."""
    byInstall = collections.defaultdict(list)
    for r in S: byInstall[r["install"]].append(r)
    out = {"installs": len(byInstall), "attributed": 0, "notAttributed": 0, "unanswered": 0, "notAsked": 0,
           "buyersAttributed": 0, "buyersNotAttributed": 0, "buyersUnanswered": 0, "buyersNotAsked": 0,
           # Of the attributed installs: a reinstall (conversionType Redownload) is not a new
           # download, and a view (claimType Impression) is not a tap. Tables count Download only.
           "redownloads": 0, "buyersRedownloads": 0, "views": 0, "buyersViews": 0,
           "byCampaign": {}, "byKeyword": {}}
    def blank(): return {"installs": 0, "buyers": 0, "monthly": 0, "lifetime": 0}
    for rs in byInstall.values():
        monthly = monthly_paid_install(rs)   # a real charge, not a trial start (1.3.5)
        lifetime = any(r["counts"].get("purchase.lifetime.success", 0) > 0 for r in rs)
        buyer = monthly or lifetime
        answered = [r for r in sorted(rs, key=lambda r: r["startedAt"] or "") if "appleAds.attribution" in r["facts"]]
        if not answered:
            # Only a build that asks Apple can be "not answered yet".
            if any(asks_apple(r["app"]) for r in rs):
                out["unanswered"] += 1; out["buyersUnanswered"] += buyer
            else:
                out["notAsked"] += 1; out["buyersNotAsked"] += buyer
            continue
        f = answered[-1]["facts"]
        if f["appleAds.attribution"] != "true":
            out["notAttributed"] += 1; out["buyersNotAttributed"] += buyer; continue
        out["attributed"] += 1; out["buyersAttributed"] += buyer
        if f.get("appleAds.claimType") == "Impression":
            out["views"] += 1; out["buyersViews"] += buyer
        if f.get("appleAds.conversionType") == "Redownload":
            out["redownloads"] += 1; out["buyersRedownloads"] += buyer
            continue
        campaign = f.get("appleAds.campaignId") or "(unknown)"
        keyword = f.get("appleAds.keywordId") or NO_KEYWORD
        for table, key in ((out["byCampaign"], campaign), (out["byKeyword"], keyword)):
            row = table.setdefault(key, blank())
            row["installs"] += 1; row["buyers"] += buyer; row["monthly"] += monthly; row["lifetime"] += lifetime
    return out

def print_apple_ads(S, C):
    """The Apple Ads block of the text report. App Store installs only."""
    A = apple_ads_tables(S)
    print("Apple Ads (App Store installs only)")
    # OWNER COPY: placeholder wording. Apple's false also covers answers Apple withholds, so
    # the bucket is "Apple returned no attribution", not "not from Apple Ads".
    print(f"  installs with a session {A['installs']}   Apple returned attribution {A['attributed']} (buyers {A['buyersAttributed']})   "
          f"Apple returned no attribution {A['notAttributed']} (buyers {A['buyersNotAttributed']})   "
          f"no answer from Apple yet {A['unanswered']} (buyers {A['buyersUnanswered']})   "
          f"older build, never asks Apple {A['notAsked']} (buyers {A['buyersNotAsked']})")
    print(f"  of the attributed: reinstalls (Redownload) {A['redownloads']} (buyers {A['buyersRedownloads']}), "
          f"views (Impression) {A['views']} (buyers {A['buyersViews']}). The tables below count Download only.")
    for title, table in (("campaignId", A["byCampaign"]), ("keywordId", A["byKeyword"])):
        if not table:
            print(f"  by {title}: n/a (no Apple Ads installs yet)")
            continue
        print(f"  by {title}:")
        print(f"    {title:44}{'installs':>9}{'buyers':>8}{'monthly':>9}{'lifetime':>9}")
        for key, row in sorted(table.items(), key=lambda kv: (-kv[1]["buyers"], -kv[1]["installs"], kv[0])):
            print(f"    {key:44}{row['installs']:>9}{row['buyers']:>8}{row['monthly']:>9}{row['lifetime']:>9}")
    print()

def funnel_group(rs):
    """Pure. The block of the onboarding funnel of one install. A mixed new B (it began below 1.3.15) had the
    screens of A, so it is there."""
    if is_new_b(rs): return "A and no letter" if is_mixed_b(rs) else "new B"
    return "old B" if install_fact(rs, "start.path") == "B" else "A and no letter"

def print_onboarding_funnel(S):
    """The first-run onboarding, screen by screen, one block per group (A and no letter, old B, new B): the
    groups do not have the same order. S is the (channel-filtered) session list."""
    print("Onboarding funnel (new installs, first run)")
    byInstall = collections.defaultdict(list)
    for r in S: byInstall[r["install"]].append(r)
    groups = collections.defaultdict(list)
    for rs in byInstall.values(): groups[funnel_group(rs)].append(rs)
    names = [n for n in ("A and no letter", "old B", "new B") if n in groups]
    for name in names:
        if names != ["A and no letter"]: print(f"  -- {name} ({len(groups[name])} installs) --")
        _print_funnel_block(groups[name], name == "new B")
    print()

def _print_funnel_block(installs, new_b):
    """One block of print_onboarding_funnel: shown, then went on. Screens come from the
    `onboarding.screen.<screen>.*` keys (builds after 1.1); older sessions do not
    have them. A replay from Settings is never counted in these keys."""
    C = collections.Counter()
    for rs in installs:
        for r in rs: C.update(r["counts"])
    # `gateScreen.welcome.continue` and `onboarding.completed` also meant the
    # one old welcome screen and the old tour up to 1.1. Count those two only
    # from installs that have the new screen keys.
    # Chosen by install, not by session: a completion can land in a later
    # session (the app went to the background behind the paywall or the iOS
    # alert) that has no onboarding.screen.* key of its own.
    NEW_KEYS = ("onboarding.screen.", "onboarding.autoSkip.", "onboarding.resumed")
    if new_b: print("  For new B, Keep the best comes before the feed. Notifications and savings come after the first Empty Bin.")
    N = collections.Counter()
    for rs in installs:
        if any(k.startswith(NEW_KEYS) for r in rs for k in r["counts"]):
            for r in rs: N.update(r["counts"])
    start = (("welcome", ("continue",)), ("whatItDoes", ("continue",)))
    notifications = ("notifications", ("enableNotifications", "skip"))
    subscribe = ("subscribe", ("subscribeNow", "tryItFirst", "continue"))
    path = tuple((s, ("continue",)) for s in SAVINGS_PATH_SCREENS)
    if new_b: OB = start + (("allowAccess", ("continue",)), subscribe, notifications) + path
    else: OB = start + (("howItWorks", ("continue",)), ("allowAccess", ("continue",)), ("walkthrough", ("continue", "skip")),
                        notifications, subscribe) + path
    for s, buttons in OB:
        if new_b and s == "notifications": print("  after the first Empty Bin:")
        sh = C.get(f"onboarding.screen.{s}.shown", 0)
        if not sh: continue
        taps = {b: C.get(f"onboarding.screen.{s}.{b}", 0) for b in buttons}; went = sum(taps.values())
        # A button added after 1.2 (`continue` on `subscribe`) shows only when it was tapped, so a
        # line over old data stays as it was.
        if s == "subscribe" and not taps["continue"]: del taps["continue"]
        tail = "  ".join(f"{b}={n}" for b, n in taps.items()) if len(buttons) > 1 else ""
        # Screen 6 can also end with no tap: a settled unlock arrived while it showed.
        if s == "subscribe": tail += f"  unlocked={C.get('onboarding.screen.subscribe.unlocked', 0)}"
        # Seconds are recorded only when the screen is shown and left in the
        # same session; `timed` counts those visits, so it is the divisor.
        timed = C.get(f"onboarding.screen.{s}.timed", 0)
        avg_s = f"avg {C.get(f'onboarding.screen.{s}.seconds', 0)/timed:.0f} s (of {timed} timed)" if timed else "avg n/a"
        # After 1.2 (analytics list K6-K10): leaving the app, coming back, quick taps.
        extra = [f"leftApp={C.get(f'onboarding.screen.{s}.leftApp', 0)} (avg {C.get(f'onboarding.screen.{s}.leftAppSeconds', 0)/C.get(f'onboarding.screen.{s}.leftApp', 1):.0f} s in)"
                 if C.get(f"onboarding.screen.{s}.leftApp", 0) else "",
                 f"returnedTo={C.get(f'onboarding.screen.{s}.returnedTo', 0)}" if C.get(f"onboarding.screen.{s}.returnedTo", 0) else "",
                 f"after a return avg {C.get(f'onboarding.screen.{s}.secondsAfterReturn', 0)/C.get(f'onboarding.screen.{s}.timedAfterReturn', 1):.0f} s (of {C.get(f'onboarding.screen.{s}.timedAfterReturn', 0)})"
                 if C.get(f"onboarding.screen.{s}.timedAfterReturn", 0) else ""]
        extra += [f"{b}.quick={C.get(f'onboarding.screen.{s}.{b}.quick', 0)}" for b in buttons if C.get(f"onboarding.screen.{s}.{b}.quick", 0)]
        extra = "  ".join(e for e in extra if e)
        print(f"  {s}: shown={sh} went on={went} ({pct(went, sh)}) {tail} {avg_s}" + (f"  {extra}" if extra else ""))
    print(f"  iOS photo prompt: asked={N.get('gateScreen.welcome.continue', 0)} (answers above under First run and gates)")
    resumedAt = {k[len("onboarding.resumedAt."):]: n for k, n in C.items() if k.startswith("onboarding.resumedAt.")}
    if resumedAt: print("  resumed at stage: " + "  ".join(f"{k}={n}" for k, n in sorted(resumedAt.items()))
                        + ("   (walkthrough = came back on Keep the best)" if new_b and "walkthrough" in resumedAt else ""))
    wtSkip = C.get('onboarding.autoSkip.walkthrough', 0)
    print(f"  auto-skipped: " + (f"walk-through auto-skipped (fewer than 3 videos)={wtSkip} " if wtSkip else "") + f"notifications={C.get('onboarding.autoSkip.notifications', 0)} subscribe={C.get('onboarding.autoSkip.subscribe', 0)}  resumed={C.get('onboarding.resumed', 0)}  completed={N.get('onboarding.completed', 0)}")
    for m in ("videos", "photos"):
        r, l = C.get(f"onboarding.feedRevealed.{m}.ready", 0), C.get(f"onboarding.feedRevealed.{m}.loading", 0)
        if r + l: print(f"  feed at reveal ({m}): ready={r} loading={l} ({pct(r, r + l)} ready)")
    shownEnd = C.get('paywall.shown.onboardingEnd', 0)
    print(f"  paywall from onboarding: shown={C.get('paywall.shown.onboarding', 0)}" + (f" (opt-in, flow 1) at the end: {shownEnd} (flow 2)" if shownEnd else "") + f"  replays finished={C.get('onboardingReplay.finished', 0)}")
    # Per install: how many installs reached each screen at least once (any session in S).
    for s, _ in OB:
        n = sum(1 for rs in installs if any(r["counts"].get(f"onboarding.screen.{s}.shown") for r in rs))
        if n: print(f"  installs that saw {s}: {n}")

def hard_paywall_lines(C):
    """Pure. The "Hard paywall (1.3.3)" block as a list of lines, from the summed counts C. Empty when the
    hard paywall never showed and never failed open (older builds)."""
    shown = C.get("paywall.hard.shown", 0)
    failOpen = C.get("access.hardGate.unknownFailOpen", 0)
    replay = C.get("onboarding.replay", 0)
    if not shown and not failOpen and not replay: return []
    reasons = "  ".join(f"{r}={C.get('paywall.hard.reason.' + r, 0)}" for r in HARD_REASONS if C.get("paywall.hard.reason." + r, 0))
    return ["Hard paywall (1.3.3)",
            f"  shown={shown}" + (f"  reason: {reasons}" if reasons else ""),
            f"  trial started={C.get('paywall.hard.trialStarted', 0)} ({pct(C.get('paywall.hard.trialStarted', 0), shown)})  "
            f"monthly bought={C.get('paywall.hard.monthlyBought', 0)}  lifetime bought={C.get('paywall.hard.lifetimeBought', 0)} ({pct(C.get('paywall.hard.lifetimeBought', 0), shown)})  "
            f"restore={C.get('paywall.hard.restored', 0)}  left the app={C.get('paywall.hard.leftApp', 0)}",
            f"  fail-open (gate due, no verified fact, stayed FULL)={failOpen}   onboarding shown again at a cold launch={replay}",
            ""]

KNOWN_CHANNELS = ("appStore", "testFlight", "debug")

def resolve_channels(sessions):
    """Pure. The effective install channel of each session, as a list in the
    same order. The app reads StoreKit once per launch; on a first launch the
    read can fail and the whole first session is stored as `unknown`. A known
    value is never changed. An `unknown` or missing one takes the install's
    channel when every known session of that install agrees on one; else it
    counts as appStore when `ads.state` is `on` (the ad gate only opens in a
    Release build with a verified production AppTransaction); else `unknown`.
    The stored facts are not touched."""
    known = collections.defaultdict(set)
    for r in sessions:
        c = r["facts"].get("installChannel")
        if c in KNOWN_CHANNELS: known[r["install"]].add(c)
    out = []
    for r in sessions:
        c = r["facts"].get("installChannel")
        if c in KNOWN_CHANNELS: out.append(c)
        elif len(known[r["install"]]) == 1: out.append(next(iter(known[r["install"]])))
        elif r["facts"].get("ads.state") == "on": out.append("appStore")
        else: out.append("unknown")
    return out

def tag_channels(sessions):
    """Sets r["effectiveChannel"] on every session (see resolve_channels).
    Returns how many `unknown`/missing sessions were re-assigned."""
    n = 0
    for r, c in zip(sessions, resolve_channels(sessions)):
        r["effectiveChannel"] = c
        if r["facts"].get("installChannel") not in KNOWN_CHANNELS and c != "unknown": n += 1
    return n

# ---------------------------------------------------------------------------
# Onboarding change (analytics list revision 3): flow 1 against flow 2.
# Pure helpers first (tested offline), then onboarding_change() (numbers) and
# print_onboarding_change() (text). usage_dashboard.py reuses the numbers.
# ---------------------------------------------------------------------------

WT_STEPS = ("delete", "shrink", "emptyBin", "photosSettings", "keep", "share")
WT_ORDER = WT_STEPS + ("end",)
RAIL_SOURCES = ("keep", "unkeep", "delete", "share", "album", "shrink", "emptyBin")
PLAN_NAMES = ("monthly", "lifetime")
# Planned seconds to the real share sheet (its beat); the real end adds the time the person
# spends in the sheet before sharing or closing it.
WT_PLANNED_SECONDS = 24.0
# Usage.ShareTarget raw values: the families of onboarding.walkthrough.share.<target>.
WT_SHARE_TARGETS = ("messages", "mail", "save", "airDrop", "copy", "album", "cancelled",
                    "instagram", "whatsapp", "telegram", "signal", "facebook", "messenger", "snapchat", "tiktok",
                    "x", "threads", "discord", "slack", "reddit", "pinterest",
                    "notes", "files", "print", "reminders", "shortcuts", "markup", "other")
# Every paywall source (Ent `PaywallSource`). Equal to SOURCES in main() and to
# usage_dashboard.PAYWALL_SOURCES (a test checks both).
ALL_SOURCES = RAIL_SOURCES + ("settings", "onboarding", "onboardingEnd", "eachOpen", "hardGate", "hardReplay")
# US list price of each plan (N10): Lifetime one time; Monthly one time plus each renewal.
# US price of each unlock product by plan and price tier (the last part of the product id). Since 1.3.15 the price
# screen sells lifetime.999, .2999 or .5999 (by the iCloud plan the library needs); monthly.100 and lifetime.1000 stay
# for people with a monthly plan and for those who bought them, as do monthly.299.
TIER_PRICE = {"monthly": {"100": 1.00, "299": 2.99}, "lifetime": {"1000": 10.00, "999": 9.99, "2999": 29.99, "5999": 59.99}}
# Price tiers the report saw in the data that TIER_PRICE does not know. Their money is NOT guessed: it is left out
# and the report prints a warning (a new product needs a line in TIER_PRICE).
UNKNOWN_TIERS = set()
# N10 counts a purchase or a renewal only in a session with daysSinceInstall 0 to 30 ("at day 30").
MONEY_DAYS = 30
# Flow 1 began on the day 1.2 went live. A pull that starts later cuts flow 1.
FLOW1_START = "2026-12-07"
# The App Store launch day. Equal to usage_dashboard.APP_STORE_LAUNCH (a test checks both).
APP_STORE_LAUNCH = "2026-10-29"
# The names the app writes (`OnboardingScreen` and the buttons the first-run flow counts on each
# screen, `AdNetwork`, `PaywallClose` plus `leftApp`, `PaywallLink`, and the `firstEver` words),
# for the exact checks below.
# The screens of the savings path (1.3.15). `savingsAmount` and `savingsPile` are the pile variant's, `savingsChat`
# the chat variant's.
SAVINGS_PATH_SCREENS = ("savingsPay", "savingsGoal", "savingsAmount", "savingsChat", "savingsPile")
SCREEN_BUTTONS = {"welcome": ("continue",), "whatItDoes": ("continue",), "howItWorks": ("continue",), "allowAccess": ("continue",),
                  "walkthrough": ("continue", "skip"), "notifications": ("enableNotifications", "skip"),
                  "subscribe": ("subscribeNow", "tryItFirst", "continue"),
                  **{s: ("continue",) for s in SAVINGS_PATH_SCREENS}}
ONBOARDING_SCREENS = tuple(SCREEN_BUTTONS)
AD_NETWORKS = ("meta", "google", "tiktok")
PAYWALL_CLOSES = ("dismissed", "purchased", "restored", "unlockedElsewhere", "leftApp")
PAYWALL_LINKS = ("terms", "privacy", "support", "supportPage", "restore", "close", "tryAgain")
HARD_OUTCOMES = ("shown", "trialStarted", "monthlyBought", "lifetimeBought", "restored", "leftApp")
HARD_REASONS = ("neverPaid", "trialExpired", "lapsed", "refunded", "familyEnded")
DAYS_TO_FIRST_FACTS = ("delete", "keep", "binEmpty", "paywall", "purchase", "paid", "paywallAfterOnboarding")

SAVINGS_SKIPS = ("underFifty", "overMax", "noFullAccess", "notReady")   # the numbers screen skip reasons (1.3.12)
SAVINGS_PATH_SKIPS = ("underFifty", "underTwoTB", "overMax", "noFullAccess", "notReady", "noProduct", "otherCurrency")   # 1.3.15
SAVINGS_PATH_VARIANTS = ("chat", "pile")
SAVINGS_PATH_PLANS = ("2TB", "6TB", "12TB")
SAVINGS_YEARS = ("1", "5", "10")
NUMBERS_SCREEN_ERA = (1, 3, 12)   # first version with the numbers screen
START_TIPS = ("swipe", "keep", "share", "shrink", "delete", "filter", "bin", "emptyBin")   # path B tips of the start test
# Printed below every table of paywall sources (the report and the dashboard).
TWO_MOMENTS_LINE = "From 1.3.15, `onboardingEnd` and `hardGate` each hold two moments: see the new B table."

def _alt(xs): return "(?:" + "|".join(re.escape(x) for x in xs) + ")"

# The exact key names of the new onboarding families (analytics list section 3)
# that print_onboarding_change() and print_onboarding_funnel() print. main()'s
# unread check counts a key as read only when it matches one of these, so a
# misspelled value (a step, a source, a reason) still shows as unread.
# `eachOpen` is the path B price at each open (start test); from 1.3.15 on new B it comes only after price 8, the
# price behind the first Empty Bin.
_SRC, _P = _alt(ALL_SOURCES), _alt(PLAN_NAMES)
_SCR = _alt(ONBOARDING_SCREENS)
ONBOARDING_KEY_PATTERNS = [re.compile(x + r"\Z") for x in (
    r"walkthrough\.countTimedOut",
    # Hard paywall (1.3.3)
    r"paywall\.hard\." + _alt(HARD_OUTCOMES),
    r"paywall\.hard\.reason\." + _alt(HARD_REASONS),
    r"access\.hardGate\.unknownFailOpen",
    r"onboarding\.replay",
    r"onboarding\.walkthrough\.step\." + _alt(WT_ORDER),
    r"onboarding\.walkthrough\.leftAppAt\." + _alt(WT_ORDER),
    r"onboarding\.walkthrough\.tapDuringPlay\." + _alt(WT_STEPS),
    r"onboarding\.walkthrough\." + _alt(("secondsToContinue", "timedContinue", "mediaFailed", "shareOpened", "skip")),
    r"onboarding\.walkthrough\.skipAt\." + _alt(WT_STEPS + ("none",)),
    r"onboarding\.walkthrough\.shareLink\." + _alt(("shown", "tap")),
    r"onboarding\.walkthrough\.share\." + _alt(WT_SHARE_TARGETS),
    r"onboarding\.resumedAt\." + _alt(("photos", "walkthrough", "notifications", "subscribe")),
    r"paywall\." + _alt(("dismissed", "quickDismiss", "returnedTo", "scrolled")) + r"\.from\." + _SRC,
    r"paywall\.deadEnd\." + _alt(("productsFailed", "paymentsOff", "askToBuyPending")) + r"\.from\." + _SRC,
    r"paywall\.cardUnavailable\." + _P,
    r"purchase\." + _P + r"\." + _alt(("startFrom", "cancelFrom", "pendingFrom", "unverifiedFrom")) + r"\." + _SRC,
    r"restore\." + _alt(("restored", "nothingFound", "failed")) + r"\.from\." + _SRC,
    r"purchaseError\." + _alt(("network", "notAvailableInStorefront", "systemError", "notEntitled", "unsupported", "other")),
    r"purchaseElsewhere\." + _P + r"\." + _alt(("thisInstall", "otherInstall", "noToken", "familyShared")),
    r"firstPaid\." + _P,
    r"firstPaid\." + _P + r"\.\d+",
    r"firstPaid\." + _P + r"\.from\." + _alt(ALL_SOURCES + ("none",)),
    r"firstPaid\.seededAtUpdate",
    r"ads\.paid\." + _alt(("accepted", "notFirst")),
    r"ads\.paid\.missed\." + _alt(("off", "stale", "droppedFull", "droppedAfterWait", "otherSkip")),
    # Numbers screen (1.3.12), read by numbers_screen_lines()
    r"onboarding\.screen\.savings\." + _alt(("shown", "seconds", "timed", "leftApp", "returnedTo", "leftAppSeconds", "secondsAfterReturn", "timedAfterReturn", "unlocked", "startSaving")) + r"(?:\.quick)?",
    r"savings\.paywallDue",
    r"savings\.skip\." + _alt(SAVINGS_SKIPS),
    r"savings\." + _alt(("shown", "startSaving")) + r"\.replay",
    r"savings\.years\." + _alt(SAVINGS_YEARS),
    r"savings\.startSaving\.years\." + _alt(SAVINGS_YEARS),
    r"savings\.estimate\." + _alt(("timedOut", "fewSamples")),
    r"paywall\.savingsBand\.shown(?:\.from\." + _alt(("onboardingEnd", "hardReplay")) + r")?",
    r"paywall\.savingsBand\.droppedCompact",
    r"purchase\." + _alt(("monthly.trialStart", "lifetime.success")) + r"\.afterSavings",
    # Savings path (1.3.15), read by savings_path_lines()
    r"savingsPath\." + _alt(("due", "priceShown")),
    r"savingsPath\.shown(?:\.from\." + _alt(("onboardingEnd", "hardReplay")) + r")?",
    r"savingsPath\.skip\." + _alt(SAVINGS_PATH_SKIPS),
    r"onboarding\.screen\." + _alt(SAVINGS_PATH_SCREENS) + r"\.unlocked",
    r"paywall\.savingsBand\.later(?:\.from\." + _SRC + r")?",
    r"ads\.planTier\." + _alt(SAVINGS_PATH_PLANS) + r"\.sent",
    r"ads\.sent\." + _alt(AD_NETWORKS) + r"\." + _alt(tuple(f"needs{p}Plan" for p in SAVINGS_PATH_PLANS)),
    # Start test (paths A and B), read by start_path_lines()
    r"start\.tip\." + _alt(START_TIPS),
    r"start\.cleared\." + _alt(("shown", "closed")),
    r"start\.firstFilter\." + _alt(("dropped", "finished")),
    r"purchase\.monthly\.(?:\d+\.)?trialStart",
    # The last page when everything was seen
    r"seenAllPage\." + _alt(("videos", "photos")) + r"\." + _alt(("reached", "startAgain")),
    r"seenAllPage\.(?:videos\.toPhotos|photos\.toVideos)",
    # New B (1.3.15), read by new_b_lines()
    r"start\.freeTime\.over",
    r"start\.afterBin\.over",
    r"start\.noBin\.hardPrice\.shown",
    r"start\.later\.(started|done)",
    r"start\.later\.resumedAt\." + _alt(("notifications", "subscribe")),
    r"onboarding\.notifications\.timePicked",
    r"ads\.sent\." + _alt(AD_NETWORKS) + r"\." + _alt(("firstItemInBin", "firstEmptyBin")),
    # Message-me sheet (1.3.12), read by numbers_screen_lines()
    r"paywall\.messageSheet\.shown(?:\.from\." + _SRC + r")?",
    r"paywall\.messageSheet\." + _alt(("message", "trial", "closed")),
    r"purchase\.monthly\." + _alt(("trialStart", "cancelled")) + r"\.fromMessageSheet",
    # The exact families (EXACT_FAMILIES below): every screen, button, source, network, close and
    # link the app can write. main() reads these families by exact name only.
    r"onboarding\.screen\." + _SCR + r"\." + _alt(("shown", "seconds", "timed", "leftApp", "returnedTo", "leftAppSeconds", "secondsAfterReturn", "timedAfterReturn")),
    r"onboarding\.screen\.subscribe\.unlocked",
    *(r"onboarding\.screen\." + re.escape(s) + r"\." + _alt(buttons) + r"(?:\.quick)?" for s, buttons in SCREEN_BUTTONS.items()),
    r"paywall\.shown\." + _SRC,
    r"purchase\." + _P + r"\.from\." + _SRC,
    r"ads\.sent\." + _alt(AD_NETWORKS) + r"\." + _alt(("paid", "tutorialCompleted")),
    r"paywall\." + _alt(("seconds", "timedClose")) + r"\." + _alt(PAYWALL_CLOSES) + r"(?:\.from\." + _SRC + r")?",
    r"paywall\.seconds\.leftApp\.viaLink",
    r"paywall\.timedClose\.viaLink",
    r"paywall\.leftApp(?:\.from\." + _SRC + r"|\.viaLink\." + _alt(PAYWALL_LINKS) + r")?",
)]
# Key families that feed the onboarding numbers (screens, paywall sources, purchase sources, the
# Paid and Complete Tutorial ad events, paywall time and leaves). The older check read them by a
# wildcard or a prefix, so a wrong spelling passed as read and its numbers were silently lost.
EXACT_FAMILIES = re.compile(r"onboarding\.screen\.|paywall\.shown\.|paywall\.seconds\.|paywall\.timedClose\.|paywall\.leftApp"
                            r"|purchase\.[^.]+\.from\.|ads\.sent\..*\.(?:paid|tutorialCompleted)\Z")

def is_onboarding_key(k):
    """Pure. True when `k` is an exact key of a new onboarding family or of an exact family."""
    return any(p.match(k) for p in ONBOARDING_KEY_PATTERNS)

def is_exact_family(k):
    """Pure. True when `k` belongs to a family that is read by exact name only."""
    return bool(EXACT_FAMILIES.match(k))

def count_is_read(k, named, scanned):
    """Pure. True when the report reads the count key `k`. A key of an exact family is read only
    by its exact name. Any other key is read by an exact name, by a name in `named` (a `*` in it
    is a wildcard), or by a prefix in `scanned`, as before."""
    import fnmatch
    if is_onboarding_key(k): return True
    if is_exact_family(k): return False
    return k in named or any("*" in n and fnmatch.fnmatch(k, n) for n in named) or any(k.startswith(p) for p in scanned)

def fact_is_exempt(k):
    """Pure. True for a fact family the "facts not read" check skips. `daysToFirst.` is an exact
    list (DAYS_TO_FIRST_FACTS), so a wrong spelling shows as not read."""
    if k.startswith("daysToFirst."): return k[len("daysToFirst."):] in DAYS_TO_FIRST_FACTS
    return k.startswith(("firstLoadMs.", "sort.", "filters.", "types."))

def month_range(since, month):
    """Pure. Every "YYYY-MM" from the month of `since` (YYYY-MM or YYYY-MM-DD)
    through `month`, inclusive. If `since` is after `month`, just `month`.
    Same rule as usage_dashboard.month_range."""
    ly, lm = int(since[:4]), int(since[5:7])
    ty, tm = int(month[:4]), int(month[5:7])
    y, m = (ly, lm) if (ly, lm) <= (ty, tm) else (ty, tm)
    months = []
    while (y, m) <= (ty, tm):
        months.append(f"{y:04d}-{m:02d}")
        y, m = (y + 1, 1) if m == 12 else (y, m + 1)
    return months

def pull_start(since, month):
    """Pure. The first day ("YYYY-MM-DD") a pull covers: the `since` day, the first day of the
    `since` month, or (no `since`, or a `since` after `month`) the first day of `month`."""
    if since and since[:7] <= month: return since if len(since) >= 10 else since[:7] + "-01"
    return month + "-01"

def flow1_cut(start_day):
    """Pure. `start_day` when a pull that starts there cuts flow 1 (it starts after FLOW1_START),
    else None. Flow 1 installs before that day would be missing from the pull."""
    return start_day if start_day > FLOW1_START else None

def install_fact(rs, key):
    """The value of an install fact: the newest session of the install that carries it, else None."""
    for r in sorted(rs, key=lambda r: r.get("startedAt") or "", reverse=True):
        v = r["facts"].get(key)
        if v is not None: return v
    return None

def install_fact_int(rs, key):
    v = install_fact(rs, key)
    return int(v) if v is not None and v.lstrip("-").isdigit() else None

def count_in(rs, key): return sum(r["counts"].get(key, 0) for r in rs)
def has_in(rs, key): return count_in(rs, key) > 0

_APP_VERSION = re.compile(r"\s*(\d+)\.(\d+)(?:\.(\d+))?")

def app_version(r):
    """Pure. The version of a session's `app` text ("1.2 (1)") as (major, minor, patch), or None."""
    m = _APP_VERSION.match(r.get("app") or "")
    return (int(m.group(1)), int(m.group(2)), int(m.group(3) or 0)) if m else None

TRIAL_ERA_APP = (1, 3, 3)   # from this version a monthly `purchase.monthly.success` can be a free-trial start

def monthly_paid_install(rs):
    """Pure. True when the install paid for a monthly plan: `firstPaid.monthly` (a real charge). For data from before
    trials existed (no session on 1.3.3 or later, no trial key) a `purchase.monthly.success` was a payment, so it counts.
    A trial start alone is NOT a buyer (1.3.5: 10 trials and 0 charges are 0 buyers)."""
    if has_in(rs, "firstPaid.monthly"): return True
    if not has_in(rs, "purchase.monthly.success"): return False
    if has_in(rs, "purchase.monthly.trialStart") or has_in(rs, "paywall.hard.trialStarted"): return False
    return not any((app_version(r) or (0, 0, 0)) >= TRIAL_ERA_APP for r in rs)

def monthly_trial_only_install(rs):
    """Pure. True when the install started a monthly free trial and has no real charge: `purchase.monthly.trialStart`,
    or for 1.3.3 and 1.3.4 data `paywall.hard.trialStarted`, or a monthly success with no `firstPaid.monthly`."""
    if monthly_paid_install(rs): return False
    return (has_in(rs, "purchase.monthly.trialStart") or has_in(rs, "paywall.hard.trialStarted")
            or has_in(rs, "purchase.monthly.success"))

def is_app_12(r):
    """Pure. True for a session on version 1.2 exactly ("1.2 (1)"), not 1.2.1 and not 1.20."""
    return app_version(r) == (1, 2, 0)

def valid_dsi(r):
    """Pure. A session's `daysSinceInstall`, or None when it is missing or negative (the app
    writes -1 when it has no value)."""
    d = r.get("daysSinceInstall")
    return d if isinstance(d, int) and not isinstance(d, bool) and d >= 0 else None

def format_trail(raw):
    """Pure. One install's `onboarding.trail` fact (tokens `name@seconds` joined by `>`, a swipe run
    `swipe*14@31`, a cap mark `trunc`) as one arrow line: `welcome 0s > welcome.continue 4s > swipe*14 31s`."""
    out = []
    for token in raw.split(">"):
        if not token: continue
        name, _, secs = token.partition("@")
        out.append(f"{name} {secs}s" if secs.isdigit() else name)
    return " > ".join(out)

def trail_lines(sessions):
    """Pure. One (install, line) per install that has an `onboarding.trail` fact: the newest session
    that carries it (the trail only grows), the install id cut to 6 characters like the other blocks,
    sorted by the install's first session."""
    by = collections.defaultdict(list)
    for r in sessions: by[r["install"]].append(r)
    rows = []
    for install, rs in by.items():
        raw = install_fact(rs, "onboarding.trail")
        if raw: rows.append((min(r.get("startedAt") or "" for r in rs), install[:6].upper(), format_trail(raw)))
    return [(i, line) for _, i, line in sorted(rows)]

def _by_start(rs): return sorted(rs, key=lambda r: r.get("startedAt") or "")

# New B (1.3.15): every new install gets letter B with the source word `all`. Letter B with another source word
# is old B (1.3.14). New installs of 1.3.4 to 1.3.13 had the start of letter A before the test (old A).
NEW_B_FROM_APP = (1, 3, 15)
NEW_B_SOURCE = "all"
OLD_A_APPS = ((1, 3, 4), (1, 3, 13))

def is_new_b(rs):
    """Pure. True for letter B with the source word `all`."""
    return install_fact(rs, "start.path") == "B" and install_fact(rs, "start.pathSource") == NEW_B_SOURCE

def is_mixed_b(rs):
    """Pure. True for a new B install whose first session is below 1.3.15: it began 1.3.14 with no letter."""
    v = app_version(_by_start(rs)[0])
    return is_new_b(rs) and v is not None and v < NEW_B_FROM_APP

def _began_as_old_a(rs):
    """Pure. No letter, a first pulled session on 1.3.4 to 1.3.13, and the new flow. It does not ask for day 0:
    an install older than the pull has lost that session, and it must still be counted as left out."""
    v = app_version(_by_start(rs)[0])
    return (install_fact(rs, "start.path") is None and v is not None and OLD_A_APPS[0] <= v <= OLD_A_APPS[1]
            and (install_fact(rs, "onboardingFlowVersion") == "2" or is_new_flow_install(rs)))

def is_old_a(rs):
    """Pure. True for a new install of 1.3.4 to 1.3.13 with no letter: the same start as letter A."""
    return _began_as_old_a(rs) and valid_dsi(_by_start(rs)[0]) == 0 and is_new_flow_install(rs)

def is_returner(rs):
    """Pure. True for an install with flow value 2 that did not begin on the new build: its first
    session with flow value 2 has `daysSinceInstall` above 0, or it has a session on an older app
    version. The app gives flow value 2 to an install that stopped before the photo answer on an
    older build and came back on the new one. Such an install is days or weeks old when it sees
    the new onboarding, so it is not a new install and never counts in flow 2."""
    first2 = next((r for r in _by_start(rs) if r["facts"].get("onboardingFlowVersion") == "2"), None)
    if first2 is None: return False
    if (valid_dsi(first2) or 0) > 0: return True
    v2 = app_version(first2)
    return v2 is not None and any(v is not None and v < v2 for v in map(app_version, rs))

def flow_of(rs):
    """Pure. Which first-run flow one install had (list section 2). `rs` = the install's sessions.
    "2": flow value 2 and the install began on the new build (a true new install).
    "1.5": it was mid-flow at the update (in neither flow).
    "1": the welcome screen was shown in a 1.2 session, and the flow value is missing, 1, or 2 for
         a returner (it started the old onboarding on 1.2 and came back on the new build later).
    "returned": a returner that never saw the 1.2 welcome (in neither flow).
    "other": a flow value the list does not have (in neither flow, counted on its own).
    None: no flow value and no 1.2 welcome (an older build)."""
    v = install_fact(rs, "onboardingFlowVersion")
    if v == "1.5": return "1.5"
    back = v == "2" and is_returner(rs)
    if v == "2" and not back: return "2"
    if v not in (None, "1", "2"): return "other"
    if any(is_app_12(r) and r["counts"].get("onboarding.screen.welcome.shown", 0) > 0 for r in rs): return "1"
    return "returned" if back else None

def last_walkthrough_step(rs):
    """Pure. The furthest walk-through step an install reached (WT_ORDER), or None."""
    last = None
    for s in WT_ORDER:
        if has_in(rs, f"onboarding.walkthrough.step.{s}"): last = s
    return last

def _paid_plans_flow1(rs):
    """Flow 1: plans with a purchase success in a 1.2 session (the 1.2 paywall)."""
    return {p for p in PLAN_NAMES if any(is_app_12(r) and r["counts"].get(f"purchase.{p}.success", 0) > 0 for r in rs)}

def _paid_plans_flow2(rs):
    """Flow 2: plans with the clean payer key firstPaid.<p>."""
    return {p for p in PLAN_NAMES if has_in(rs, f"firstPaid.{p}")}

def _money_30(rs, flow):
    """Pure. N10 for one install: list-price money in its first 30 days (analytics list, N10).
    Only sessions with `daysSinceInstall` 0 to MONEY_DAYS count. Capped at one purchase per plan
    (flow 2: the first plan paid only, see below):
    Lifetime at its tier price if bought (1000 = $10.00, 999 = $9.99); Monthly at its tier price (100 = $1.00,
    299 = $2.99) once, plus `renewal.monthly.<tier>` renewals over all tiers at each tier's price, if bought.
    Flow 1: a purchase counts only in a 1.2 session (`purchase.lifetime.999.success`,
    `purchase.monthly.299.success`). Flow 2: `firstPaid.<p>` only (N10): a listener success from
    another device of the same buyer is not money. A flow-2 buyer of Monthly then Lifetime holds
    `firstPaid.monthly` only, so the Lifetime is not added (the list's rule).
    Both flows use the same window, so the older flow gets no extra renewals."""
    w = [r for r in rs if valid_dsi(r) is not None and valid_dsi(r) <= MONEY_DAYS]
    w12 = [r for r in w if is_app_12(r)]
    def tiers_bought(plan):
        """The tiers of `plan` bought in the window, by the flow's own key (flow 1: purchase.<plan>.<tier>.success
        in a 1.2 session; flow 2: firstPaid.<plan>.<tier>, else the plan key alone with the earlier tier)."""
        found = []
        for tier in TIER_PRICE[plan]:
            key = f"purchase.{plan}.{tier}.success" if flow == "1" else f"firstPaid.{plan}.{tier}"
            if has_in(w12 if flow == "1" else w, key): found.append(tier)
        if not found and flow != "1" and has_in(w, f"firstPaid.{plan}"):
            found.append("299" if plan == "monthly" else "999")   # an install from before the tier keys
        return found
    import re as _re
    for r in w:
        for k in r["counts"]:
            m = _re.fullmatch(r"(?:purchase\.(monthly|lifetime)\.(\d+)\.success|firstPaid\.(monthly|lifetime)\.(\d+)|renewal\.(monthly)\.(\d+))", k)
            if m:
                plan = m.group(1) or m.group(3) or m.group(5)
                tier = m.group(2) or m.group(4) or m.group(6)
                if tier not in TIER_PRICE[plan]: UNKNOWN_TIERS.add(f"{plan}.{tier}")
    life = tiers_bought("lifetime")
    monthly = tiers_bought("monthly")
    total = 0.0
    if life:
        total += max(TIER_PRICE["lifetime"][t] for t in life)           # one lifetime purchase at most
    if monthly:
        # Each renewal at its own tier (the app writes `renewal.monthly.<tier>`), over all tiers.
        renewals = sum(count_in(w, f"renewal.monthly.{t}") for t in TIER_PRICE["monthly"])
        # A free trial's first charge is a renewal (reason `.renewal`), so `renewal.monthly.<tier>` already holds
        # it, and so does `firstPaid.monthly`. An install that started a trial and has a renewal in the window
        # has its first paid month in the renewals: adding the first month again would count it twice.
        # `purchase.monthly.trialStart` is the 1.3.5 key; `paywall.hard.trialStarted` is the 1.3.3 and 1.3.4 one.
        started_trial = has_in(w, "purchase.monthly.trialStart") or has_in(w, "paywall.hard.trialStarted")
        if not (started_trial and renewals > 0):
            total += max(TIER_PRICE["monthly"][t] for t in monthly)     # the first month at the tier bought
        for tier, price in TIER_PRICE["monthly"].items():
            total += price * count_in(w, f"renewal.monthly.{tier}")
    return total

def _within_7(d): return d is not None and 0 <= d <= 6

def _on_newer_build_before_day_7(rs):
    """A flow-1 install that ran a build after 1.2 in its first 7 days: from then on it could
    not pay on the 1.2 paywall, so its 7-day window on 1.2 is cut short."""
    return any((app_version(r) or (0, 0, 0)) > (1, 2, 0) and valid_dsi(r) is not None and valid_dsi(r) <= 6 for r in rs)

def install_day(rs):
    """Pure. The install day (a datetime.date), or None: a session's `day` minus its
    `daysSinceInstall`, from the first session that has both. A negative `daysSinceInstall`
    is the app's "missing" value and is not used."""
    for r in _by_start(rs):
        dsi = valid_dsi(r)
        if dsi is None or not r.get("day"): continue
        try: day = datetime.date.fromisoformat(r["day"])
        except ValueError: continue
        return day - datetime.timedelta(days=dsi)
    return None

def install_age(rs, asof):
    """Pure. Whole days from the install day (install_day) to `asof` (a datetime.date), or None.
    An install that never opens the app again still ages (not the newest session's
    `daysSinceInstall`, which counts only people who came back)."""
    d = install_day(rs)
    return None if d is None else (asof - d).days

def install_dates(groups):
    """Pure. "installs from YYYY-MM-DD to YYYY-MM-DD" over the install days of `groups` (lists
    of one install's sessions), or "installs from n/a" when no install has an install day."""
    days = [d for d in map(install_day, groups) if d is not None]
    return f"installs from {min(days).isoformat()} to {max(days).isoformat()}" if days else "installs from n/a"

def report_asof(month, today=None):
    """Pure. The day the cohort ages are measured at: today, or the last day of
    `month` when that month is over (later payments are not in the pull)."""
    today = today or datetime.date.today()
    y, m = int(month[:4]), int(month[5:7])
    end = datetime.date(y + (m == 12), m % 12 + 1, 1) - datetime.timedelta(days=1)
    return min(today, end)

def _channel_of(r): return r.get("effectiveChannel", r["facts"].get("installChannel"))

def _predates_launch(r, launch):
    """A session that says its install is older than the App Store launch (one day of slack),
    as usage_dashboard.tester_reason."""
    dsi = valid_dsi(r)
    if dsi is None or not r.get("day"): return False
    try: elapsed = (datetime.date.fromisoformat(r["day"]) - datetime.date.fromisoformat(launch)).days
    except ValueError: return False
    return dsi > elapsed + 1

def onboarding_scope(sessions, channel, launch=APP_STORE_LAUNCH):
    """Pure. The sessions the "Onboarding change" block reads, and what the tester rule left
    out. The text report and the dashboard both call this, so they apply one rule.
    `sessions` = every pulled session of every channel, each with r["effectiveChannel"]
    (tag_channels). `channel` = the --channel value; None or "all" = no filter.
    An install stays when its sessions are on `channel` or `unknown` (an `unknown` session is
    not proof of another channel: the app could not read StoreKit then). Left out and counted:
      testers = installs with a session on `channel` and a session on another known channel; and,
                for appStore, installs with a session that says the install is older than `launch`.
      unknown = installs whose sessions are all `unknown` (the app could not read the channel;
                such an install has no session that proves its channel).
    Installs that are only on another known channel are not counted: they are not this block's.
    The rule sees only the pulled sessions. The dashboard pulls from launch and the report from
    --since, so a tester whose other-channel sessions are all older than --since is seen only
    by the dashboard (a report with --since 2026-10 sees the same sessions as the dashboard).
    Returns (sessions, {"channel", "testers", "unknown"})."""
    info = {"channel": channel, "testers": 0, "unknown": 0}
    if not channel or channel == "all": return list(sessions), info
    by = collections.defaultdict(list)
    for r in sessions: by[r["install"]].append(r)
    keep = []
    for rs in by.values():
        chans = {_channel_of(r) for r in rs}
        if channel not in chans:
            if chans <= {"unknown", None} and channel != "unknown": info["unknown"] += 1
            continue
        # Another known channel. For --channel unknown, every other value is another channel.
        other = chans - {channel} if channel == "unknown" else chans - {channel, "unknown", None}
        if other or (channel == "appStore" and any(_predates_launch(r, launch) for r in rs)):
            info["testers"] += 1
            continue
        keep.extend(rs)
    return keep, info

def _ratio(n, d): return f"{n}/{d} ({pct(n, d)})"

TOO_EARLY_7 = "too early (no install is 7+ days old yet)"
TOO_EARLY_30 = "too early (no install is 30+ days old yet)"

def rate_7(n, d):
    """Pure. The text of a 7-day rate over installs 7+ days old: "n/d (p%) of installs 7+ days
    old", or "too early" when no install is that old. Never 0/0 and never 0% for an empty group."""
    return f"{_ratio(n, d)} of installs 7+ days old" if d else TOO_EARLY_7

def money_per_100(P):
    """Pure. The N10 text of one flow: "$N" (money in the first 30 days x 100 / installs 30+ days
    old), or "too early" when no install is 30+ days old."""
    return f"${P['money'] * 100 / P['mature30']:.0f}" if P["mature30"] else TOO_EARLY_30

def money_rule():
    """Pure. The N10 rule in plain words, for the report and the dashboard."""
    return ("Lifetime one time ($10.00 tier 1000, $9.99 tier 999, $29.99 tier 2999, $59.99 tier 5999), Monthly one time ($1.00 tier 100, $2.99 tier 299) plus each renewal at its tier, "
            f"each only when it happened on day 0 to {MONEY_DAYS} after the install; flow 2 counts the first plan paid only")

def onboarding_change(S, asof=None):
    """Pure. The numbers of the "Onboarding change" block, from the session list S (after
    onboarding_scope). Per INSTALL over all its sessions. `asof` (a datetime.date, default
    today) is the day the "N+ days old" groups are aged at."""
    asof = asof or datetime.date.today()
    def aged(rs, n):
        a = install_age(rs, asof)
        return a is not None and a >= n
    by = collections.defaultdict(list)
    for r in S: by[r["install"]].append(r)
    flows = {"1": [], "2": [], "1.5": [], "returned": [], "other": []}
    flowOf, returners = {}, []
    for rs in by.values():
        f = flow_of(rs)
        flowOf[id(rs)] = f
        if f: flows[f].append(rs)
        if install_fact(rs, "onboardingFlowVersion") == "2" and is_returner(rs): returners.append(rs)
    O = {"installs": len(by), "flows": {k: len(flows[k]) for k in ("1", "2", "1.5", "other")}, "per": {}}
    # Returners: flow value 2, but the install began on an older build. Never in flow 2.
    O["returners"] = {"n": len(returners), "inFlow1": sum(1 for rs in returners if flowOf[id(rs)] == "1"),
                      "payers": sum(1 for rs in returners if _paid_plans_flow2(rs))}
    def per(f, L):
        paid = (_paid_plans_flow1 if f == "1" else _paid_plans_flow2)
        daysKey = "daysToFirst.purchase" if f == "1" else "daysToFirst.paid"
        payers = [rs for rs in L if paid(rs)]
        within7 = [rs for rs in payers if _within_7(install_fact_int(rs, daysKey))]
        mature7 = [rs for rs in L if aged(rs, 7)]
        mature30 = [rs for rs in L if aged(rs, 30)]
        # N10, the same rule in both flows: list-price money in the first 30 days (_money_30).
        perInstall = [_money_30(rs, f) for rs in mature30]
        money, moneyPayers = sum(perInstall), sum(1 for m in perInstall if m > 0)
        # Flow 1 reads the old onboarding: the feed and the opt-in count only in 1.2 sessions.
        own = (lambda rs: [r for r in rs if is_app_12(r)]) if f == "1" else (lambda rs: rs)
        mature7ids = {id(rs) for rs in mature7}
        P = {"n": len(L), "payers": len(payers), "within7": len(within7),
             "mature7": len(mature7), "within7Mature": sum(1 for rs in within7 if id(rs) in mature7ids),
             "completed": sum(1 for rs in L if has_in(own(rs), "onboarding.completed")), "dates": install_dates(L),
             "mix": {p: sum(1 for rs in payers if p in paid(rs)) for p in PLAN_NAMES},
             "mature30": len(mature30), "money": money, "moneyPayers": moneyPayers,
             "optIn": sum(1 for rs in L if any(has_in(own(rs), f"purchase.{p}.from.onboarding") for p in PLAN_NAMES))}
        if f == "1":   # the 7-day window on 1.2 is cut short for these installs
            P["updatedEarly"] = sum(1 for rs in L if _on_newer_build_before_day_7(rs))
        if f == "2":   # the flow-1 formula on flow 2, over the same installs 7+ days old, as a cross-check
            P["crossWithin7Mature"] = sum(1 for rs in mature7 if any(has_in(rs, f"purchase.{p}.success") for p in PLAN_NAMES)
                                          and _within_7(install_fact_int(rs, "daysToFirst.purchase")))
        return P
    for f in ("1", "2"): O["per"][f] = per(f, flows[f])
    # New B has its price at another moment: it stays in payers, money, Paid events, the walk-through count and
    # the day-0 use, and it is left out of the results of the first price and of "reached the paywall".
    newB = [rs for rs in by.values() if is_new_b(rs)]
    O["newB"] = {"n": len(newB), "per": {"new B": per("2", [rs for rs in flows["2"] if is_new_b(rs)]),
                                         "all others": per("2", [rs for rs in flows["2"] if not is_new_b(rs)])}}
    # Onboarding paywall (V4, F4). Installs with F3 = 1.5 are left out. Returners stay: they saw it.
    inScope = [rs for rs in by.values() if flowOf[id(rs)] != "1.5" and not is_new_b(rs)]
    shownEnd = [rs for rs in inScope if has_in(rs, "paywall.shown.onboardingEnd")]
    results = collections.Counter(install_fact(rs, "onboardingPaywallResult") or "none" for rs in shownEnd)
    closers = [rs for rs in inScope if install_fact(rs, "onboardingPaywallResult") == "dismissed"]
    O["paywall"] = {
        "shown": len(shownEnd), "results": results,
        "boughtOnIt": sum(1 for rs in shownEnd if any(has_in(rs, f"purchase.{p}.from.onboardingEnd") for p in PLAN_NAMES)),
        "closers": len(closers),
        "reopened": sum(1 for rs in closers if install_fact_int(rs, "daysToFirst.paywallAfterOnboarding") is not None),
        "reopenedBy": {s: sum(1 for rs in closers if has_in(rs, f"paywall.shown.{s}")) for s in RAIL_SOURCES + ("settings",)},
        "reopenDays": [install_fact_int(rs, "daysToFirst.paywallAfterOnboarding") for rs in closers if install_fact_int(rs, "daysToFirst.paywallAfterOnboarding") is not None],
        "paidLater": [rs for rs in closers if _paid_plans_flow2(rs)],
    }
    O["paywall"]["paidLater"] = [{"plans": sorted(_paid_plans_flow2(rs)), "days": install_fact_int(rs, "daysToFirst.paid"),
                                  "from": sorted({k.split(".from.", 1)[1] for r in rs for k, v in r["counts"].items()
                                                  if k.startswith("firstPaid.") and ".from." in k and v > 0})} for rs in O["paywall"]["paidLater"]]
    # Walk-through (N7).
    wt = [rs for rs in by.values() if has_in(rs, "onboarding.screen.walkthrough.shown")]
    stepLast = collections.Counter(last_walkthrough_step(rs) or "none" for rs in wt)
    secs = [v for v in (install_fact_int(rs, "walkthrough.secondsToEnd") for rs in wt) if v is not None]
    startMs = [v for v in (install_fact_int(rs, "walkthrough.startMs") for rs in wt) if v is not None]
    def rm(rs):   # session fact "1"/"0" (Usage.swift), read from the walk-through session itself
        r = next((r for r in _by_start(rs) if r["counts"].get("onboarding.screen.walkthrough.shown", 0) > 0), None)
        return r is not None and r["facts"].get("reduceMotion") in ("1", "true")
    O["walk"] = {
        # A Skip tap leaves on purpose (the next screen follows): not a drop-out.
        "n": len(wt), "noContinue": sum(1 for rs in wt if not has_in(rs, "onboarding.screen.walkthrough.continue")
                                         and not has_in(rs, "onboarding.walkthrough.skip")),
        "skipped": sum(1 for rs in wt if has_in(rs, "onboarding.walkthrough.skip")),
        "skipAt": {s: sum(1 for rs in wt if has_in(rs, f"onboarding.walkthrough.skipAt.{s}")) for s in WT_STEPS + ("none",)},
        "skipSeconds": [v for v in (install_fact_int(rs, "onboarding.walkthrough.skipSeconds") for rs in wt) if v is not None],
        "linkShown": sum(1 for rs in wt if has_in(rs, "onboarding.walkthrough.shareLink.shown")),
        "linkTap": sum(1 for rs in wt if has_in(rs, "onboarding.walkthrough.shareLink.tap")),
        "reached": {s: sum(1 for rs in wt if has_in(rs, f"onboarding.walkthrough.step.{s}")) for s in WT_ORDER},
        "last": stepLast,
        "leftAt": {s: count_in([r for rs in wt for r in rs], f"onboarding.walkthrough.leftAppAt.{s}") for s in WT_ORDER},
        "taps": {s: count_in([r for rs in wt for r in rs], f"onboarding.walkthrough.tapDuringPlay.{s}") for s in WT_STEPS},
        "secondsToEnd": secs, "startMs": startMs,
        "mediaFailed": count_in([r for rs in wt for r in rs], "onboarding.walkthrough.mediaFailed"),
        "shareOpened": count_in([r for rs in wt for r in rs], "onboarding.walkthrough.shareOpened"),
        "share": {t: count_in([r for rs in wt for r in rs], f"onboarding.walkthrough.share.{t}") for t in WT_SHARE_TARGETS},
        "countTimedOut": sum(1 for rs in by.values() if has_in(rs, "walkthrough.countTimedOut")),
        "countMs": [v for v in (install_fact_int(rs, "walkthrough.countMs") for rs in by.values()) if v is not None],
        "videosFound": collections.Counter(v for v in (install_fact(rs, "walkthrough.videosFound") for rs in by.values()) if v is not None),
        "reduceMotion": {"n": sum(1 for rs in wt if rm(rs)),
                         "noContinue": sum(1 for rs in wt if rm(rs) and not has_in(rs, "onboarding.screen.walkthrough.continue")
                                                          and not has_in(rs, "onboarding.walkthrough.skip")),
                         "secondsToEnd": [v for v in (install_fact_int(rs, "walkthrough.secondsToEnd") for rs in wt if rm(rs)) if v is not None]},
        "continueSeconds": count_in([r for rs in wt for r in rs], "onboarding.walkthrough.secondsToContinue"),
        "continueTimed": count_in([r for rs in wt for r in rs], "onboarding.walkthrough.timedContinue"),
    }
    # Does the walk-through cost paywall views? (N11) An unlocked person skips the last screen in
    # both flows (`onboarding.autoSkip.subscribe`), so both flows count that skip as reached.
    def reachedPaywall(rs): return has_in(rs, "paywall.shown.onboardingEnd") or has_in(rs, "onboarding.autoSkip.subscribe")
    def reachedLastScreen(rs): return has_in(rs, "onboarding.screen.subscribe.shown") or has_in(rs, "onboarding.autoSkip.subscribe")
    f2 = flows["2"]
    past = [rs for rs in f2 if has_in(rs, "onboarding.shown") and not is_new_b(rs)]
    withWalk = [rs for rs in past if has_in(rs, "onboarding.screen.walkthrough.shown")]
    skipWalk = [rs for rs in past if has_in(rs, "onboarding.autoSkip.walkthrough")]
    # Flow 1 reference: the old onboarding only, so 1.2 sessions only (a returner's new flow is not it).
    f1past = [[r for r in rs if is_app_12(r)] for rs in flows["1"]]
    f1past = [rs for rs in f1past if has_in(rs, "onboarding.shown")]
    O["cost"] = {"past": len(past), "reached": sum(1 for rs in past if reachedPaywall(rs)),
                 "withWalk": len(withWalk), "withWalkReached": sum(1 for rs in withWalk if reachedPaywall(rs)),
                 "skipWalk": len(skipWalk), "skipWalkReached": sum(1 for rs in skipWalk if reachedPaywall(rs)),
                 "f1past": len(f1past), "f1reached": sum(1 for rs in f1past if reachedLastScreen(rs))}
    # Did it teach? (N12): use on day 0 (every session with daysSinceInstall 0), existing keys only.
    # Not the first session alone: a person who leaves the app in the onboarding and comes back
    # a minute later has the use in a second session of the same day.
    def day0(rs): return [r for r in rs if valid_dsi(r) == 0]
    def day0_use(rs, keys): return any(r["counts"].get(k, 0) > 0 for r in day0(rs) for k in keys)
    use = (("bin opens", ("bin.open",)), ("empty-bin taps", ("bin.emptyTapped",)), ("switch to photos", ("modeSwitchTo.photos",)),
           ("settings opens", ("settingsOpened",)), ("share sheets", ("shareSheetOpened.videos", "shareSheetOpened.photos")),
           ("shrink sheets", ("shrink.sheet",)), ("keeps", ("action.videos.keep", "action.photos.keep")))
    groups = {"flow 1": flows["1"], "flow 2": f2,
              "flow 2 walk-through shown": [rs for rs in f2 if has_in(rs, "onboarding.screen.walkthrough.shown")],
              "flow 2 walk-through auto-skipped (fewer than 3 videos)": [rs for rs in f2 if has_in(rs, "onboarding.autoSkip.walkthrough")]}
    O["teach"] = {g: {"n": sum(1 for rs in L if day0(rs)), **{label: sum(1 for rs in L if day0_use(rs, keys)) for label, keys in use}} for g, L in groups.items()}
    O["teachLabels"] = [label for label, _ in use]
    # Payers and ad events (G1, K24, V5, K28, K29).
    allS = list(S)
    O["pay"] = {
        "firstPaidInstalls": {p: sum(1 for rs in by.values() if has_in(rs, f"firstPaid.{p}")) for p in PLAN_NAMES},
        # firstPaid.<p>.<tier>: installs per plan and price tier (K25).
        "firstPaidTiers": collections.Counter(k[len("firstPaid."):] for rs in by.values()
                                              for k in {k for r in rs for k, v in r["counts"].items() if v > 0 and re.fullmatch(r"firstPaid\.(monthly|lifetime)\.\d+", k)}),
        "successInstalls": {p: sum(1 for rs in by.values() if has_in(rs, f"purchase.{p}.success")) for p in PLAN_NAMES},
        "trialOnlyInstalls": sum(1 for rs in by.values() if monthly_trial_only_install(rs)),
        "seeded": sum(1 for rs in by.values() if has_in(rs, "firstPaid.seededAtUpdate")),
        "elsewhere": {o: sum(r["counts"].get(f"purchaseElsewhere.{p}.{o}", 0) for r in allS for p in PLAN_NAMES) for o in ("thisInstall", "otherInstall", "noToken", "familyShared")},
        "metaPaid": count_in(allS, "ads.sent.meta.paid"), "accepted": count_in(allS, "ads.paid.accepted"), "notFirst": count_in(allS, "ads.paid.notFirst"),
        "missed": {o: count_in(allS, f"ads.paid.missed.{o}") for o in ("off", "stale", "droppedFull", "droppedAfterWait", "otherSkip")},
    }
    return O

def avg_of(xs, unit=""):
    """Pure. An average with its group size beside it: "27.0 s (of 12)", or "n/a"."""
    return f"{sum(xs)/len(xs):.1f}{unit} (of {len(xs)})" if xs else "n/a"

def limits_text(O, scope=None):
    """Pure. The one "limits" sentence set below the flow lines: what the flow numbers cannot
    show, with the three counts. `scope` = the dict from onboarding_scope() (None = no filter)."""
    left = (f"Left out of this block: installs with channel unknown: {scope['unknown']}; tester installs "
            f"(a session on another channel, or an install older than the App Store launch): {scope['testers']}."
            if scope and scope.get("channel") not in (None, "all") else "Left out of this block: none (no channel filter).")
    return (f"flow 1 counts a payment only in a 1.2 session, and it counts each unlock that reached the app (also Family Sharing or another phone); "
            f"flow-1 installs on a newer build before day 7: {O['per']['1'].get('updatedEarly', 0)}. "
            f"\"payers ever\" has no time limit, and flow 1 is older. {left}")

def print_onboarding_change(S, asof=None, cut_from=None, scope=None, month=None):
    """The "Onboarding change" block: flow 1 (old onboarding) against flow 2 (new).
    Over S (the sessions from onboarding_scope). Lines never start with a bare videos/photos word.
    `cut_from` ("YYYY-MM-DD") = the pull starts there, after flow 1 began: the first line warns.
    `scope` = what onboarding_scope() left out. `month` = --month, for the example command."""
    O = onboarding_change(S, asof)
    if cut_from:
        print(f"WARNING: the onboarding change numbers below are wrong. This pull starts on {cut_from}, but flow 1 began on {FLOW1_START} "
              f"(the day 1.2 went live): flow 1 installs and payments before {cut_from} are missing. Run with --since 2026-12, for example: "
              f"python3 scripts/usage_report.py --env production --channel appStore --since 2026-12 --month {month or 'YYYY-MM'}")
    print("Onboarding change (flow 1 = started onboarding on 1.2, flow 2 = new installs that started on the new build; installs with flow value 1.5 left out)")
    print(f"  installs per flow: flow 1 = {O['flows']['1']}   flow 2 = {O['flows']['2']}   mid-flow at update (1.5) = {O['flows']['1.5']}   other flow value: {O['flows']['other']}")
    B = O["returners"]
    print(f"  returners (flow value 2, but the install began on an older build; never in flow 2): {B['n']}   paid after the return: {B['payers']}   "
          f"counted in flow 1 because they saw the 1.2 welcome: {B['inFlow1']}")
    for f in ("1", "2"):
        P = O["per"][f]
        if not P["n"]: print(f"  flow {f}: n/a (no installs yet)"); continue
        mix = "  ".join(f"{p}={n}" for p, n in P["mix"].items())
        head = rate_7(P["within7Mature"], P["mature7"])
        print(f"  flow {f}: payers within 7 days: {head}   (all installs, also the young: {_ratio(P['within7'], P['n'])})   payers ever {P['payers']} ({mix})   reached the feed {_ratio(P['completed'], P['n'])}   {P['dates']}")
        if f == "2":
            print(f"  flow 2 cross-check with the flow-1 formula (each unlock counts, days to first purchase 0-6): {rate_7(P['crossWithin7Mature'], P['mature7'])}")
        if f == "1": print(f"  flow 1 opted in on the old last screen (purchase from onboarding): {_ratio(P['optIn'], P['n'])}")
        print(f"  flow {f}: list-price money in the first {MONEY_DAYS} days per 100 installs: {money_per_100(P)} (installs {MONEY_DAYS}+ days old only: {P['mature30']}, payers counted: {P['moneyPayers']}; "
              f"{money_rule()}; US list price, not proceeds)")
    if O["newB"]["n"]:
        for name, P in O["newB"]["per"].items():
            if not P["n"]: print(f"  flow 2, {name}: n/a (no installs yet)"); continue
            mix = "  ".join(f"{p}={n}" for p, n in P["mix"].items())
            print(f"  flow 2, {name}: payers within 7 days: {rate_7(P['within7Mature'], P['mature7'])}   (all installs, also the young: {_ratio(P['within7'], P['n'])})   payers ever {P['payers']} ({mix})   reached the feed {_ratio(P['completed'], P['n'])}   {P['dates']}")
        print(f"  new B installs: {O['newB']['n']}. They count in payers, money, Paid events, the walk-through count and day-0 use. "
              "They are left out of \"onboarding paywall\", \"closers\" and \"paywall views\" below.")
    if UNKNOWN_TIERS:
        print("  WARNING: unknown price tier(s) in the data: " + ", ".join(sorted(UNKNOWN_TIERS))
              + " (plan.tier). Their money is NOT counted; add the tier to TIER_PRICE in usage_report.py.")
    print("  limits: " + limits_text(O, scope))
    W = O["paywall"]
    dn, dp = W["results"].get("dismissedNoPlans", 0), W["results"].get("dismissedPending", 0)
    print(f"  onboarding paywall: saw it {W['shown']}   just closed it {_ratio(W['results'].get('dismissed', 0), W['shown'])} (closed with no plans loaded {dn}, closed after Ask to Buy {dp})   "
          f"paid on it {_ratio(W['boughtOnIt'], W['shown'])}   results: " + "  ".join(f"{k}={n}" for k, n in sorted(W['results'].items())))
    rb = "  ".join(f"{s}={n}" for s, n in W["reopenedBy"].items() if s != "settings" and n)
    print(f"  closers: {W['closers']}   opened a paywall again from a rail button {_ratio(W['reopened'], W['closers'])}   by button (installs): {rb or 'none'}   settings (own line) {W['reopenedBy'].get('settings', 0)}   avg days to reopen {avg_of(W['reopenDays'])}")
    print(f"  closers who paid later: {len(W['paidLater'])}   " + ("  ".join(f"[{'+'.join(c['plans'])} day {c['days']} from {','.join(c['from']) or 'n/a'}]" for c in W["paidLater"]) or "none yet"))
    C = collections.Counter()
    for r in S: C.update(r["counts"])
    print("  paywall by source (new keys, all sources; a count is an event, not an install):")
    for fam, label in (("paywall.dismissed.from.", "closed"), ("paywall.quickDismiss.from.", "closed in under 3 s"), ("paywall.leftApp.from.", "left the app"),
                       ("paywall.returnedTo.from.", "came back"), ("paywall.scrolled.from.", "scrolled")):
        rows = {k[len(fam):]: n for k, n in C.items() if k.startswith(fam)}
        if rows: print(f"    {label}: " + "  ".join(f"{s}={n}" for s, n in sorted(rows.items(), key=lambda kv: -kv[1])))
    for fam, label in (("startFrom.", "plan buttons tapped"), ("cancelFrom.", "Apple sheet cancelled"), ("pendingFrom.", "Ask to Buy pending"), ("unverifiedFrom.", "unverified")):
        rows = {k.split("purchase.", 1)[1]: n for k, n in C.items() if k.startswith("purchase.") and f".{fam}" in k}
        if rows: print(f"    {label} (plan.{fam}source): " + "  ".join(f"{s.replace(fam, '')}={n}" for s, n in sorted(rows.items(), key=lambda kv: -kv[1])))
    seconds = {k[len("paywall.seconds."):]: n for k, n in C.items() if k.startswith("paywall.seconds.") and ".from." in k}
    timed = {k[len("paywall.timedClose."):]: n for k, n in C.items() if k.startswith("paywall.timedClose.") and ".from." in k}
    if timed: print("    average seconds by outcome and source (of N timed visits): " + "  ".join(f"{k}={seconds.get(k, 0) / n:.1f} (of {n})" for k, n in sorted(timed.items()) if n))
    for fam, label in (("paywall.deadEnd.", "dead ends"), ("paywall.cardUnavailable.", "plan card unavailable"), ("restore.", "restore by outcome and source"), ("purchaseError.", "purchase errors")):
        rows = {k[len(fam):]: n for k, n in C.items() if k.startswith(fam) and (fam != "restore." or ".from." in k)}
        if rows: print(f"    {label}: " + "  ".join(f"{s}={n}" for s, n in sorted(rows.items(), key=lambda kv: -kv[1])))
    print(f"    paywall opened before plans were ready: {C.get('paywall.cardsNotReady', 0)}")
    K = O["walk"]
    if not K["n"]:
        print("  walk-through: n/a (no installs have seen it yet)")
    else:
        print(f"  walk-through: shown to {K['n']} installs   left before Continue (not counting Skip) {_ratio(K['noContinue'], K['n'])}   media failed (count) {K['mediaFailed']}   avg start {avg_of(K['startMs'], ' ms')}")
        print("  walk-through reached (installs): " + "  ".join(f"{s}={K['reached'][s]}" for s in WT_ORDER))
        print("  walk-through last step reached (installs): " + "  ".join(f"{s}={K['last'].get(s, 0)}" for s in WT_ORDER + ("none",)))
        print("  walk-through left the app at (counts): " + "  ".join(f"{s}={K['leftAt'][s]}" for s in WT_ORDER))
        print("  walk-through taps while it plays (counts): " + "  ".join(f"{s}={K['taps'][s]}" for s in WT_STEPS))
        skipAt = "  ".join(f"{s}={n}" for s, n in K["skipAt"].items() if n)
        print(f"  walk-through Skip: {_ratio(K['skipped'], K['n'])} of the installs that saw it   at: " + (skipAt or "n/a")
              + f"   avg seconds in: {avg_of(K['skipSeconds'], ' s')}   (onboarding.walkthrough.skipSeconds)")
        print(f"  walk-through share link (Share with a friend): shown to {K['linkShown']} installs   tapped by {_ratio(K['linkTap'], K['linkShown'])}")
        shares = {t: n for t, n in K["share"].items() if n}
        print(f"  walk-through real share sheet: opened {K['shareOpened']}   went to: " + ("  ".join(f"{t}={n}" for t, n in sorted(shares.items(), key=lambda kv: -kv[1])) if shares else "n/a"))
        ct = K["continueTimed"]
        print(f"  walk-through real length: avg {avg_of(K['secondsToEnd'], ' s')}, planned {WT_PLANNED_SECONDS} s to the share sheet   wait before Continue tap: " + (f"avg {K['continueSeconds'] / ct:.1f} s (of {ct} timed)" if ct else "n/a"))
        R = K["reduceMotion"]
        print(f"  walk-through with Reduce Motion on: {R['n']} installs   left before Continue {_ratio(R['noContinue'], R['n'])}   avg length {avg_of(R['secondsToEnd'], ' s')}")
    vf = O["walk"]["videosFound"]
    print("  walk-through videos found per phone: " + ("  ".join(f"{k}={vf.get(k, 0)}" for k in ("0", "1", "2", "3plus")) if vf else "n/a"))
    cms = sorted(O["walk"]["countMs"])
    print(f"  walk-through video count: timed out (5 s limit) on {O['walk']['countTimedOut']} installs   answered in median " + (f"{cms[len(cms)//2]} ms, max {cms[-1]} ms (of {len(cms)})" if cms else "n/a"))
    c = O["cost"]
    print(f"  paywall views, flow 2: reached the onboarding paywall {_ratio(c['reached'], c['past'])}   with the walk-through {_ratio(c['withWalkReached'], c['withWalk'])}   walk-through auto-skipped (fewer than 3 videos) {_ratio(c['skipWalkReached'], c['skipWalk'])}   flow 1 reference (last old screen shown, or skipped as unlocked) {_ratio(c['f1reached'], c['f1past'])}")
    T = O["teach"]
    for g, row in T.items():
        if not row["n"]: continue
        print(f"  day-0 use, {g} ({row['n']} installs with a day-0 session): " + "  ".join(f"{lab}={_ratio(row[lab], row['n'])}" for lab in O["teachLabels"]))
    Y = O["pay"]
    print(f"  clean payers (firstPaid) in installs: " + "  ".join(f"{p}={n}" for p, n in Y["firstPaidInstalls"].items())
          + "   purchase success in installs (a monthly success includes trial starts): " + "  ".join(f"{p}={n}" for p, n in Y["successInstalls"].items()) + f"   trial started, not charged: {Y['trialOnlyInstalls']}" + f"   paid before the update (seeded) {Y['seeded']}")
    print("  clean payers by plan and price tier (installs): " + ("  ".join(f"{k}={n}" for k, n in sorted(Y["firstPaidTiers"].items())) or "none yet"))
    print("  unlocks that reached the app through Apple, by owner (counts): " + "  ".join(f"{o}={n}" for o, n in Y["elsewhere"].items()))
    print(f"  Paid ad event (counts): handed to Meta {Y['metaPaid']}   accepted {Y['accepted']}   not first payment {Y['notFirst']}   missed: " + "  ".join(f"{o}={n}" for o, n in Y["missed"].items()))
    nets = {n: C.get(f"ads.sent.{n}.paid", 0) for n in AD_NETWORKS}
    print("  Paid and Complete Tutorial handed to each network (counts): " + "  ".join(f"{n} paid={v} tutorial={C.get(f'ads.sent.{n}.tutorialCompleted', 0)}" for n, v in nets.items()))
    print()

# ---------------------------------------------------------------------------
# First paywall funnel: what each NEW install on the 1.3+ onboarding did at the
# paywall that ends the onboarding (source `onboardingEnd`). Per INSTALL, over
# all its sessions. The daily routine reads the "First paywall funnel" section.
#
# New install: flow_of(rs) == "2" (the `onboardingFlowVersion` fact, set by the
# build that shipped as version 1.3, and the install began on that build), or no
# flow fact but a key only the new flow writes (paywall.shown.onboardingEnd,
# onboardingPaywallResult, onboarding.screen.subscribe.continue,
# onboarding.screen.walkthrough.*). The `app` text is not used. Installs whose
# first session says entitlementAtOpen legacy (or fork/debug) are left out and
# counted. Every other install lands in exactly ONE row (first match wins):
#   4  paid_first    firstPaid.<p>.from.onboardingEnd (a real payment only; a free trial start is not one)
#   trial_started    result purchased or purchase.<p>.from.onboardingEnd, but no firstPaid.<p>.from.onboardingEnd
#      (the doc has no trial key for this paywall, so a purchase with no first payment is a trial start)
#   restored / unlockedElsewhere / deadEndNoPlans / deadEndPending: the onboardingPaywallResult says so
#      (dismissedNoPlans, dismissedPending are closes at a dead end, not a real "X")
#   no paywall.shown.onboardingEnd:
#      autoSkipped (result autoSkipped, onboarding.autoSkip.subscribe, onboarding.screen.subscribe.unlocked)
#      else 1 dropped_before: started onboarding (any onboarding.screen.*.shown, gateScreen.welcome.shown,
#             onboarding.shown), split by the last screen shown; else unknown (never started)
#   paywall shown:
#      result autoSkipped (a later relaunch found the app unlocked): autoSkipped row
#      dismissed (result dismissed, or paywall.dismissed.from.onboardingEnd > 0):
#         5 paid_later if a first payment exists (firstPaid.<p> or daysToFirst.paid), else 3 hit_x
#      2 closed_at_paywall: result missing or lost, no dismiss, no payment, no feed after it
#         (no onboarding.completed, no onboarding.feedRevealed.*)
#      else unknown.
# What `lost` means (Entitlements.swift, closeOutcome): the paywall went away with the person still
# locked and no close-button tap, because photo access was lost under the cover. The onboarding then
# does not finish (the stage stays `subscribe`). A quit does NOT write a result (the process is gone, so
# the close hook never runs): the install keeps no result, or a stale one from an earlier visit. On the
# next launch the stage is still `subscribe`, so the "Keep the best" screen shows again and Continue
# raises the paywall again: a second paywall.shown.onboardingEnd and a second
# onboarding.screen.subscribe.shown. So a person who quits on the paywall has `shown` >= 1, no dismiss,
# no purchase, no feed.
# Time windows use the install's first session, in Los Angeles time.
# ---------------------------------------------------------------------------
ONB_SCREENS = ("welcome", "whatItDoes", "howItWorks", "allowAccess", "walkthrough", "notifications", "subscribe")
FUNNEL_ROWS = (
    ("dropped_before", "1. Dropped off before the paywall"),
    ("closed_at_paywall", "2. Closed the app at the paywall"),
    ("hit_x", "3. Hit X, got to the feed, has not paid"),
    ("paid_first", "4. Paid on the onboarding paywall"),
    ("paid_later", "5. Paid later, after hitting X"),
    ("trial_started", "Trial started, not paid yet"),
    ("autoSkipped", "Already unlocked (autoSkipped)"),
    ("restored", "Restored"),
    ("unlockedElsewhere", "Unlocked elsewhere"),
    ("deadEndNoPlans", "Dead end close: no plans (dismissedNoPlans)"),
    ("deadEndPending", "Dead end close: Ask to Buy (dismissedPending)"),
    ("unknown", "Unknown (fits no row)"),
)
_NEW_FLOW_KEYS = ("paywall.shown.onboardingEnd", "onboarding.screen.subscribe.continue")

def _la_date(iso):
    """Pure. The Los Angeles calendar date (datetime.date) of an ISO UTC timestamp, or None."""
    try:
        from zoneinfo import ZoneInfo
        t = datetime.datetime.fromisoformat(iso.replace("Z", "+00:00"))
        return t.astimezone(ZoneInfo("America/Los_Angeles")).date()
    except (ValueError, AttributeError, KeyError, ImportError):
        return None

def la_today():
    """The current Los Angeles calendar date."""
    try:
        from zoneinfo import ZoneInfo
        return datetime.datetime.now(ZoneInfo("America/Los_Angeles")).date()
    except Exception:
        return datetime.date.today()

def funnel_asof(month, today=None):
    """Pure. (asof, closed) for first_paywall_funnel. For the current month asof is today. For a
    closed past month asof is the day after the month end, so "yesterday" is the last day of the
    month; `closed` then makes the month-to-date window that month, not the next one."""
    today = today or la_today()
    y, m = int(month[:4]), int(month[5:7])
    end = datetime.date(y + (m == 12), m % 12 + 1, 1) - datetime.timedelta(days=1)
    return (today, False) if today <= end else (end + datetime.timedelta(days=1), True)

def _is_excluded(rs):
    """Pure. True when ANY session of the install says entitlementAtOpen or entitlement is legacy,
    fork or debug (an early buyer or a developer build). Each field is read on its own: "unknown"
    is a real value and must not hide the other field."""
    return any(r["facts"].get(k) in ("legacy", "fork", "debug") for r in rs for k in ("entitlementAtOpen", "entitlement"))

def is_new_flow_install(rs):
    """Pure. True for a new install on the 1.3+ onboarding (see the block comment above)."""
    f = flow_of(rs)
    if f == "2": return True
    if f is not None: return False
    return (any(has_in(rs, k) for k in _NEW_FLOW_KEYS) or install_fact(rs, "onboardingPaywallResult") is not None
            or any(k.startswith("onboarding.screen.walkthrough.") and v > 0 for r in rs for k, v in r["counts"].items()))

def funnel_bucket(rs):
    """Pure. (row key, detail) for one install's sessions `rs`. detail = the last onboarding screen for
    dropped_before, else None."""
    res = install_fact(rs, "onboardingPaywallResult")
    shown = has_in(rs, "paywall.shown.onboardingEnd")
    if any(has_in(rs, f"firstPaid.{p}.from.onboardingEnd") for p in PLAN_NAMES): return "paid_first", None
    if res == "purchased" or any(has_in(rs, f"purchase.{p}.from.onboardingEnd") for p in PLAN_NAMES): return "trial_started", None
    for value, row in (("restored", "restored"), ("unlockedElsewhere", "unlockedElsewhere"),
                       ("dismissedNoPlans", "deadEndNoPlans"), ("dismissedPending", "deadEndPending")):
        if res == value: return row, None
    auto = res == "autoSkipped" or has_in(rs, "onboarding.autoSkip.subscribe") or has_in(rs, "onboarding.screen.subscribe.unlocked")
    if not shown:
        if auto: return "autoSkipped", None
        started = (any(has_in(rs, f"onboarding.screen.{s}.shown") for s in ONB_SCREENS)
                   or has_in(rs, "gateScreen.welcome.shown") or has_in(rs, "onboarding.shown"))
        if not started: return "unknown", None
        last = None
        for s in ONB_SCREENS:
            if has_in(rs, f"onboarding.screen.{s}.shown"): last = s
        return "dropped_before", last or "none"
    if res == "autoSkipped": return "autoSkipped", None
    paid_any = any(has_in(rs, f"firstPaid.{p}") for p in PLAN_NAMES) or install_fact_int(rs, "daysToFirst.paid") is not None
    dismissed = res == "dismissed" or has_in(rs, "paywall.dismissed.from.onboardingEnd")
    if dismissed: return ("paid_later" if paid_any else "hit_x"), None
    reached_feed = has_in(rs, "onboarding.completed") or any(k.startswith("onboarding.feedRevealed.") and v > 0 for r in rs for k, v in r["counts"].items())
    if res in (None, "lost") and not paid_any and not reached_feed: return "closed_at_paywall", None
    return "unknown", None

def funnel_windows(asof, closed=False):
    """Pure. The day ranges of the funnel tables, from the Los Angeles "today" (see funnel_asof)."""
    return {"yesterday": (asof - datetime.timedelta(days=1),) * 2,
            "last 7 days": (asof - datetime.timedelta(days=7), asof - datetime.timedelta(days=1)),
            "month to date": ((asof - datetime.timedelta(days=1)).replace(day=1), asof - datetime.timedelta(days=1)) if closed
                             else (asof.replace(day=1), asof)}

def first_paywall_funnel(S, asof=None, closed=False):
    """Pure. The first paywall funnel from the session list S (after onboarding_scope). `asof` = the
    Los Angeles "today" (datetime.date; see funnel_asof). Returns {"windows": {name: W}, "excludedLegacy": n} with, per
    window, W = {"n", "rows": {key: n}, "drop": {screen: n}, "paidLater": [{"from", "days"}],
    "seconds": {outcome: (avg, timed)}, "closedLeftApp": n, "sum": total of rows}."""
    asof = asof or la_today()
    by = collections.defaultdict(list)
    for r in S: by[r["install"]].append(r)
    wins = funnel_windows(asof, closed)
    out = {"newB": 0, "mixedB": 0, "ranges": wins, "windows": {k: {"n": 0, "paidFirstRelaunch": 0, "rows": {r[0]: 0 for r in FUNNEL_ROWS}, "drop": collections.Counter(), "paidLater": [],
                           "seconds": {}, "closedLeftApp": 0, "sum": 0} for k in wins}, "excludedLegacy": 0}
    secs = {k: collections.Counter() for k in wins}
    timed = {k: collections.Counter() for k in wins}
    for rs in by.values():
        if not is_new_flow_install(rs): continue
        first = _by_start(rs)[0]
        if _is_excluded(rs):
            out["excludedLegacy"] += 1
            continue
        if is_new_b(rs):   # its first price is not at the end of the start: see the new B step table
            out["mixedB" if is_mixed_b(rs) else "newB"] += 1
            continue
        d = _la_date(first.get("startedAt") or "")
        if d is None: continue
        row, detail = funnel_bucket(rs)
        for name, (lo, hi) in wins.items():
            if not (lo <= d <= hi): continue
            W = out["windows"][name]
            W["n"] += 1   # the independent count: every in-window new install not left out
            W["rows"][row] = W["rows"].get(row, 0) + 1
            if row == "paid_first" and count_in(rs, "paywall.shown.onboardingEnd") > 1: W["paidFirstRelaunch"] += 1
            if row == "dropped_before": W["drop"][detail] += 1
            if row == "closed_at_paywall" and has_in(rs, "paywall.leftApp.from.onboardingEnd"): W["closedLeftApp"] += 1
            if row == "paid_later":
                src = sorted({k.split(".from.", 1)[1] for r in rs for k, v in r["counts"].items()
                              if k.startswith("firstPaid.") and ".from." in k and v > 0})
                W["paidLater"].append({"from": src or ["unknown"], "days": install_fact_int(rs, "daysToFirst.paid")})
            for r in rs:
                for k, v in r["counts"].items():
                    if k.startswith("paywall.seconds.") and k.endswith(".from.onboardingEnd"):
                        secs[name][k[len("paywall.seconds."):-len(".from.onboardingEnd")]] += v
                    elif k.startswith("paywall.timedClose.") and k.endswith(".from.onboardingEnd"):
                        timed[name][k[len("paywall.timedClose."):-len(".from.onboardingEnd")]] += v
    for name in wins:
        W = out["windows"][name]
        W["sum"] = sum(W["rows"].get(k, 0) for k, _ in FUNNEL_ROWS)   # a row key outside FUNNEL_ROWS makes this differ from n
        W["seconds"] = {o: (secs[name][o] / n, n) for o, n in sorted(timed[name].items()) if n}
    return out

def funnel_lines(F):
    """Pure. The text lines of the "First paywall funnel" section, from first_paywall_funnel().
    Raises ValueError when the rows of a window do not sum to its total."""
    lines = ["First paywall funnel (new installs on 1.3+, onboardingEnd paywall, Los Angeles days)",
             f"  installs left out: {F['excludedLegacy']} (any session entitlement legacy/fork/debug)"]
    if F["newB"]: lines.append(f"  new B installs, in the table of new B: {F['newB']}")
    if F["mixedB"]: lines.append(f"  mixed installs (new B that began below 1.3.15), in neither table: {F['mixedB']}")
    for name, W in F["windows"].items():
        n = W["n"]
        lo, hi = F["ranges"][name]
        lines.append(f"  {name} ({lo.isoformat() if lo == hi else lo.isoformat() + '..' + hi.isoformat()}): {n} new installs")
        if not n: continue
        for key, label in FUNNEL_ROWS:
            c = W["rows"][key]
            extra = ""
            if key == "dropped_before" and c: extra = "   last screen: " + "  ".join(f"{s}={W['drop'].get(s, 0)}" for s in ONB_SCREENS + ("none",))
            if key == "paid_first" and c: extra = f"   of which after a relaunch (paywall shown more than once): {W['paidFirstRelaunch']}"
            if key == "closed_at_paywall" and c: extra = f"   left the app on the paywall (leftApp seen): {W['closedLeftApp']}"
            if key == "paid_later" and c:
                bySrc = collections.Counter(s for p in W["paidLater"] for s in p["from"])
                days = [p["days"] for p in W["paidLater"] if p["days"] is not None]
                extra = "   from: " + "  ".join(f"{s}={x}" for s, x in sorted(bySrc.items())) + f"   avg days to pay: {avg(days)}"
            lines.append(f"    {label}: {c} ({pct(c, n)}){extra}")
        ok = W["sum"] == n
        lines.append(f"    check: rows sum to {W['sum']} of {n} installs: {'PASS' if ok else 'FAIL'}")
        if not ok: raise ValueError("first paywall funnel: rows do not sum to the total")
        if W["seconds"]:
            lines.append("    average seconds on the onboarding paywall by outcome: " + "  ".join(f"{o}={a:.1f} (of {t})" for o, (a, t) in W["seconds"].items()))
    return lines

def print_first_paywall_funnel(S, asof=None, closed=False):
    """Prints the "First paywall funnel" section. Exits if the rows do not sum to the total."""
    try:
        print("\n".join(funnel_lines(first_paywall_funnel(S, asof, closed))))
    except ValueError as e:
        sys.exit(str(e))
    print()

def _week_start(d):
    return d - datetime.timedelta(days=d.weekday())

def _numbers_row(label, group):
    """Pure. One text row of the numbers screen tables from a list of install dicts."""
    n = len(group)
    reach = [g for g in group if g["reached"]]
    r = len(reach)
    trial = sum(1 for g in reach if g["trial"])
    trial_ns = sum(1 for g in reach if g["trial_not_sheet"])
    buyers = sum(1 for g in reach if g["monthly"] or g["lifetime"])
    return (f"  {label:<24}installs {n:>3}  reached {r:>3}  paywall views {sum(1 for g in group if g['view']):>3}  "
            f"trials {trial:>3} ({pct(trial, r)})  trials not from the sheet {trial_ns:>3} ({pct(trial_ns, r)})  monthly paid {sum(1 for g in reach if g['monthly']):>3}  "
            f"lifetime {sum(1 for g in reach if g['lifetime']):>3}  buyers {buyers:>3} ({pct(buyers, r)})  "
            f"monthly sheet cancelled {sum(1 for g in group if g.get('cancelled')):>3}")

def message_sheet_lines(installs, C):
    """Pure. The "Message-me sheet" lines (spec 13.7), AFTER installs only. `installs` are the dicts of
    numbers_screen_lines(); `C` the summed counts of the AFTER installs."""
    A = [g for g in installs if g["after"]]
    B = [g for g in installs if not g["after"]]
    shown = C.get("paywall.messageSheet.shown", 0)
    fromsheet = C.get("purchase.monthly.trialStart.fromMessageSheet", 0)
    saw = [g for g in A if g["sheet"]]
    def later(G):
        c = [g for g in G if g["cancelled"]]
        got = sum(1 for g in c if g["trial"] or g["monthly"] or g["lifetime"])
        return f"{got}/{len(c)} ({pct(got, len(c))})"
    return [
        "  Message-me sheet (AFTER only; shown once per install after a cancelled monthly trial sheet)",
        f"    shown={shown}  message={C.get('paywall.messageSheet.message', 0)}  trial={C.get('paywall.messageSheet.trial', 0)}  "
        f"closed={C.get('paywall.messageSheet.closed', 0)}   by source: "
        + ("  ".join(f"{k.rsplit('.', 1)[1]}={v}" for k, v in sorted(C.items()) if k.startswith("paywall.messageSheet.shown.from.")) or "none"),
        f"    trial starts from the sheet={fromsheet} ({pct(fromsheet, shown)} of shown)  "
        f"Apple's sheet cancelled again from the sheet={C.get('purchase.monthly.cancelled.fromMessageSheet', 0)}",
        f"    installs that saw the sheet={len(saw)}  later with firstPaid.monthly={sum(1 for g in saw if g['paid_monthly'])}  "
        f"later with purchase.lifetime.success={sum(1 for g in saw if g['lifetime_success'])} (lifetime after an email is the other-options path)",
        f"    installs that cancelled Apple's monthly sheet and later started a trial or bought: BEFORE (no sheet) {later(B)}  AFTER (sheet) {later(A)}",
    ]

def _sheet_fields(rs):
    """Pure. The fields of one install that message_sheet_lines() reads."""
    return {"trial": has_in(rs, "purchase.monthly.trialStart") or has_in(rs, "paywall.hard.trialStarted"),
            "monthly": monthly_paid_install(rs),
            "lifetime": has_in(rs, "purchase.lifetime.success") or has_in(rs, "firstPaid.lifetime"),
            "cancelled": has_in(rs, "purchase.monthly.cancelled"),
            "sheet": install_fact(rs, "paywall.messageSheet") == "1" or has_in(rs, "paywall.messageSheet.shown"),
            "paid_monthly": has_in(rs, "firstPaid.monthly"),
            "lifetime_success": has_in(rs, "purchase.lifetime.success")}

def numbers_screen_lines(sessions, by="week"):
    """Pure. The "numbers screen" block (spec 7.5) from a session list, as a list of lines. Installs are grouped
    by `install`; installs with any legacy/fork/debug session are left out (as the funnel); the era is the `app` version of
    the install's first session (before 1.3.12 = BEFORE, else AFTER); rows are by install week (`by` "week") or day.
    The caller picks the channel (--channel appStore). Empty when no install in the list is on 1.3.12 or later."""
    groups = collections.defaultdict(list)
    for r in sessions: groups[r["install"]].append(r)
    installs, left_out, no_day, new_b = [], 0, 0, 0
    for rs in groups.values():
        if _is_excluded(rs): left_out += 1; continue
        if is_new_b(rs): new_b += 1; continue
        # Met the savings path only: never the numbers screen. An update from 1.3.12 to 1.3.14 keeps `savings.outcome`.
        if install_fact(rs, "savingsPath.outcome") is not None and install_fact(rs, "savings.outcome") is None: continue
        v = app_version(_by_start(rs)[0])
        d = install_day(rs)
        if v is None or d is None: no_day += 1; continue
        after = v >= NUMBERS_SCREEN_ERA
        view = has_in(rs, "paywall.shown.onboardingEnd") or has_in(rs, "paywall.shown.hardReplay")
        installs.append({**_sheet_fields(rs), "rs": rs, "after": after, "when": d if by == "day" else _week_start(d), "view": view,
                         "reached": has_in(rs, "savings.paywallDue") if after else view,
                         "outcome": install_fact(rs, "savings.outcome") if after else None,
                         # A trial start that is not one the message sheet started: the numbers screen's own effect.
                         "trial_not_sheet": (has_in(rs, "purchase.monthly.trialStart") or has_in(rs, "paywall.hard.trialStarted"))
                                            and not has_in(rs, "purchase.monthly.trialStart.fromMessageSheet")})
    A = [g for g in installs if g["after"]]
    note = f"  new B installs left out of these tables: {new_b} (their numbers are under \"A next to new B\")"
    if not A: return [f"Numbers screen (1.3.12): no before / after table.{note[1:]}", ""] if new_b else []
    lines = [f"Numbers screen (1.3.12): before / after by install version ({'install day' if by == 'day' else 'install week, Monday'})",
             f"  installs left out: {left_out} (legacy/fork/debug)" + (f"   without version or install day: {no_day}" if no_day else "")]
    if new_b: lines.append(note)
    lines.append("  Table 1: BEFORE (version below 1.3.12) and AFTER (1.3.12 and later). reached = reached the paywall point; rates are per reached install")
    for era, label in ((False, "BEFORE"), (True, "AFTER")):
        E = [g for g in installs if g["after"] == era]
        if not E: continue
        for when in sorted({g["when"] for g in E}):
            W = [g for g in E if g["when"] == when]
            row = _numbers_row(f"{label} {when.isoformat()}", W)
            if era:
                saw = sum(1 for g in W if g["outcome"] == "shown")
                skips = "  ".join(f"{k}={sum(1 for g in W if g['outcome'] == 'skip.' + k)}" for k in SAVINGS_SKIPS)
                row += f"  | saw the screen {saw}  skipped: {skips}"
            lines.append(row)
        lines.append(_numbers_row(f"{label} total", E))
    lines.append("  Table 2: inside AFTER, installs that reached the paywall point, by screen outcome")
    reached = [g for g in A if g["reached"]]
    known = ["shown"] + ["skip." + k for k in SAVINGS_SKIPS]
    for o in known:
        G = [g for g in reached if g["outcome"] == o]
        lines.append(_numbers_row(o, G))
    other = [g for g in reached if g["outcome"] not in known]
    if other: lines.append(_numbers_row("no outcome fact", other))
    shown = [g for g in reached if g["outcome"] == "shown"]
    # Cross-check, from the summed counts and the facts of the AFTER installs
    C = collections.Counter()
    for g in A:
        for r in g["rs"]:
            for k, v in r["counts"].items(): C[k] += v
    def tot(prefix, names, sep="."):
        return "  ".join(f"{n}={C.get(prefix + sep + n, 0)}" for n in names)
    lines.append("  Cross-check (counts summed over AFTER installs)")
    lines.append(f"    savings.paywallDue={C.get('savings.paywallDue', 0)}  screen shown={C.get('onboarding.screen.savings.shown', 0)}  "
                 f"startSaving={C.get('onboarding.screen.savings.startSaving', 0)}  leftApp={C.get('onboarding.screen.savings.leftApp', 0)}  "
                 f"unlocked={C.get('onboarding.screen.savings.unlocked', 0)}  replay: shown={C.get('savings.shown.replay', 0)} startSaving={C.get('savings.startSaving.replay', 0)}")
    lines.append("    skips: " + tot("savings.skip", SAVINGS_SKIPS) + "   not ready because: " + tot("savings.estimate", ("timedOut", "fewSamples")))
    ms = sorted(int(r["facts"]["savings.estimateMs"]) for g in A for r in g["rs"] if str(r["facts"].get("savings.estimateMs", "")).isdigit())
    to = C.get('savings.estimate.timedOut', 0)
    lines.append(f"    estimate median {ms[len(ms)//2]} ms (n={len(ms)}, runs that finished under 4 s only; timed-out runs not in the median: {to})" if ms else f"    estimate median: no data (timed-out runs: {to})")
    lines.append("    years changed to: " + tot("savings.years", SAVINGS_YEARS) + "   years selected at Start saving: " + tot("savings.startSaving.years", SAVINGS_YEARS))
    lines.append(f"    price screen band shown={C.get('paywall.savingsBand.shown', 0)} (from onboardingEnd={C.get('paywall.savingsBand.shown.from.onboardingEnd', 0)}  "
                 f"hardReplay={C.get('paywall.savingsBand.shown.from.hardReplay', 0)})  dropped on a short screen={C.get('paywall.savingsBand.droppedCompact', 0)}")
    lines.append(f"    after the band (trial starts include trials from the message sheet): trial starts={C.get('purchase.monthly.trialStart.afterSavings', 0)}  lifetime purchases={C.get('purchase.lifetime.success.afterSavings', 0)}")
    prices = collections.Counter(install_fact(g["rs"], "savings.prices") or "none" for g in shown)
    lines.append("    price table of the people who saw the screen: " + ("  ".join(f"{k}={pct(v, len(shown))}" for k, v in prices.most_common()) or "no data"))
    tiers = collections.Counter(install_fact(g["rs"], "savings.tier") or "none" for g in shown)
    lines.append("    iCloud tier guessed: " + ("  ".join(f"{k}={v}" for k, v in tiers.most_common()) or "no data"))
    gb = sorted(install_fact_int(g["rs"], "savings.libraryGB") for g in shown if install_fact_int(g["rs"], "savings.libraryGB") is not None)
    dl = sorted(install_fact_int(g["rs"], "savings.deleteGB") for g in shown if install_fact_int(g["rs"], "savings.deleteGB") is not None)
    if gb: lines.append(f"    shown library GB median {gb[len(gb)//2]}" + (f"   delete GB median {dl[len(dl)//2]}" if dl else ""))
    lines.extend(message_sheet_lines(installs, C))
    lines.append("  Before/after is not a test: ads, prices, the store listing and the season change in the same weeks. "
                 "Skipped people have different libraries; compare 'shown' with 'before', not with 'skipped'.")
    lines.append("")
    return lines

# The first app version that writes `install.kind`. The version number of the build that ships it is not decided
# yet: change this ONE constant when it is. An install with no session from this version or later is "older version".
INSTALL_KIND_FROM_APP = (1, 3, 15)

def before_pull(rs, start):
    """Pure. True when the install's first day is before `start` ("YYYY-MM-DD", the first day of the pull),
    so its first sessions are missing. False when `start` or the install day is unknown."""
    d = install_day(rs)
    return bool(start and d is not None and d.isoformat() < start)

def install_kind_counts(sessions, start=None):
    """Pure. {"new", "back", "notKnown", "olderVersion"}: App Store installs whose first day is inside the pull
    (`start`, see before_pull). Early buyers (legacy, fork or debug entitlement), test installs and simulator
    installs are left out. `olderVersion` = no session of the install comes from a build that writes the fact
    (INSTALL_KIND_FROM_APP) and the install has no word. `notKnown` = a session from such a build, but no word."""
    S, _ = onboarding_scope(sessions, "appStore")
    by = collections.defaultdict(list)
    for r in S: by[r["install"]].append(r)
    c = {"new": 0, "back": 0, "notKnown": 0, "olderVersion": 0}
    for rs in by.values():
        if _is_excluded(rs) or any(device_name(r.get("device")) == "Simulator" for r in rs): continue
        if before_pull(rs, start): continue
        v = install_fact(rs, "install.kind")
        if v in ("new", "back"): c[v] += 1
        elif any((app_version(r) or (0, 0, 0)) >= INSTALL_KIND_FROM_APP for r in rs): c["notKnown"] += 1
        else: c["olderVersion"] += 1
    return c

def install_kind_lines(sessions, start=None):
    """Pure. One line: App Store installs per `install.kind` (new / back / not known / older version), for installs
    whose first day is inside the pull. Early buyers are left out. See install_kind_counts."""
    c = install_kind_counts(sessions, start)
    return ["", f"Installs per install.kind (App Store, first day inside the pull, early buyers left out): "
                f"new {c['new']}  back {c['back']}  not known {c['notKnown']}  older version {c['olderVersion']}"]

# ---------------------------------------------------------------------------
# Start test: path A next to path B (ANALYTICS_DOC.md, "Compare the start paths A and B").
# Definitions are the ones the report already uses: channel and tester rule = onboarding_scope("appStore");
# legacy/fork/debug = _is_excluded; trial = `purchase.monthly.trialStart` or `paywall.hard.trialStarted`
# (numbers_screen_lines); monthly payer = monthly_paid_install; lifetime = `purchase.lifetime.success`
# or `firstPaid.lifetime`; 7 days = _within_7 on `daysToFirst.purchase`; complete = install_age >= 7.
# ---------------------------------------------------------------------------
START_MIN_COMPLETE = 100   # fewer complete installs than this on a path: never a winner
_START_BUY_KEYS = ("purchase.monthly.trialStart", "paywall.hard.trialStarted", "purchase.monthly.success",
                   "firstPaid.monthly", "purchase.lifetime.success", "firstPaid.lifetime")

# "Where people stopped": (step, label, only path B). In the order of the path; an install counts in the LAST step
# it reached, so each install is in exactly one row. The tools are the tips that show together.
START_TOOLS = ("keep", "share", "shrink", "delete")
# From 1.3.15 there is no Keep tip (NEW_B_FROM_APP): "all tools" is then these three. `start.tip.keep` still
# counts a use of Keep.
START_TOOLS_WITHOUT_KEEP = ("share", "shrink", "delete")
START_STOPS = (
    ("early", "stopped before answering Allow access", False),
    ("denied", "denied access to Photos", False),
    ("allowed", "allowed Photos, stopped next (A: tutorial)", False),
    ("notifications", "stopped at notifications", False),
    ("keepBest", 'stopped at "Keep the best"', False),
    ("numbers", "stopped at the numbers screen / path", False),
    ("price", "stopped at the first price", False),
    ("noPrice", "in the feed, never saw the first price", False),
    ("closed", "closed the price, no swipe", True),
    ("swiped", "swiped, used no tool", True),
    ("someTools", "used 1 to 3 of the tools", True),
    ("allTools", "used all tools", True),
    ("filter", "used the filter", True),
    ("bin", "opened the bin, did not empty it", True),
    ("cleared", 'emptied the bin, no price after it', True),
    ("priceAfterBin", "saw the price after the bin", True),
    ("bought", "STARTED A TRIAL OR BOUGHT", False),
)

def start_stop(rs, bought=False):
    """Pure. The START_STOPS step of one install, from the counters and facts of all its sessions. No step needs
    the `onboarding.trail` fact: each one has its own counter."""
    def has(*keys): return any(has_in(rs, k) for k in keys)
    def screen(name): return has(f"onboarding.screen.{name}.shown")
    def tip(t): return has(f"start.tip.{t}")
    price = has("paywall.shown.onboardingEnd")
    emptied = has("bin.emptiedCount", "start.tip.emptyBin", "start.cleared.shown")
    tools = sum(1 for t in START_TOOLS if tip(t))
    no_keep_tip = any((app_version(r) or (0, 0, 0)) >= NEW_B_FROM_APP for r in rs)
    all_tools = all(tip(t) for t in (START_TOOLS_WITHOUT_KEEP if no_keep_tip else START_TOOLS))
    if bought: return "bought"
    if install_fact(rs, "start.path") == "B":
        if emptied: return "priceAfterBin" if has("paywall.shown.hardGate") else "cleared"
        if tip("bin"): return "bin"
        if tip("filter"): return "filter"
        if tools: return "allTools" if all_tools else "someTools"
        if tip("swipe"): return "swiped"
        if install_fact(rs, "onboardingPaywallResult") == "dismissed" or has("paywall.dismissed.from.onboardingEnd"): return "closed"
    if price: return "price"
    if has("onboarding.completed"): return "noPrice"
    if (any(screen(s) for s in ("savings",) + SAVINGS_PATH_SCREENS)
            or "shown" in (install_fact(rs, "savings.outcome"), install_fact(rs, "savingsPath.outcome"))): return "numbers"
    if screen("subscribe"): return "keepBest"
    if screen("notifications"): return "notifications"
    if (screen("walkthrough") or has("onboarding.shown", "photoPermission.full", "photoPermission.limited")
            or any(r.get("photoPermissionAtStart") in ("full", "limited") for r in rs)): return "allowed"
    if has("photoPermission.denied", "photoPermission.restricted"): return "denied"
    return "early"

# "Where they started a trial or bought": (price screen = paywall source, label). Every other source, and a sale
# with no source, is "other". Old B's price after Empty Bin is `hardGate`: StartPathStore.holdsHardPrice turns
# false, so Entitlements.gate is hardPaywall; PermissionGateView skips the onboarding restart for B and calls
# Entitlements.enforceHardGate, which sets paywallRequest = .hardGate.
START_BUY_ROWS = (
    ("onboardingEnd", "first price (A, old B); price 8 after the bin (new B)"),
    ("eachOpen", "price at each open (old B; new B after price 8)"),
    ("hardGate", "no-close price (old B: after the bin; new B: after 48 h)"),
    ("hardReplay", "price after a restart"),
    ("settings", "Settings"),
    ("other", "other or unknown"),
)
# The extra row of the new B table: the price with the X was still up when its X went away.
TURNED_BUY_ROW = ("turned", "price that was still up when its X went away")
_BUY_WIDTH = max(len(label) for _, label in START_BUY_ROWS) + 1

def start_buys(rs, trial, paid, lifetime, turned=False):
    """Pure. (sold, unsure) of one install. `sold` = {(price screen, "trial" | "monthly" | "lifetime")}. `unsure` =
    price screens of a monthly sale that can be a trial or a payment. `trial`, `paid`, `lifetime`: the install's
    yes/no from start_install, so that a buyer with no usable source key lands in "other".

    `purchase.monthly.from.<source>` counts a trial start too (Usage.purchase bumps it for every success), and no
    key splits a trial by source. The split comes from the same session: with no `purchase.monthly.trialStart`
    there, each monthly sale was paid; with as many trial starts as monthly successes, each was a trial; else
    it is not known.

    `turned` (new B): an `eachOpen` or `onboardingEnd` sale in a session with `start.afterBin.over` and no
    `paywall.shown.hardGate` goes to the row TURNED_BUY_ROW: the price lost its X while it was up."""
    named = {k for k, _ in START_BUY_ROWS} - {"other"}
    sold, unsure = set(), set()
    for r in rs:
        c = r["counts"]
        lost_x = turned and c.get("start.afterBin.over", 0) > 0 and not c.get("paywall.shown.hardGate", 0)
        for plan in PLAN_NAMES:
            prefix = f"purchase.{plan}.from."
            sources = {k[len(prefix):]: n for k, n in c.items() if k.startswith(prefix) and n > 0}
            total = c.get(f"purchase.{plan}.success", 0)
            rows = {"turned" if lost_x and src in ("eachOpen", "onboardingEnd") else src if src in named else "other" for src in sources}
            if total > sum(sources.values()): rows.add("other")
            if plan == "lifetime": kind = "lifetime"
            else:
                trials = c.get("purchase.monthly.trialStart", 0)
                kind = "monthly" if not trials else "trial" if trials >= total else None
            for where in rows:
                if kind: sold.add((where, kind))
                else: unsure.add(where)
    kinds = {k for _, k in sold}
    if lifetime and "lifetime" not in kinds: sold.add(("other", "lifetime"))
    if trial and "trial" not in kinds and not unsure: sold.add(("other", "trial"))
    if paid and "monthly" not in kinds and not unsure: sold.add(("other", "monthly"))
    return sold, unsure

def savings_outcome(rs):
    """Pure. What one install met when the price was due: the savings path's answer (1.3.15), else the numbers
    screen's (1.3.12 to 1.3.14). That is after "Keep the best"; on new B after Notifications."""
    return install_fact(rs, "savingsPath.outcome") or install_fact(rs, "savings.outcome")

def start_install(rs, asof):
    """Pure. The yes/no facts of one install for the start test table."""
    trial = has_in(rs, "purchase.monthly.trialStart") or has_in(rs, "paywall.hard.trialStarted")
    paid = monthly_paid_install(rs)
    lifetime = has_in(rs, "purchase.lifetime.success") or has_in(rs, "firstPaid.lifetime")
    bought = trial or paid or lifetime
    day = install_fact_int(rs, "daysToFirst.purchase")   # a trial start writes it too
    if day is None:   # the fact is missing: the first pulled session that holds a buy key
        day = min((valid_dsi(r) for r in rs if valid_dsi(r) is not None and any(r["counts"].get(k, 0) > 0 for k in _START_BUY_KEYS)),
                  default=None)
    age = install_age(rs, asof)
    outcome = savings_outcome(rs)
    g = {"letter": install_fact(rs, "start.path"), "coin": install_fact(rs, "start.pathSource") == "coin",
         "price": has_in(rs, "paywall.shown.onboardingEnd"),
         # The same "hit X" rule as funnel_bucket.
         "closedX": install_fact(rs, "onboardingPaywallResult") == "dismissed" or has_in(rs, "paywall.dismissed.from.onboardingEnd"),
         "eachOpen": has_in(rs, "paywall.shown.eachOpen"), "emptied": has_in(rs, "bin.emptiedCount"),
         "cleared": has_in(rs, "start.cleared.shown"), "screen": outcome == "shown",
         # The report's "still active 1+ days after install".
         "later": any((valid_dsi(r) or 0) >= 1 for r in rs),
         "trial": trial, "paidNoTrial": paid and not trial, "lifetime": lifetime, "paidAfterTrial": trial and has_in(rs, "firstPaid.monthly"),
         "complete": age is not None and age >= 7, "won7": bought and _within_7(day), "wonEver": bought}
    g["stop"] = start_stop(rs, bought)
    g["sold"], g["unsure"] = start_buys(rs, trial, paid and not trial, lifetime)
    g["soldNew"], g["unsureNew"] = start_buys(rs, trial, paid and not trial, lifetime, turned=True)
    # For new_b_lines(): the sessions, and the rows of its two blocks.
    g["rs"], g["age"], g["buyDay"] = rs, age, day
    g["week"] = ab_flags([r for r in rs if valid_dsi(r) is not None and valid_dsi(r) <= 6])
    g["ever"] = ab_flags(rs)
    paid_day = install_fact_int(rs, "daysToFirst.paid")
    if paid_day is None:
        paid_day = min((valid_dsi(r) for r in rs if valid_dsi(r) is not None and r["counts"].get("firstPaid.monthly", 0) > 0), default=None)
    g["trialThenPaid"] = trial and has_in(rs, "firstPaid.monthly")
    g["trialThenPaidBy13"] = g["trialThenPaid"] and paid_day is not None and 0 <= paid_day <= 13
    first = _by_start(rs)[0]
    g["version"] = ".".join(str(n) for n in app_version(first)) if app_version(first) else "?"
    g["laDay"] = _la_date(first.get("startedAt") or "")
    g["newStep"], g["feedStep"] = new_b_step(rs, bought), _new_b_feed_step(rs)
    g["savingsTrial"] = has_in(rs, "purchase.monthly.trialStart.afterSavings")
    g["savingsLifetime"] = has_in(rs, "purchase.lifetime.success.afterSavings")
    for t in START_TIPS: g["tip." + t] = has_in(rs, "start.tip." + t)
    for k in SAVINGS_PATH_SKIPS: g["skip." + k] = outcome == "skip." + k
    return g

def start_path_counts(sessions, asof=None, start=None):
    """Pure. `sessions` = every pulled session of every channel, tagged by tag_channels. Returns
    {"A": [install dicts], "B": [...], "newB": [...], "mixedB": [...], "oldA": [...], "noLetter": n, "noLetterEarly": n,
    "beforePull": n, "beforePullNew": n}. "B" is old B only: new B (is_new_b) is in "newB", or in "mixedB" when its
    first session is below 1.3.15. "oldA" is_old_a. "beforePull" counts the installs left out of the A against B table,
    "beforePullNew" those left out of the A next to new B table. A letter is only given to a new
    install, so an install with a letter is a new install. "noLetter" = a new install (is_new_flow_install,
    first session on day 0) whose first app version is one on which some install got a letter.
    `start` ("YYYY-MM-DD", the first day of the pull): an install older than it is left out, because
    its first sessions are missing."""
    asof = asof or datetime.date.today()
    S, _ = onboarding_scope(sessions, "appStore")
    by = collections.defaultdict(list)
    for r in S: by[r["install"]].append(r)
    groups = [rs for rs in by.values()
              if not _is_excluded(rs) and not any(device_name(r.get("device")) == "Simulator" for r in rs)]
    versions = {_by_start(rs)[0].get("app") for rs in groups
                if install_fact(rs, "start.path") in ("A", "B") and not is_new_b(rs)}
    out = {"A": [], "B": [], "newB": [], "mixedB": [], "oldA": [], "noLetter": 0, "noLetterEarly": 0,
           "beforePull": 0, "beforePullNew": 0}
    for rs in groups:
        letter = install_fact(rs, "start.path")
        first = _by_start(rs)[0]
        if is_new_b(rs) or _began_as_old_a(rs):
            if before_pull(rs, start): out["beforePullNew"] += 1
            elif is_new_b(rs): out["mixedB" if is_mixed_b(rs) else "newB"].append(start_install(rs, asof))
            elif is_old_a(rs): out["oldA"].append(start_install(rs, asof))
            continue
        new = letter in ("A", "B") or (letter is None and first.get("app") in versions
                                       and valid_dsi(first) == 0 and is_new_flow_install(rs))
        if not new: continue
        if before_pull(rs, start):
            out["beforePull"] += 1
            out["beforePullNew"] += letter in ("A", "B")
        elif letter is None:
            out["noLetter"] += 1
            out["noLetterEarly"] += start_stop(rs) == "early"
        else: out[letter].append(start_install(rs, asof))
    return out

def newcombe_diff(x1, n1, x2, n2, z=1.96):
    """Pure. The 95% interval (low, high) of p2 - p1 for two proportions x1/n1 and x2/n2. Method:
    Newcombe's hybrid score interval (Newcombe 1998, method 10), from the two Wilson intervals, without
    continuity correction. It stays sensible with small counts and with 0. None when n1 or n2 is 0."""
    if not n1 or not n2: return None
    def wilson(x, n):
        p, q = x / n, 1 + z * z / n
        mid = (p + z * z / (2 * n)) / q
        half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / q
        return p, mid - half, mid + half
    p1, l1, u1 = wilson(x1, n1)
    p2, l2, u2 = wilson(x2, n2)
    d = p2 - p1
    return d - math.sqrt((p2 - l2) ** 2 + (u1 - p1) ** 2), d + math.sqrt((u2 - p2) ** 2 + (p1 - l1) ** 2)

def start_verdict(x1, n1, x2, n2, a="A", b="B"):
    """Pure. A (x1 of n1 complete installs) against B (x2 of n2), under the names `a` and `b`. A higher path is named only when both
    paths have START_MIN_COMPLETE complete installs and the 95% interval does not contain 0."""
    ci = newcombe_diff(x1, n1, x2, n2)
    if ci is None or min(n1, n2) < START_MIN_COMPLETE or ci[0] <= 0 <= ci[1]: return "too early to say"
    return f"{b} is higher than {a}" if ci[0] > 0 else f"{a} is higher than {b}"

def start_stop_lines(A, B, no_letter, no_letter_early):
    """Pure. The "Where people stopped" table. A, B = install dicts of start_path_counts."""
    def cell(G, step): n = sum(1 for g in G if g["stop"] == step); return f"{n} ({pct(n, len(G))})"
    lines = ["  Where people stopped (all installs so far; the furthest step of each; each install in one row)",
             f"  {'':<44}{'A':>18}{'B':>18}"]
    for step, label, only_b in START_STOPS:
        # "noPrice" is not a normal step: it shows only when it happened.
        if step == "noPrice" and not any(g["stop"] == step for g in A + B): continue
        lines.append(f"  {label:<44}{'-' if only_b else cell(A, step):>18}{cell(B, step):>18}")
    lines.append(f"  {'all new installs with a letter':<44}{len(A):>18}{len(B):>18}")
    lines.append('  The tools are Keep, Share, Shrink and Delete. Shrink shows only on a video that can be shrunk.')
    lines.append('  From 1.3.15 there is no Keep tip, so "all of the tools" does not wait for Keep there.')
    lines.append("  The letter is given at the first launch, when Apple's number arrives, so people who stop early are mostly in the table.")
    lines.append(f"  New installs with NO letter, not in the table: {no_letter}; of these, stopped before answering Allow access: "
                 f"{no_letter_early}. Both paths are the same up to there.")
    return lines

def start_buy_lines(A, B):
    """Pure. The "Where they started a trial or bought" table. A, B = install dicts of start_path_counts."""
    kinds = ("trial", "monthly", "lifetime")
    def row(label, cells): return f"  {label:<{_BUY_WIDTH}}" + "".join(f"{c:>11}" for c in cells)
    def cell(G, where, kind): n = sum(1 for g in G if (where, kind) in g["sold"]); return f"{n} ({pct(n, len(G))})"
    lines = ["  Where they started a trial or bought (installs, and % of the path's new installs; all installs so far)",
             row("price screen", [f"{p} {k}" for p in ("A", "B") for k in kinds])]
    for where, label in START_BUY_ROWS:
        lines.append(row(label, [cell(G, where, k) for G in (A, B) for k in kinds]))
    lines.append('  "monthly" = paid with no trial. One install can be in two cells.')
    unsure = [(label, sum(1 for g in A if where in g["unsure"]), sum(1 for g in B if where in g["unsure"]))
              for where, label in START_BUY_ROWS]
    lines += [f"  NOT IN THE TABLE, {label}: a monthly sale that the keys cannot call trial or paid: A {a}, B {b}"
              for label, a, b in unsure if a or b]
    def n(G, key): return sum(1 for g in G if g[key])
    lines.append(f"  On the price with the saving band, directly after the numbers screen: trial starts A {n(A, 'savingsTrial')}, "
                 f"B {n(B, 'savingsTrial')}; lifetime A {n(A, 'savingsLifetime')}, B {n(B, 'savingsLifetime')} (no key for paid monthly).")
    return lines

def start_path_lines(sessions, asof=None, start=None):
    """Pure. The "Start test" table as a list of lines. See start_path_counts for the arguments."""
    T = start_path_counts(sessions, asof, start)
    A, B = T["A"], T["B"]
    extra = [f"  new installs of a version with the test but with NO letter (in neither column): {T['noLetter']}"]
    if T["beforePull"]:
        extra.append(f"  left out: {T['beforePull']} install(s) older than the first day of this pull; use an earlier --since")
    title = "Start test: path A against path B (new App Store installs)"
    if not A and not B and (T["newB"] or T["mixedB"]):
        return [title + ": B here is old B (1.3.14); no install is in this table", ""]
    if not A and not B:
        return [title + ": no install has a letter yet" + (f" (no letter: {T['noLetter']})" if T["noLetter"] else "")
                + (f" (older than this pull: {T['beforePull']}; use an earlier --since)" if T["beforePull"] else ""), ""]
    def row(label, a, b): return f"  {label:<44}{a:>18}{b:>18}"
    def cell(G, key): n = sum(1 for g in G if g[key]); return f"{n} ({pct(n, len(G))})"
    def both(label, key): return row(label, cell(A, key), cell(B, key))
    def only_b(label, key): return row(label, "-", cell(B, key))
    lines = [title + ". B here is old B (1.3.14)", row("", "A", "B"),
             row("new installs with a letter", str(len(A)), str(len(B))),
             row("  of these, letter from a coin", str(sum(g["coin"] for g in A)), str(sum(g["coin"] for g in B))),
             both("saw the first price", "price"),
             only_b("closed the first price with the X", "closedX"),
             only_b("saw the price again on opening", "eachOpen")]
    lines += [only_b(f"tip done: {t}", "tip." + t) for t in START_TIPS]
    lines += [both("emptied the bin", "emptied"), only_b('"You cleared" shown', "cleared"),
              both("numbers screen shown", "screen")]
    lines += [both(f"  numbers screen skipped: {k}", "skip." + k) for k in SAVINGS_PATH_SKIPS
              if k in SAVINGS_SKIPS or any(g["skip." + k] for g in A + B)]
    lines += [both("used the app on a later day", "later"), both("started a trial", "trial"),
              both("paid monthly without a trial", "paidNoTrial"), both("bought lifetime", "lifetime"),
              both("paid monthly after a trial", "paidAfterTrial"),
              "  MAIN LINE: installs with a trial or a purchase, per 100 installs"]
    def counts(G, key): return sum(1 for g in G if g[key]), len(G)
    def rate(x, n): return f"{100 * x / n:.1f} ({x}/{n})" if n else "- (0/0)"
    def main_rows(a, b):
        ca, cb = [g for g in a if g["complete"]], [g for g in b if g["complete"]]
        return [row("  first 7 days, complete installs only", rate(*counts(ca, "won7")), rate(*counts(cb, "won7"))),
                row("  all installs so far (NOT COMPLETE YET)", rate(*counts(a, "wonEver")), rate(*counts(b, "wonEver")))], ca, cb
    rows, ca, cb = main_rows(A, B)
    lines += rows
    lines.append("  CHECK: the main line without coin letters")
    lines += main_rows([g for g in A if not g["coin"]], [g for g in B if not g["coin"]])[0]
    lines += extra
    xa, na = counts(ca, "won7")
    xb, nb = counts(cb, "won7")
    ci = newcombe_diff(xa, na, xb, nb)
    lines.append(f"  Complete installs (7 days): A = {na}, B = {nb}. A small number is not proof.")
    if ci:
        lines.append(f"  B minus A, first 7 days: {100 * (xb / nb - xa / na):+.1f} per 100; 95% interval {100 * ci[0]:+.1f} to {100 * ci[1]:+.1f} (Newcombe).")
    else:
        lines.append("  No interval: a path has no complete install.")
    lines.append(f"  Result: {start_verdict(xa, na, xb, nb)}. A result needs {START_MIN_COMPLETE} complete installs on each path and an interval without 0.")
    lines.append("")
    lines += start_stop_lines(A, B, T["noLetter"], T["noLetterEarly"])
    lines.append("")
    lines += start_buy_lines(A, B)
    lines.append("")
    return lines

# ---------------------------------------------------------------------------
# A next to new B (1.3.15). The owner's question: is new B better than A? A = letter A plus the new installs
# of 1.3.4 to 1.3.13 (the same start at the same prices). Old B (1.3.14) is a small third column. Definitions
# are those of the start test above: the groups come from start_path_counts().
# ---------------------------------------------------------------------------
OLD_A_PULL_FROM = "2026-12-19"   # a pull that starts after this day can miss installs of the A group

AB_ROWS = (
    ("photos", "allowed Photos"),
    ("feed", "reached the feed"),
    ("swiped", "swiped"),
    ("tool", "used a tool"),
    ("binned", "put an item in the bin"),
    ("emptied", "emptied the bin"),
    ("price", "saw any price"),
    ("later", "used the app on a later day"),
    ("trial", "started a trial"),
    ("paidNoTrial", "paid monthly without a trial"),
    ("lifetime", "bought lifetime"),
)

def _allowed_photos(rs):
    """Pure. True when the sessions `rs` show that the person allowed Photos."""
    return (any(has_in(rs, k) for k in ("photoPermission.full", "photoPermission.limited", "onboarding.completed",
                                        "onboarding.screen.walkthrough.shown"))
            or any(r.get("photoPermissionAtStart") in ("full", "limited") for r in rs))

def scrolled_installs(byInstall):
    """Pure. How many installs swiped in a feed. Never read from `postsSeen.*`: new B deals the feed behind Keep the
    best, so its first post counts for a person who never reached the feed."""
    return sum(1 for rs in byInstall.values() if any(k.startswith("swipes.") and v > 0 for r in rs for k, v in r["counts"].items()))

def ab_flags(rs):
    """Pure. The yes/no rows of AB_ROWS over the sessions `rs` (all of one install, or its days 0 to 6).
    A tool is read from the `action.*` counters: the installs of A have no `start.tip.*` keys."""
    def has(*keys): return any(has_in(rs, k) for k in keys)
    def action(*kinds): return has(*(f"action.{m}.{k}" for m in ("videos", "photos") for k in kinds))
    trial = has("purchase.monthly.trialStart", "paywall.hard.trialStarted")
    return {"photos": _allowed_photos(rs), "feed": has("onboarding.completed"),
            "swiped": has("swipes.videos", "swipes.photos"), "tool": action("keep", "share", "shrink", "delete"),
            "binned": action("delete") or has("shrink.done"), "emptied": has("bin.emptiedCount"),
            "price": has("paywall.shown.onboardingEnd", "paywall.shown.eachOpen", "paywall.shown.hardGate",
                          "paywall.shown.settings"),
            "later": any((valid_dsi(r) or 0) >= 1 for r in rs),
            "trial": trial, "paidNoTrial": monthly_paid_install(rs) and not trial,
            "lifetime": has("purchase.lifetime.success", "firstPaid.lifetime")}

def ab_columns(T):
    """Pure. The three columns of the table, from start_path_counts()."""
    return (("A", T["A"] + T["oldA"]), ("new B", T["newB"]), ("old B", T["B"]))

def ab_summary(T):
    """Pure. The numbers of the two blocks per column, from start_path_counts(). `week` = complete installs
    (7 days or older), their days 0 to 6; `ever` = every install, all its sessions. The report and the dashboard
    both print these, so they count once."""
    out = {}
    for name, G in ab_columns(T):
        col = {"installs": len(G), "complete": sum(1 for g in G if g["complete"]),
               "mature14": sum(1 for g in G if g["age"] is not None and g["age"] >= 14)}
        col["paidBy13"] = sum(1 for g in G if g["age"] is not None and g["age"] >= 14 and g["trialThenPaidBy13"])
        for block, part, won in (("week", [g for g in G if g["complete"]], "won7"), ("ever", G, "wonEver")):
            allowed = [g for g in part if g[block]["photos"]]
            col[block] = {"n": len(part), "rows": {k: sum(1 for g in part if g[block][k]) for k, _ in AB_ROWS},
                          "won": sum(1 for g in part if g[won]), "allowed": len(allowed),
                          "wonAllowed": sum(1 for g in allowed if g[won])}
        col["ever"]["paid"] = sum(1 for g in G if g["trialThenPaid"])
        out[name] = col
    return out

def rate_100(x, n):
    """Pure. "12.5 (1/8)": x per 100 of n."""
    return f"{100 * x / n:.1f} ({x}/{n})" if n else "- (0/0)"

NEW_B_STEPS = (
    ("early", "stopped before answering Allow access"),
    ("denied", "denied Photos"),
    ("allowed", "allowed Photos, Keep the best did not show"),
    ("keepBest", "stopped at Keep the best (before the feed)"),
    ("noSwipe", "in the feed, no swipe"),
    ("swiped", "swiped, used no tool"),
    ("someTools", "used 1 to 3 tools"),
    ("allTools", "used all tools (Share, Shrink, Delete)"),
    ("filter", "used the filter"),
    ("bin", "opened the bin, did not empty it"),
    ("noPrice48", "met the no-X price 48 h after the first feed, bin never emptied, did not buy"),
    ("noPricePlan", "ended plan or trial, met the no-X price, did not buy"),
    ("cleared", "emptied the bin, stopped on You cleared"),
    ("notifications", "stopped at Notifications"),
    ("moneyStep", "answered Notifications, quit before Savings or the price"),
    ("savings", "stopped at Savings"),
    ("tailDone", "tail done, no price seen (no store answer, or it did not come up)"),
    ("price8", "left the app at price 8, did not come back to a price"),
    ("closed8", "closed price 8, did not come back to a price"),
    ("priceAgain", "saw the price with an X at a later open, did not buy"),
    ("hardAfterBin", "met the no-X price 48 h after price 8, did not buy"),
    ("hadPlan", "restored, or already had a plan"),
    ("bought", "STARTED A TRIAL OR BOUGHT"),
)
# The rows of the feed, up to the bin. The 48 h row is split by them.
NEW_B_FEED_STEPS = ("noSwipe", "swiped", "someTools", "allTools", "filter", "bin")
# The label column of the step table. A part row has 4 spaces in front.
_STEP_WIDTH = max(len(label) for _, label in NEW_B_STEPS) + 2

def _tool_keys(t): return (f"start.tip.{t}", f"action.videos.{t}", f"action.photos.{t}")

# For the WHEN columns: the keys that show a step, per row. A key is a counter above 0, or `fact=value`. Each
# inner group is one part of the step (a screen, a tool); the step is as old as the newest of its parts.
NEW_B_STEP_KEYS = {
    "early": tuple((f"onboarding.screen.{s}.shown",) for s in ("whatItDoes", "allowAccess"))
             + (("onboarding.screen.welcome.shown", "gateScreen.welcome.shown"),),
    "denied": (("photoPermission.denied", "photoPermission.restricted"),),
    "allowed": (("photoPermission.full", "photoPermission.limited"),),
    "keepBest": (("onboarding.screen.subscribe.shown",),),
    "noSwipe": (("onboarding.completed",) + tuple(f"onboarding.feedRevealed.{m}.{s}" for m in ("videos", "photos") for s in ("ready", "loading")),),
    "swiped": (("start.tip.swipe", "swipes.videos", "swipes.photos"),),
    "someTools": tuple(_tool_keys(t) for t in START_TOOLS),
    "allTools": tuple(_tool_keys(t) for t in START_TOOLS_WITHOUT_KEEP),
    "filter": (("start.tip.filter",),),
    "bin": (("start.tip.bin", "bin.open"),),
    "noPrice48": (("start.noBin.hardPrice.shown", "paywall.shown.hardGate"),),
    "noPricePlan": (("paywall.shown.hardGate",),),
    "cleared": (("start.cleared.shown", "start.tip.emptyBin", "bin.emptiedCount"),),
    "notifications": (("onboarding.screen.notifications.shown", "start.later.started"),),
    "moneyStep": (("start.later.stage=subscribe",),),
    "savings": tuple((f"onboarding.screen.{s}.shown",) for s in SAVINGS_PATH_SCREENS) + (("start.later.stage=savings",),),
    "tailDone": (("start.later.done",),),
    "price8": (("paywall.shown.onboardingEnd", "start.later.stage=price"),),
    "closed8": (("paywall.dismissed.from.onboardingEnd", "onboardingPaywallResult=dismissed"),),
    "priceAgain": (("paywall.shown.eachOpen",),),
    "hardAfterBin": (("paywall.shown.hardGate",),),
    "hadPlan": ((tuple(f"restore.restored.from.{s}" for s in ALL_SOURCES)
                 + tuple(f"onboardingPaywallResult={v}" for v in ("restored", "unlockedElsewhere", "autoSkipped"))
                 + tuple(f"{k}={v}" for k in ("entitlementAtOpen", "entitlement") for v in ("trial", "monthly", "lifetime"))),),
    "bought": (_START_BUY_KEYS,),
}

def _holds(r, key):
    name, fact, value = key.partition("=")
    return r["facts"].get(name) == value if fact else r["counts"].get(name, 0) > 0

def new_b_step_when(rs, step):
    """Pure. (days after install, session number) of the session that first showed the last step of the install,
    each None when not known."""
    ordered = _by_start(rs)
    found = []
    for part in NEW_B_STEP_KEYS[step]:
        i = next((i for i, r in enumerate(ordered) if any(_holds(r, k) for k in part)), None)
        if i is not None: found.append(i)
    if not found: return None, None
    r = ordered[max(found)]
    before = str(r["facts"].get("sessionsBefore", ""))
    return valid_dsi(r), int(before) + 1 if before.isdigit() else None

def _median_text(values):
    xs = [v for v in values if v is not None]
    return f"{statistics.median(xs):g}" if xs else "-"

def _new_b_feed_step(rs):
    """Pure. How far one new B install came at the start and in the feed (the first rows of NEW_B_STEPS),
    with no look at a price, the bin being emptied or a purchase. No step waits for the Keep tip."""
    def has(*keys): return any(has_in(rs, k) for k in keys)
    def tip(t): return has(f"start.tip.{t}")
    def tool(t): return tip(t) or has(f"action.videos.{t}", f"action.photos.{t}")
    swiped = tip("swipe") or has("swipes.videos", "swipes.photos")
    if (swiped or has("onboarding.completed") or any(tip(t) for t in START_TIPS)
            or any(k.startswith("onboarding.feedRevealed.") and v > 0 for r in rs for k, v in r["counts"].items())):
        if tip("bin") or has("bin.open"): return "bin"
        if tip("filter"): return "filter"
        if all(tool(t) for t in START_TOOLS_WITHOUT_KEEP): return "allTools"
        if any(tool(t) for t in START_TOOLS): return "someTools"
        return "swiped" if swiped else "noSwipe"
    if has("onboarding.screen.subscribe.shown"): return "keepBest"
    if _allowed_photos(rs): return "allowed"
    if has("photoPermission.denied", "photoPermission.restricted"): return "denied"
    return "early"

def new_b_step(rs, bought=False):
    """Pure. The one row of NEW_B_STEPS of a new B install. The order of the test: bought, then restored or had
    a plan, then the tail, then the two no-X rows, then the feed rows."""
    def has(*keys): return any(has_in(rs, k) for k in keys)
    if bought: return "bought"
    if (install_fact(rs, "onboardingPaywallResult") in ("restored", "unlockedElsewhere", "autoSkipped")
            or any(k.startswith("restore.restored") and v > 0 for r in rs for k, v in r["counts"].items())
            or any(r["facts"].get(k) in ("trial", "monthly", "lifetime") for r in rs for k in ("entitlementAtOpen", "entitlement"))):
        return "hadPlan"
    stage = install_fact(rs, "start.later.stage")
    if stage is not None or has("bin.emptiedCount", "start.tip.emptyBin", "start.cleared.shown", "start.later.started", "start.later.done"):
        def at(word, *keys): return stage == word or has(*keys)
        # The prices after the bin, the last one a person can meet first.
        if has("paywall.shown.hardGate"): return "hardAfterBin"
        if has("paywall.shown.eachOpen"): return "priceAgain"
        if install_fact(rs, "onboardingPaywallResult") == "dismissed" or has("paywall.dismissed.from.onboardingEnd"): return "closed8"
        if at("done", "start.later.done"): return "tailDone"
        if at("price", "paywall.shown.onboardingEnd"): return "price8"
        if (at("savings", "onboarding.screen.savings.shown", *(f"onboarding.screen.{s}.shown" for s in SAVINGS_PATH_SCREENS))
                or install_fact(rs, "savingsPath.outcome") == "shown"): return "savings"
        # The screen key of Keep the best says nothing here: each new B saw it before the feed.
        if at("subscribe"): return "moneyStep"
        if at("notifications", "onboarding.screen.notifications.shown", "start.later.started"): return "notifications"
        return "cleared"
    if has("start.noBin.hardPrice.shown"): return "noPrice48"
    if has("paywall.shown.hardGate"): return "noPricePlan"
    return _new_b_feed_step(rs)

def new_b_step_table(T, today=None, closed=False):
    """Pure. The new B step table from start_path_counts(): {"names", "ranges", "n": [installs per column],
    "rows": [(label, [count per column], part)], "when": [(median day, median session) per row, over all installs]}. Columns: yesterday, last 7 days, month to date (Los Angeles day
    of the first session, the windows of first_paywall_funnel) and all. `part` rows are parts of the row above
    them and are not in the sum. Raises ValueError when the other rows of a column do not sum to its installs."""
    ranges = funnel_windows(today or la_today(), closed)
    names = list(ranges) + ["all"]
    cols = [[g for g in T["newB"] if g["laDay"] is not None and lo <= g["laDay"] <= hi] for lo, hi in ranges.values()]
    cols.append(T["newB"])
    def count(test): return [sum(1 for g in G if test(g)) for G in cols]
    labels = dict(NEW_B_STEPS)
    rows, sums, when = [], [0] * len(cols), []
    def timing(step, test):
        found = [new_b_step_when(g["rs"], step) for g in T["newB"] if test(g)]
        return tuple(_median_text(w[i] for w in found) for i in (0, 1))
    for step, label in NEW_B_STEPS:
        cells = count(lambda g: g["newStep"] == step)
        sums = [a + b for a, b in zip(sums, cells)]
        rows.append((label, cells, False))
        when.append(timing(step, lambda g: g["newStep"] == step))
        if step == "noPrice48":
            for feed in ("allowed", "keepBest") + NEW_B_FEED_STEPS:
                test = lambda g: g["newStep"] == step and g["feedStep"] == feed
                part = count(test)
                if any(part):
                    rows.append((f"of these: {labels[feed]}", part, True))
                    when.append(timing(step, test))
    n = [len(G) for G in cols]
    if sums != n: raise ValueError(f"new B step table: rows sum to {sums} but the columns hold {n} installs")
    return {"names": names, "ranges": ranges, "n": n, "rows": rows, "when": when}

def new_b_step_lines(T, today=None, closed=False):
    """Pure. The text lines of new_b_step_table()."""
    B = new_b_step_table(T, today, closed)
    def row(label, cells, when=("", "")):
        return (f"  {label:<{_STEP_WIDTH}}" + "".join(f"{c:>15}" for c in cells) + "".join(f"{w:>10}" for w in when)).rstrip()
    days = "  ".join(f"{name} = {lo.isoformat() if lo == hi else lo.isoformat() + '..' + hi.isoformat()}"
                     for name, (lo, hi) in B["ranges"].items())
    lines = ["  New B, the furthest step of each install (each install is in one row)",
             f"  Los Angeles days, by the first session: {days}",
             "  WHEN (all installs): median day after install and median session number, at the first session that shows the last step.",
             row("", B["names"], ("med day", "med sess"))]
    for (label, cells, part), when in zip(B["rows"], B["when"]):
        lines.append(row(("    " if part else "") + label, [f"{c} ({pct(c, n)})" for c, n in zip(cells, B["n"])], when))
    lines.append(row("all new B installs", B["n"]))
    lines.append(f"  check: rows sum to the installs in each column ({', '.join(str(n) for n in B['n'])}): PASS")
    return lines

def new_b_buy_lines(G):
    """Pure. "Where they started a trial or bought" for new B: START_BUY_ROWS plus TURNED_BUY_ROW."""
    kinds = ("trial", "monthly", "lifetime")
    def row(label, cells): return f"  {label:<{_BUY_WIDTH}}" + "".join(f"{c:>11}" for c in cells)
    lines = ["  New B, where they started a trial or bought (installs, and % of new B installs)", row("price screen", kinds)]
    for where, label in START_BUY_ROWS[:2] + (TURNED_BUY_ROW,) + START_BUY_ROWS[2:]:
        lines.append(row(label, [f"{n} ({pct(n, len(G))})" for n in (sum(1 for g in G if (where, k) in g["soldNew"]) for k in kinds)]))
    lines.append('  "monthly" = paid with no trial. One install can be in two cells. A sale in the row "after the X went away"')
    lines.append('  has the source eachOpen or onboardingEnd; it is not counted again in that row.')
    for where, label in START_BUY_ROWS + (TURNED_BUY_ROW,):
        n = sum(1 for g in G if where in g["unsureNew"])
        if n: lines.append(f"  NOT IN THE TABLE, {label}: a monthly sale that the keys cannot call trial or paid: {n}")
    return lines

def new_b_only_lines(T, today=None, closed=False):
    """Pure. The lines about new B alone (below the A next to new B table)."""
    G = T["newB"]
    if not G: return []
    C = collections.Counter()
    for g in G:
        for r in g["rs"]:
            for k, v in r["counts"].items(): C[k] += v
    def who(*keys): return sum(1 for g in G if any(has_in(g["rs"], k) for k in keys))
    def share(n): return f"{n} ({pct(n, len(G))})"
    stages = collections.Counter(install_fact(g["rs"], "start.later.stage") for g in G)
    outcomes = collections.Counter(savings_outcome(g["rs"]) for g in G)
    ms = sorted(int(r["facts"]["savings.estimateMs"]) for g in G for r in g["rs"] if str(r["facts"].get("savings.estimateMs", "")).isdigit())
    trial_days = [install_fact_int(g["rs"], "daysToFirst.purchase") for g in G if g["trial"]]
    payers = [g for g in G if g["paidNoTrial"] or g["paidAfterTrial"] or g["lifetime"]]
    screens = collections.Counter()
    for g in payers:
        found = {k.split(".from.", 1)[1] for r in g["rs"] for k, v in r["counts"].items()
                 if k.startswith("firstPaid.") and ".from." in k and v > 0}
        screens.update(found or {"unknown"})
    closed8 = sum(1 for g in G if install_fact(g["rs"], "onboardingPaywallResult") == "dismissed"
                  or has_in(g["rs"], "paywall.dismissed.from.onboardingEnd"))
    no_x_after_bin = sum(1 for g in G if has_in(g["rs"], "start.afterBin.over") and has_in(g["rs"], "paywall.shown.hardGate"))
    lines = [f"  New B only ({len(G)} installs; each number counts installs)",
             f"    saw a price with an X at a later open (after price 8): {share(who('paywall.shown.eachOpen'))}",
             f"    48 h over, bin not emptied: {share(who('start.freeTime.over'))}   "
             f"saw the price with no X for that reason: {share(who('start.noBin.hardPrice.shown'))}",
             f"    price 8 shown to {who('paywall.shown.onboardingEnd')}, closed {closed8}; "
             f"48 h after price 8 over {who('start.afterBin.over')}; saw the no-X price for that reason {no_x_after_bin}",
             f"    tail started: {share(who('start.later.started'))}   furthest step of the tail: "
             + "  ".join(f"{'moneyStep' if s == 'subscribe' else s}={stages.get(s, 0)}"
                         for s in ("notifications", "subscribe", "savings", "price", "done")),
             f"    tail continued after a relaunch: {who('start.later.resumedAt.notifications', 'start.later.resumedAt.subscribe')} installs "
             f"(times: notifications={C.get('start.later.resumedAt.notifications', 0)}  at the money step={C.get('start.later.resumedAt.subscribe', 0)})",
             f"    screen 5 (Daily clean up): shown to {who('onboarding.screen.notifications.shown')}, moved the time wheel "
             f"{who('onboarding.notifications.timePicked')}",
             f"    savings: due {who('savings.paywallDue', 'savingsPath.due')}  shown {outcomes.get('shown', 0)}  skipped: "
             + "  ".join(f"{k}={outcomes.get('skip.' + k, 0)}" for k in SAVINGS_PATH_SKIPS
                         if k in SAVINGS_SKIPS or outcomes.get('skip.' + k))
             + (f"   estimate median {ms[len(ms)//2]} ms (n={len(ms)})" if ms else "   estimate median: no data")]
    sheet = message_sheet_lines([{**_sheet_fields(g["rs"]), "after": True} for g in G], C)
    # The last line compares before and after the sheet: new B has no "before".
    lines += ["  " + l.replace("AFTER only; ", "") for l in sheet[:-1]]
    lines.append(f"    trials started on day 0 or 1: {sum(1 for d in trial_days if d is not None and d <= 1)}   "
                 f"on day 2 or later: {sum(1 for d in trial_days if d is not None and d >= 2)}"
                 + (f"   day not known: {trial_days.count(None)}" if None in trial_days else ""))
    lines.append(f"    payers: {len(payers)}   monthly={sum(1 for g in payers if g['paidNoTrial'] or g['paidAfterTrial'])}  "
                 f"lifetime={sum(1 for g in payers if g['lifetime'])}   by price screen of the first payment: "
                 + ("  ".join(f"{k}={v}" for k, v in sorted(screens.items())) or "none yet"))
    lines.append("")
    lines += new_b_buy_lines(G)
    lines.append("")
    lines += new_b_step_lines(T, today, closed)
    return lines

def new_b_lines(sessions, asof=None, start=None, today=None, closed=False):
    """Pure. The "A next to new B" block as a list of lines. `sessions`, `asof` and `start` as
    start_path_counts(); `today` and `closed` (funnel_asof) set the day columns of the step table."""
    asof = asof or datetime.date.today()
    T = start_path_counts(sessions, asof, start)
    title = "A next to new B. A = letter A plus new installs of 1.3.4 to 1.3.13 (before the test)"
    notes = []
    if start and start > OLD_A_PULL_FROM:
        notes.append(f"  The A group needs a pull from {OLD_A_PULL_FROM} or earlier (use --since); this pull starts on {start}.")
    if T["beforePullNew"]:
        notes.append(f"  left out: {T['beforePullNew']} install(s) older than the first day of this pull; use an earlier --since")
    cols = ab_columns(T)
    if not any(G for _, G in cols) and not T["mixedB"]:
        return [title + ": no install yet"] + notes + [""]
    S = ab_summary(T)
    names = [name for name, _ in cols]
    def row(label, cells): return f"  {label:<44}" + "".join(f"{c:>18}" for c in cells)
    lines = [title] + notes
    for name, G in cols:
        versions = collections.Counter(g["version"] for g in G)
        ages = sorted(g["age"] for g in G if g["age"] is not None)
        lines.append(f"  {name}: {len(G)} installs"
                     + (f" (versions {', '.join(f'{v}={n}' for v, n in sorted(versions.items()))})" if G else "")
                     + (f"; with a letter: {len(T['A'])}" if name == "A" else "")
                     + (f"; median age {ages[len(ages)//2]} days" if ages else ""))

    def compare(label, x_key, n_key, block, verdict=True):
        """One main line, then the interval and the result for A against new B."""
        a, b = S["A"][block], S["new B"][block]
        out = [row(label, [rate_100(S[n][block][x_key], S[n][block][n_key]) for n in names])]
        if not verdict: return out
        xa, na, xb, nb = a[x_key], a[n_key], b[x_key], b[n_key]
        ci = newcombe_diff(xa, na, xb, nb)
        out.append(f"    new B minus A: {100 * (xb / nb - xa / na):+.1f} per 100; 95% interval {100 * ci[0]:+.1f} to {100 * ci[1]:+.1f} (Newcombe)."
                   if ci else "    No interval: a column has no install.")
        out.append(f"    Result: {start_verdict(xa, na, xb, nb, 'A', 'new B')}.")
        return out

    def block(which):
        out = [row("", names), row("installs" if which == "ever" else "complete installs", [S[n][which]["n"] for n in names])]
        later = " (day 1 to 6)" if which == "week" else " (day 1 or later)"
        for key, label in AB_ROWS:
            out.append(row(label + (later if key == "later" else ""), [rate_100(S[n][which]["rows"][key], S[n][which]["n"]) for n in names]))
        verdict = which == "week"
        out.append("  MAIN LINE: trial or purchase per 100 installs" + (" in 7 days" if verdict else " (ever)"))
        out += compare("  per 100 installs", "won", "n", which, verdict)
        out += compare("  per 100 installs that allowed Photos", "wonAllowed", "allowed", which, verdict)
        return out

    lines.append("")
    lines.append("  Complete installs (7 days or older), only their days 0 to 6. Rows are per 100 installs.")
    lines += block("week")
    lines.append(f"    A result needs {START_MIN_COMPLETE} complete installs in each of the two columns and an interval without 0.")
    lines.append("    The line per installs that allowed Photos is here because letter B of 1.3.14 came some seconds after the start")
    lines.append("    or later: people who left at once are not in old B, and new B has all of them.")
    lines.append(f"    New installs of a version with the test but with NO letter (in no column): {T['noLetter']}; "
                 f"of these, stopped before answering Allow access: {T['noLetterEarly']}.")
    lines.append(row("paid monthly after a trial (14+ days old)", [rate_100(S[n]["paidBy13"], S[n]["mature14"]) for n in names]))
    lines.append("    Installs 14 days or older, first payment on day 0 to 13. A trial lasts 7 days, and on new B it starts later,")
    lines.append("    so a 7 day window cannot show it. The app sees the payment only when the person opens it again.")
    lines.append("")
    lines.append("  All installs so far. NOT COMPLETE YET. Do not compare the columns.")
    lines += block("ever")
    lines.append(row("paid monthly after a trial", [rate_100(S[n]["ever"]["paid"], S[n]["ever"]["n"]) for n in names]))
    lines.append("")
    lines.append("  A, old B and new B are not random groups. Their dates, ad budgets and ads differ. The numbers screen came with 1.3.12. "
                 "Version 1.3.15 also added the daily streak, the next-plan screen and the bin tip, so this table cannot tell their "
                 "effect from the effect of the new order. A small number is not proof.")
    def on_new(G): return sum(1 for g in G if any((app_version(r) or (0, 0, 0)) >= NEW_B_FROM_APP and valid_dsi(r) is not None
                                                  and valid_dsi(r) <= 6 for r in g["rs"]))
    lines.append("  Installs with a session on 1.3.15 or later in their first 7 days: "
                 + ", ".join(f"{name} {on_new(G)} of {len(G)}" for name, G in cols if name != "new B") + ".")
    lines.append(f"  Mixed installs (new B whose first session is below 1.3.15), in no column: {len(T['mixedB'])}.")
    events = collections.Counter()
    for g in T["newB"] + T["mixedB"]:
        for r in g["rs"]:
            for k, v in r["counts"].items(): events[k] += v
    lines.append("  New ad events handed over (counts): " + "  ".join(
        f"{n} firstItemInBin={events.get(f'ads.sent.{n}.firstItemInBin', 0)} firstEmptyBin={events.get(f'ads.sent.{n}.firstEmptyBin', 0)}"
        for n in AD_NETWORKS))
    if T["newB"]:
        lines.append("")
        lines += new_b_only_lines(T, today, closed)
    lines.append("")
    return lines

# ---------------------------------------------------------------------------
# Savings path A/B (1.3.15): chat next to pile. ANALYTICS_DOC.md, "Savings path".
# Installs = those with the `savingsPath.variant` fact. Day 0 = the day of the first session that carries it: an old
# install meets the path long after its install day. Purchases count only in sessions that carry the fact.
# ---------------------------------------------------------------------------
def own_lifetime_buys(r):
    """Pure. (count, {tier: count}) of the lifetime purchases of one session that are this install's own.
    `purchase.lifetime.success` also counts a purchase from another device of the buyer or from Family Sharing:
    both are taken away. `thisInstall` (a late Ask to Buy) and `noToken` stay."""
    c = r["counts"]
    own = max(0, c.get("purchase.lifetime.success", 0) - c.get("purchaseElsewhere.lifetime.otherInstall", 0)
              - c.get("purchaseElsewhere.lifetime.familyShared", 0))
    tiers, left = collections.Counter(), own
    for k in sorted(c):
        m = re.match(r"purchase\.lifetime\.(\d+)\.success\Z", k)
        if not m or not left: continue
        n = min(c[k], left)
        tiers[m.group(1)] += n
        left -= n
    return own, tiers

def savings_path_install(rs, asof):
    """Pure. The row of one install for savings_path_lines, or None when it never saw step 1."""
    V = [r for r in _by_start(rs) if r["facts"].get("savingsPath.variant") is not None]
    variant = install_fact(V, "savingsPath.variant")
    if variant not in SAVINGS_PATH_VARIANTS: return None
    day0 = datetime.date.fromisoformat(V[0]["day"])
    own, tiers, days, no_token = 0, collections.Counter(), [], 0
    for r in V:
        n, t = own_lifetime_buys(r)
        if not n: continue
        own += n
        tiers.update(t)
        days.append((datetime.date.fromisoformat(r["day"]) - day0).days)
        no_token += r["counts"].get("purchaseElsewhere.lifetime.noToken", 0)
    money = 0.0
    for tier, n in tiers.items():
        price = TIER_PRICE["lifetime"].get(tier)
        if price is None: UNKNOWN_TIERS.add("lifetime." + tier)
        else: money += price * n
    replay = (has_in(rs, "savingsPath.shown.from.hardReplay") and not has_in(rs, "savingsPath.shown.from.onboardingEnd"))
    return {"variant": variant, "rs": rs, "replay": replay, "plan": install_fact(V, "savingsPath.plan"),
            "reached": has_in(rs, "savingsPath.priceShown"), "tapped": has_in(V, "purchase.lifetime.started"),
            "bought": own > 0, "money": money, "noToken": no_token > 0,
            "complete": (asof - day0).days >= 7, "won7": any(0 <= d <= 6 for d in days)}

def savings_path_lines(sessions, asof=None, start=None):
    """Pure. The "Savings path A/B" table as a list of lines; empty with no savings path data. Scope as
    start_path_counts: App Store channel, no simulator, no early buyer or developer build, no install older than
    the pull."""
    asof = asof or datetime.date.today()
    S, _ = onboarding_scope(sessions, "appStore")
    by = collections.defaultdict(list)
    for r in S: by[r["install"]].append(r)
    installs, skipped = [], collections.Counter()
    for rs in by.values():
        if _is_excluded(rs) or any(device_name(r.get("device")) == "Simulator" for r in rs): continue
        if before_pull(rs, start): continue
        g = savings_path_install(rs, asof)
        if g: installs.append(g)
        else:
            outcome = install_fact(rs, "savingsPath.outcome") or ""
            if outcome.startswith("skip."): skipped[outcome[len("skip."):]] += 1
    if not installs and not skipped: return []
    G = {v: [g for g in installs if g["variant"] == v] for v in SAVINGS_PATH_VARIANTS}
    def row(label, a, b): return f"  {label:<40}{a:>18}{b:>18}"
    def both(label, cell): return row(label, *(cell(v, G[v]) for v in SAVINGS_PATH_VARIANTS))
    def share(key): return lambda v, L: f"{sum(1 for g in L if g[key])} ({pct(sum(1 for g in L if g[key]), len(L))})"
    def step(screens):
        def cell(v, L):
            screen = screens.get(v)
            if screen is None: return "-"
            first = [g for g in L if not g["replay"]]
            prefix = f"onboarding.screen.{screen}."
            shown = sum(1 for g in first if has_in(g["rs"], prefix + "shown"))
            tapped = sum(1 for g in first if has_in(g["rs"], prefix + "continue"))
            timed = sum(count_in(g["rs"], prefix + "timed") for g in first)
            seconds = sum(count_in(g["rs"], prefix + "seconds") for g in first)
            return f"{shown} > {tapped}  {f'{seconds / timed:.0f} s' if timed else '-'}"
        return cell
    lines = ["Savings path A/B (chat next to pile). Installs that saw step 1.",
             row("", "chat", "pile"),
             both("saw step 1", lambda v, L: str(len(L))),
             both("  first run / hard replay",
                  lambda v, L: f"{sum(1 for g in L if not g['replay'])} / {sum(1 for g in L if g['replay'])}"),
             both("1 pay          shown > tapped  avg s", step({"chat": "savingsPay", "pile": "savingsPay"})),
             both("2 goal         shown > tapped  avg s", step({"chat": "savingsGoal", "pile": "savingsGoal"})),
             both("3 amount       shown > tapped  avg s", step({"pile": "savingsAmount"})),
             both("4 chat or pile shown > tapped  avg s", step({"chat": "savingsChat", "pile": "savingsPile"})),
             "  The step rows hold first-run installs only.",
             both("reached the price", share("reached")),
             both("tapped buy", share("tapped")),
             both("bought", share("bought")),
             both("  2 TB / 6 TB / 12 TB",
                  lambda v, L: " / ".join(str(sum(1 for g in L if g["bought"] and g["plan"] == p)) for p in SAVINGS_PATH_PLANS)),
             both("money, US list price", lambda v, L: f"${sum(g['money'] for g in L):.2f}"),
             both("money per 100 installs",
                  lambda v, L: f"${100 * sum(g['money'] for g in L) / len(L):.2f}" if L else "-")]
    complete = {v: [g for g in G[v] if g["complete"]] for v in SAVINGS_PATH_VARIANTS}
    x1, n1 = sum(1 for g in complete["chat"] if g["won7"]), len(complete["chat"])
    x2, n2 = sum(1 for g in complete["pile"] if g["won7"]), len(complete["pile"])
    ci = newcombe_diff(x1, n1, x2, n2)
    interval = f"pile minus chat {100 * ci[0]:+.1f} to {100 * ci[1]:+.1f} per 100" if ci else "no interval"
    lines.append(f"  Bought, 7 complete days: chat {x1} of {n1}, pile {x2} of {n2}, 95% {interval}: "
                 f"{start_verdict(x1, n1, x2, n2, a='chat', b='pile')}")
    lines.append(f"  A result needs {START_MIN_COMPLETE} complete installs on each side. An install is complete 7 days after it first saw step 1.")
    lines.append("  US list price is not proceeds.")
    no_token = sum(1 for g in installs if g["noToken"])
    lines.append(f"  Buyers whose purchase carried no install token (counted): {no_token}")
    lines.append("  Skipped, no variant: "
                 + ("  ".join(f"{k}={skipped[k]}" for k in SAVINGS_PATH_SKIPS if skipped[k]) or "none"))
    lines.append("")
    return lines

STREAK_BANDS = (("1", 1, 1), ("2", 2, 2), ("3-6", 3, 6), ("7-29", 7, 29), ("30+", 30, None))
STREAK_COUNT_KEYS = ("streak.pill.shown", "streak.pill.tapped", "streak.welcomeBack.shown", "streak.broken", "streak.bigDay.share",
                     "binTip.shown", "binTip.tapped", "binCard.shown", "cleared.closed", "cleared.share",
                     "nextPlan.showMeHow", "nextPlan.planLink", "streakReminder.on", "streakReminder.off")
CLEARED_KINDS = ("plan", "near", "total", "reached")
PLAN_LINKS = ("direct", "subscriptions", "steps")

def streak_installs(sessions):
    """Pure. One dict per install that carries a streak key (a `streak.*` install fact or any streak, bin tip, cleared or
    next plan counter), as {"rs", "best", "current", "country", "path", "paid"}. An install with a legacy, fork or debug
    session and a Simulator install are left out. The install id is not in the dict."""
    by = collections.defaultdict(list)
    for r in sessions: by[r["install"]].append(r)
    out = []
    for rs in by.values():
        if _is_excluded(rs) or any(device_name(r.get("device")) == "Simulator" for r in rs): continue
        bests = [int(v) for r in rs for v in [r["facts"].get("streak.best")] if v is not None and v.lstrip("-").isdigit()]
        has = bool(bests) or install_fact(rs, "streak.current") is not None or any(
            k.startswith(("streak.", "binTip.", "binCard.", "cleared.", "nextPlan.", "streakReminder.")) for r in rs for k in r["counts"])
        if not has: continue
        newest = _by_start(rs)[-1]
        paid = bool(_paid_plans_flow2(rs)) or monthly_paid_install(rs)
        out.append({"rs": rs, "best": max(bests) if bests else None, "current": install_fact_int(rs, "streak.current"),
                    "country": newest.get("country") or "-", "path": "new B" if is_new_b(rs) else install_fact(rs, "start.path") or "-",
                    "paid": "paid" if paid else ("trial" if monthly_trial_only_install(rs) else "no")})
    return out

def streak_lines(sessions):
    """Pure. The "Streak" block as a list of lines. `sessions` is already cut to the channel by the caller (--channel).
    No install id is printed. One "no data yet" line when no install has a streak key."""
    title = "Streak, next plan and bin tip"
    I = streak_installs(sessions)
    if not I: return [title + ": no data yet (no install has a streak key)", ""]
    allrs = [r for g in I for r in g["rs"]]
    n = lambda k: count_in(allrs, k)
    lines = [f"{title} ({len(I)} installs)", "  Top 10 streaks (one row per install, no id)",
             f"    {'#':>2}  {'best':>5}  {'now':>5}  {'country':<8}{'path':<6}paid"]
    top = sorted((g for g in I if g["best"] is not None), key=lambda g: (-g["best"], -(g["current"] or 0)))[:10]
    for i, g in enumerate(top, 1):
        cur = "-" if g["current"] is None else str(g["current"])
        lines.append(f"    {i:>2}  {g['best']:>5}  {cur:>5}  {g['country']:<8}{g['path']:<6}{g['paid']}")
    if not top: lines.append("    no data yet (no best streak written)")
    rated = [g["best"] for g in I if g["best"] is not None]
    lines.append("  People by best streak (days): " + "  ".join(
        f"{label}={sum(1 for b in rated if b >= lo and (hi is None or b <= hi))}" for label, lo, hi in STREAK_BANDS)
        + f"  (of {len(rated)} with a best streak)")
    broken, back = 0, 0
    for g in I:
        days = sorted({r.get("day") or (r.get("startedAt") or "")[:10] for r in g["rs"]})
        for r in g["rs"]:
            c = r["counts"].get("streak.broken", 0)
            if not c: continue
            d = r.get("day") or (r.get("startedAt") or "")[:10]
            broken += c
            if any(x > d for x in days): back += c
    lines.append(f"  Broken streaks: {broken}; opened the app again on a later day after that: {back} ({pct(back, broken)})")
    kinds = "  ".join(f"{k}={n('cleared.shown.' + k)}" for k in CLEARED_KINDS)
    lines.append(f"  After Empty Bin: shown {kinds}  closed={n('cleared.closed')}  share taps={n('cleared.share')}")
    lines.append(f"  Streak messages: pill={n('streak.pill.shown')}  pill taps={n('streak.pill.tapped')}  welcome back={n('streak.welcomeBack.shown')}  "
                 f"big days " + " ".join(f"{d}={n(f'streak.bigDay.shown.{d}')}" for d in (3, 7, 30, 100))
                 + f"  big day share taps={n('streak.bigDay.share')}")
    lines.append(f"  Bin tip: shown={n('binTip.shown')} tapped={n('binTip.tapped')} ({pct(n('binTip.tapped'), n('binTip.shown'))})  bin card shown={n('binCard.shown')}")
    lines.append(f"  Plan reached: " + " ".join(f"{t}={n(f'nextPlan.reached.{t}')}" for t in ("50GB", "200GB", "2TB", "6TB"))
                 + f"  \"Show me how\" taps={n('nextPlan.showMeHow')}  plan link taps={n('nextPlan.planLink')}  opened by: "
                 + " ".join(f"{k}={n(f'nextPlan.link.{k}')}" for k in PLAN_LINKS))
    on = sum(1 for g in I if install_fact(g["rs"], "streakReminderOn") == "1")
    off = sum(1 for g in I if install_fact(g["rs"], "streakReminderOn") == "0")
    lines.append(f"  Streak reminder: switched on={n('streakReminder.on')} off={n('streakReminder.off')}  "
                 f"time changes={n('setting.streakReminderTime')}  taps={n('notificationTap.streak')}  installs with it on={on} off={off}")
    lines.append("")
    return lines

def seen_everything_lines(S):
    """Pure. How many installs got to the last page of a feed (everything was seen once), and what they did there.
    The base is the installs that saw a post of that feed on a version that has the page: the first version in S
    with a seenAllPage key, and newer. A reinstall is a new install."""
    version = lambda r: tuple(int(x) for x in re.findall(r"\d+", str(r.get("app", "")).split("(")[0]))
    first = min((version(r) for r in S if any(k.startswith("seenAllPage.") for k in r["counts"])), default=None)
    if first is None: return ["  seen everything: nobody yet"]
    lines = []
    for m, other in (("videos", "toPhotos"), ("photos", "toVideos")):
        new = [r for r in S if version(r) >= first]
        people = lambda key: {r["install"] for r in new if r["counts"].get(key, 0) > 0}
        reached = people(f"seenAllPage.{m}.reached")
        base = people(f"postsSeen.{m}") | reached
        times = sum(r["counts"].get(f"seenAllPage.{m}.reached", 0) for r in new)
        lines.append(f"  seen everything, {m}: {len(reached)} of {len(base)} installs got to the last page ({pct(len(reached), len(base))}), {times} times"
                     f"   Start again: {len(people(f'seenAllPage.{m}.startAgain'))} installs   other feed: {len(people(f'seenAllPage.{m}.{other}'))} installs")
    return lines


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--env", default="development", choices=["development", "production"])
    ap.add_argument("--month", default=datetime.date.today().strftime("%Y-%m"))
    ap.add_argument("--channel", choices=["appStore", "testFlight", "unknown"],
                    help="Only sessions whose installChannel fact has this value.")
    ap.add_argument("--since", help="YYYY-MM (or YYYY-MM-DD). Read every month from here through --month, keep sessions from this day on. "
                                    "Without it, only --month is read, as before. The onboarding change block needs --since 2026-12 "
                                    "(flow 1 began with 1.2 on 2026-12-07).")
    ap.add_argument("--trails", action="store_true",
                    help="Print one arrow line per install from the `onboarding.trail` fact (every onboarding tap and wait, then the "
                         "first feed session) and nothing else.")
    ap.add_argument("--by", choices=["week", "day"], default="week", help="Rows of the numbers screen block: install week (default) or install day.")
    a = ap.parse_args()
    if a.since:
        raw = [r for m in month_range(a.since, a.month) for r in fetch(a.env, m)]
        S = [r for r in raw if r["day"] >= a.since and r["day"][:7] <= a.month]
        period = f"{a.since} to {a.month}"
    else:
        S = [r for r in fetch(a.env, a.month) if r["day"].startswith(a.month)]
        period = a.month
    tag_channels(S)
    startS = list(S)   # the start test picks App Store installs itself, so it gets every channel
    # The onboarding block's installs, picked before the channel filter: the tester rule needs
    # each install's sessions on every channel. The same session dicts as S (the pose split
    # below also applies to them).
    onboardingS, onboardingScope = onboarding_scope(S, a.channel)
    if a.channel: S = [r for r in S if r["effectiveChannel"] == a.channel]
    reassigned = sum(1 for r in S if r["facts"].get("installChannel") not in KNOWN_CHANNELS and r["effectiveChannel"] != "unknown")
    if a.channel and reassigned:
        print(f"  note: {reassigned} session(s) with installChannel unknown counted as {a.channel} (same install or ad gate)")
    if not S: sys.exit(f"no UsageSession records for {period} in {a.env}" + (f" with installChannel {a.channel}" if a.channel else ""))
    if a.trails:
        rows = trail_lines(S)
        print(f"Onboarding trails · {period} · {a.env}" + (f" · {a.channel}" if a.channel else "") + f" · {len(rows)} installs with a trail")
        for install, text in rows: print(f"  {install}  {text}")
        return
    # Every key with an `@` is a Duo pose twin of a plain key already in
    # `counts` — split out so the existing totals and `startswith` scans
    # below never see it. See `Usage.bump`'s own `poseTwin` doc comment.
    for r in S:
        r["poseCounts"] = {k: v for k, v in r["counts"].items() if "@" in k}
        r["counts"] = {k: v for k, v in r["counts"].items() if "@" not in k}
    # The onboarding block can keep an `unknown` session that the channel filter above left out.
    for r in onboardingS:
        if "poseCounts" not in r:
            r["poseCounts"] = {k: v for k, v in r["counts"].items() if "@" in k}
            r["counts"] = {k: v for k, v in r["counts"].items() if "@" not in k}

    phones = {r["install"] for r in S}
    latest = {}   # The latest session per phone, for this month.
    for r in sorted(S, key=lambda r: r["startedAt"] or ""): latest[r["install"]] = r
    days = {(r["install"], r["day"]) for r in S}
    C = collections.Counter()
    for r in S: C.update(r["counts"])
    F = collections.defaultdict(collections.Counter)
    for r in S:
        for k, v in r["facts"].items(): F[k][v] += 1
        # Schema 3 stores these values as record fields, not in
        # `facts`. Count them with the facts.
        for k in ("country", "photoPermissionAtStart", "endReason", "daysSinceInstall"):
            if r.get(k) is not None: F[k][str(r[k])] += 1
    def fnums(key): return [int(r["facts"][key]) for r in S if key in r["facts"] and r["facts"][key].lstrip("-").isdigit()]
    secs = [r["sessionSeconds"] for r in S if isinstance(r.get("sessionSeconds"), int)] or fnums("sessionSeconds")
    idle = [r["sessionSeconds"] - int(r["facts"]["lastEventSeconds"]) for r in S if isinstance(r.get("sessionSeconds"), int) and r["facts"].get("lastEventSeconds","").isdigit()]

    print(f"Cloudfull usage · {period} · {a.env}" + (f" · {a.channel}" if a.channel else ""))
    # Retention: how many phones still open the app N or more days
    # after install. Uses daysSinceInstall from each phone's latest
    # session this month.
    dsi = {i: r["daysSinceInstall"] for i, r in latest.items() if isinstance(r.get("daysSinceInstall"), int)}
    print("still active N+ days after install: " + "  ".join(f"{n}d={pct(sum(1 for v in dsi.values() if v >= n), len(dsi))}" for n in (1, 7, 30)) + f"   one session ever: {sum(1 for r in latest.values() if r['facts'].get('sessionsBefore') == '0')}/{len(latest)}")
    if idle: print(f"idle tail after the last event: avg {avg(idle)} s   sessions with >120 s idle tail: {sum(1 for i in idle if i > 120)}/{len(idle)}")
    print(f"phones: {len(phones)}   phone-days: {len(days)}   sessions: {len(S)}   "
          f"avg session {avg(secs)} s   sessions/phone-day {len(S)/max(len(days),1):.1f}\n")

    print("Q1 · actions")
    for m in ("videos", "photos"):
        print(f"  {m:7} " + "  ".join(f"{k}={C.get(f'action.{m}.{k}',0)}" for k in ("keep","delete","share","album","shrink","unkeep")))
    print(f"  keep source photos: doubleTap={C.get('keepSource.photos.doubleTap',0)} rail={C.get('keepSource.photos.rail',0)}   videos: doubleTap={C.get('keepSource.videos.doubleTap',0)} rail={C.get('keepSource.videos.rail',0)}")
    dels = C.get('action.videos.delete',0)+C.get('action.photos.delete',0)
    pulled = C.get('keepPulledFromBin.videos',0)+C.get('keepPulledFromBin.photos',0)
    restoreByKind = {k[len("bin.restore."):]: n for k,n in C.items() if k.startswith("bin.restore.")}
    print(f"  bin restores (a real tap on Restore): {C.get('bin.restore',0)}   = {pct(C.get('bin.restore',0), dels)} of deletes"
          f"   shrunk={restoreByKind.get('shrunk',0)} deleted={restoreByKind.get('deleted',0)}")
    print(f"  keeps that pulled something back out of the bin: {pulled}   = {pct(pulled, dels)} of deletes")
    for m in ("videos","photos"):
        ad = {k: C.get(f"afterDelete.{m}.{k}",0) for k in ("back","swipe","stay")}; t = sum(ad.values())
        if t: print(f"  after a delete in {m} (5 s): back={pct(ad['back'],t)} on={pct(ad['swipe'],t)} stay={pct(ad['stay'],t)}  (n={t})")
    binLatest = {}   # The newest session per phone that carries bin facts. A crash session has none.
    for r in sorted(S, key=lambda r: r["startedAt"] or ""):
        if "binItemsAtEnd" in r["facts"]: binLatest[r["install"]] = r
    never = [r for r in binLatest.values() if int(r["facts"].get("binItemsAtEnd","0") or 0) > 0 and not any(x["counts"].get("bin.emptiedCount") for x in S if x["install"] == r["install"])]
    print(f"  phones with items in the bin and NO empty ever this month: {len(never)}/{len(latest)}   bin bytes waiting: {sum(int(r['facts'].get('binBytesAtEnd','0') or 0) for r in binLatest.values())/1e9:.2f} GB")
    for m in ("videos","photos"):
        res = collections.Counter({k.rsplit('.',1)[1]: n for k,n in C.items() if k.startswith(f"deleted.{m}.res.")}); t = sum(res.values())
        if t: print(f"  deleted {m} sizes: " + "  ".join(f"{k}={n}" for k,n in res.most_common(6)) + f"   size unknown at tap: {C.get(f'deleted.{m}.sizeUnknown',0)}" + (f"   avg length {C.get('deleted.videos.durationMsSum',0)/1000/max(C.get('deleted.videos.durationCount',0),1):.1f} s" if m == "videos" else ""))
        ec = C.get(f'bin.emptied.{m}.sizedItemCount',0)
        if ec: print(f"  deleted {m} average file size: {C.get(f'bin.emptied.{m}.bytesSum',0)/ec/1e6:.1f} MB  (n={ec}, measured at bin empty)")
    ps = C.get('postsSeen.videos',0)
    served = {k.rsplit('.',1)[1]: n for k,n in C.items() if k.startswith("video.served.")}
    if served:
        print(f"  played at: " + "  ".join(f"{k}={n}" for k,n in sorted(served.items(), key=lambda x: -x[1])[:8]) + "   (vs the asset's own size in 'deleted videos sizes' above)")
    logged, nolog = C.get('video.clipsLogged',0), C.get('video.clipsNoLog',0)
    if logged or nolog:
        trouble = C.get('video.clipsWithTrouble',0)
        st, dr, sec = C.get('video.logStalls',0), C.get('video.droppedFrames',0), C.get('video.secondsLogged',0)
        cause = ("the data ran out" if st and not dr else "something took the decoder" if dr and not st
                 else "both" if st and dr else "clean")
        print(f"  playback log: {logged} clips over {sec}s  ({nolog} gave no log)   trouble in {trouble}  stalls {st}  dropped frames {dr}   -> {cause}")
    if ps: print(f"  video loops {C.get('video.loops',0)}  = {C.get('video.loops',0)/ps:.2f} per video seen   mid-play stalls {C.get('video.stalledMidPlay',0)}")
    print(f"  bin empties: {C.get('bin.emptiedCount',0)}  items: {C.get('bin.emptied.videos.itemCount',0)+C.get('bin.emptied.photos.itemCount',0)}  bytes: {C.get('bytesFreed.byDelete',0)/1e9:.2f} GB  longest in bin before an empty: max {max([r['counts'].get('bin.emptiedOldestDaysMax',0) for r in S] or [0])} d  avg of session maxes {avg([r['counts']['bin.emptiedOldestDaysMax'] for r in S if 'bin.emptiedOldestDaysMax' in r['counts']])} d")
    print(f"  pull refresh v={C.get('pullRefresh.videos',0)} p={C.get('pullRefresh.photos',0)}   pinch {C.get('photoPinchZoom',0)}\n")

    vol = [float(r["facts"]["volumeAtStart"]) for r in S if r["facts"].get("volumeAtStart","?").replace(".","").isdigit()]
    fs = [float(r["facts"]["freeSpaceGBAtStart"]) for r in S if r["facts"].get("freeSpaceGBAtStart","?").replace(".","").isdigit()]
    print("Q2 · defaults and device (per session)")
    # Uses each phone's latest session for the reminder switch and hour.
    on = [r for r in latest.values() if r["facts"].get("dailyReminderSetting") == "1"]
    hours = collections.Counter(r["facts"].get("dailyReminderHourSetting", "?") for r in on)
    for m, keys in (("videos", ("sort.videos","filters.videos","types.videos")), ("photos", ("sort.photos","filters.photos","types.photos"))):
        cfg = collections.Counter()
        for r in latest.values():
            f = r["facts"]; vals = [f.get(k, "") for k in keys]
            if any(v and v != "random" for v in vals): cfg[" | ".join(f"{k.split('.')[0]}={v or '-'}" for k, v in zip(keys, vals))] += 1
        print(f"  {m} filter configs in use (phones with a non-default set, latest session): {sum(cfg.values())}/{len(latest)}   " + "   ".join(f"[{c}] ×{n}" for c, n in cfg.most_common(5)))
    print(f"  daily reminder on: {len(on)}/{len(latest)} phones ({pct(len(on), len(latest))})   hour set: " + "  ".join(f"{h}:00={n}" for h, n in sorted(hours.items(), key=lambda x: (x[0] == '?', int(x[0]) if x[0].isdigit() else 0))))
    if fs: print(f"  free space GB   avg {sum(fs)/len(fs):.1f}  median {sorted(fs)[len(fs)//2]:.1f}  min {min(fs):.1f}")
    if vol: print(f"  volume          avg {sum(vol)/len(vol):.2f}  at zero {sum(1 for v in vol if v < 0.01)}/{len(vol)}")
    fe = [float(r["facts"]["freeSpaceGBAtEnd"]) for r in S if r["facts"].get("freeSpaceGBAtEnd","?").replace(".","").isdigit()]
    if fe: print(f"  free space GB at end   avg {sum(fe)/len(fe):.1f}  (start minus end, summed: {sum(fs)-sum(fe):.1f} GB freed while in the app)" if len(fe) == len(fs) else f"  free space GB at end   avg {sum(fe)/len(fe):.1f}")
    for k in ("defaultTabSetting","openMutedSetting","liveDefaultSetting","dailyReminderSetting","dailyReminderHourSetting","albumSort","keepsAlbumSetting","appIconSetting",
              "sort.videos","filters.videos","types.videos","sort.photos","filters.photos","types.photos",
              "photoPermissionAtStart","photoPermissionAfterSettings","daysSinceInstall","runsOn","installChannel","leftHandedSetting",
              "darkModeSetting","reduceMotion","lowPowerAtStart","textSize","language","country","timeZone","utcOffsetMinutes","startHour","startWeekday",
              "audioRouteAtStart","audioRouteAtEnd","networkAtStart","networkExpensive","lowDataMode","networkAtEnd"):
        c = F.get(k, {}); t = sum(c.values())
        if t: print(f"  {k:15} " + "  ".join(f"{v}={pct(n,t)}" for v, n in c.most_common(8)))
    dv = collections.Counter(device_name(r["device"]) for r in S); print("  device          " + "  ".join(f"{k}={n}" for k, n in dv.most_common(6)))
    ap_ = collections.Counter(r["app"] for r in S); print("  app             " + "  ".join(f"{k}={n}" for k, n in ap_.most_common(6)))
    print()

    kf = {k: C.get(f"afterPhotoKeep.{k}", 0) for k in ("swipe","stay","back")}; t = sum(kf.values())
    print(f"Q3 · after a Keep in Photos (5 s): swipe={pct(kf['swipe'],t)} stay={pct(kf['stay'],t)} back={pct(kf['back'],t)}  (n={t})\n")

    print("First run and gates")
    for g in ("welcome","limited","denied"):
        sh = C.get(f"gateScreen.{g}.shown",0)
        if sh: print(f"  {g}: shown={sh} continue={C.get(f'gateScreen.{g}.continue',0)} openSettings={C.get(f'gateScreen.{g}.openSettings',0)} avg {C.get(f'gateScreen.{g}.seconds',0)/sh:.0f} s")
    pa = {k: C.get(f"photoPermission.{k}",0) for k in ("full","limited","denied","restricted","other")}; t = sum(pa.values())
    if t: print(f"  permission: full={pct(pa['full'],t)} limited={pct(pa['limited'],t)} denied={pct(pa['denied'],t)}  avg {C.get('photoPermission.seconds',0)/t:.0f} s to answer")
    if F["photoPermissionAfterSettings"]: print("  after Settings: " + "  ".join(f"{v}={n}" for v,n in F['photoPermissionAfterSettings'].most_common()))
    print(f"  onboarding shown={C.get('onboarding.shown',0)} completed={C.get('onboarding.completed',0)}")
    for w in ("delete","keep","binEmpty"):
        xs = fnums(f"daysToFirst.{w}")
        if xs: print(f"  days to first {w}: avg {avg(xs)} (n={len(xs)})")
    print()

    print_onboarding_funnel(S)
    for line in hard_paywall_lines(C): print(line)
    for line in numbers_screen_lines(S, a.by): print(line)
    for line in streak_lines(S): print(line)


    print("Waiting")
    for m in ("videos","photos"):
        xs = fnums(f"firstLoadMs.{m}")
        if xs or C.get(f'firstLoadSpannedSessions.{m}',0): print(f"  first deal {m}: avg {avg(xs)} ms (n={len(xs)})  crossed a background, not timed: {C.get(f'firstLoadSpannedSessions.{m}',0)}  loading taps {C.get(f'loadingTaps.{m}',0)}")
    xs = fnums("secondsToFirstAction");  print(f"  open → first action: avg {avg(xs)} s (n={len(xs)})")
    xs = fnums("notificationToFirstAction"); print(f"  notification → first action: avg {avg(xs)} s (n={len(xs)})\n")

    print("Feed")
    for m in ("videos","photos"):
        sw = C.get(f"swipes.{m}",0); tot = sum(secs) or 1
        print(f"  {m}: posts seen {C.get(f'postsSeen.{m}',0)}  swipes {sw}  back {pct(C.get(f'swipesBack.{m}',0), sw)}  "
              f"filter changes {C.get(f'filterChange.{m}',0)} resets {C.get(f'filterReset.{m}',0)} posts seen before a reset (avg per reset) {C.get(f'postsSeenBeforeFilterReset.{m}',0)/max(C.get(f'filterReset.{m}',1),1):.0f}")
    print()

    print("Share / album")
    tg = {k[len("shareTarget."):]: n for k,n in C.items() if k.startswith("shareTarget.")}
    print("  target: " + "  ".join(f"{k}={n}" for k,n in sorted(tg.items(), key=lambda kv: -kv[1])))
    print("  kind: " + "  ".join(f"{k.split('.')[-1]}={n}" for k,n in C.items() if k.startswith("shareKind.")) + f"   failed {C.get('shareFailed',0)}")
    raw = {k[len("shareTargetRaw."):]: n for k,n in C.items() if k.startswith("shareTargetRaw.")}
    if raw: print("  'other' was: " + "  ".join(f"{k}={n}" for k,n in sorted(raw.items(), key=lambda kv: -kv[1])[:8]))
    print(f"  album new={C.get('album.new',0)} existing={C.get('album.existing',0)}\n")

    print("Reminder")
    for at in ("firstDelete","endPage"):
        y = C.get(f"dailyReminderAsk.{at}.yes",0); n = C.get(f"dailyReminderAsk.{at}.notNow",0)
        if y+n: print(f"  ask at {at}: yes={y} notNow={n} ({pct(y,y+n)} yes)")
    fromNote = F.get("openedFromNotification", {}).get("1", 0)
    print(f"  sessions opened from a notification: {fromNote}/{len(S)}")
    print(f"  iOS 'Allow notifications?' box: allowed={C.get('notificationPermission.allowed',0)} denied={C.get('notificationPermission.denied',0)}   taps " + "  ".join(f"{k.split('.',1)[1]}={n}" for k,n in C.items() if k.startswith('notificationTap.')) + f"   opened near reminder {C.get('openedNearDailyReminder',0)}")
    for m in ("videos","photos"):
        print(f"  end page {m}: reached={C.get(f'onThisDateEndPage.{m}.reached',0)} keepScrolling={C.get(f'onThisDateEndPage.{m}.keepScrolling',0)} toOtherMode={C.get(f'onThisDateEndPage.{m}.toPhotos' if m == 'videos' else f'onThisDateEndPage.{m}.toVideos',0)}")
    print("\n".join(seen_everything_lines(S)))
    print(f"  app's Shrinkable filter taken off: no match={C.get('start.firstFilter.dropped',0)}   all seen={C.get('start.firstFilter.finished',0)}")
    print("  mode switches: " + "  ".join(f"{v}={C.get(f'modeSwitch.{v}',0)}" for v in ("chin","quickAction","notification","endPage")) +
          f"   quick actions v={C.get('quickAction.videos',0)} p={C.get('quickAction.photos',0)}\n")

    print("Storage saved (exact, all sessions this month)")
    gb = lambda b: f"{b/1e9:.2f} GB"
    print(f"  bin empty tapped {C.get('bin.emptyTapped',0)}  confirmed {C.get('bin.emptiedCount',0)}  ({pct(C.get('bin.emptiedCount',0), C.get('bin.emptyTapped',0))} through the iOS confirm sheet)   first sessions {F.get('sessionsBefore',{}).get('0',0)}")
    print(f"  deleted {gb(C.get('bytesFreed.byDelete',0))}   shrinks {gb(C.get('bytesFreed.byShrink',0))}   TOTAL {gb(C.get('bytesFreed.total',0))}")
    lc = [r["libraryCount"] for r in S if isinstance(r.get("libraryCount"), int) and r["libraryCount"] >= 0]
    if lc: print(f"  library size: avg {sum(lc)/len(lc):.0f}  median {sorted(lc)[len(lc)//2]}  max {max(lc)}")
    print()
    print("Taps and sheets")
    icons = {k.split('.',1)[1]: n for k,n in C.items() if k.startswith("appIcon.")}
    if icons: print("  app icon changed to: " + "  ".join(f"{k}={n}" for k,n in icons.items()))
    print(f"  switcher opens {C.get('modeSwitcherOpened',0)}   cancelled (same tab) {C.get('modeSwitcherCancelled',0)}   mode switches to: videos {C.get('modeSwitchTo.videos',0)} photos {C.get('modeSwitchTo.photos',0)}   settings opens {C.get('settingsOpened',0)}   " + "  ".join(f"{k.split('.',1)[1]}={n}" for k,n in C.items() if k.startswith("setting.")))
    links = {k[len("settingsLink."):]: n for k,n in C.items() if k.startswith("settingsLink.")}
    if links: print("  settings links tapped: " + "  ".join(f"{k}={n}" for k,n in sorted(links.items(), key=lambda kv: -kv[1])))
    print(f"  show welcome {C.get('showWelcomeTapped',0)}   show onboarding again {C.get('showOnboardingAgainTapped',0)}   open iOS settings (reminder denied) {C.get('settingsOpenIOSSettingsTapped',0)}")
    tipTap = {k[len("tip.tapped."):]: n for k,n in C.items() if k.startswith("tip.tapped.")}
    tipOut = {k[len("tip.outcome."):]: n for k,n in C.items() if k.startswith("tip.outcome.")}
    tipUn = {k[len("tip.unavailable."):]: n for k,n in C.items() if k.startswith("tip.unavailable.")}
    if tipTap or tipOut or tipUn:
        print("  tip jar taps: " + "  ".join(f"{k}={n}" for k,n in sorted(tipTap.items()))
              + "   outcomes: " + "  ".join(f"{k}={n}" for k,n in sorted(tipOut.items()))
              + ("   unavailable: " + "  ".join(f"{k}={n}" for k,n in sorted(tipUn.items())) if tipUn else ""))
    ka = {k: C.get(f"keepAlbum.{k}",0) for k in ("added","alreadyThere","removed","failed")}
    if any(ka.values()): print(f"  keeps album: filed {ka['added']}  already there {ka['alreadyThere']}  taken out {ka['removed']}  refused {ka['failed']}")
    print(f"  bin restores in the feed (a second trash tap): videos {C.get('unqueuedInFeed.videos',0)}")
    print(f"  bin opens {C.get('bin.open',0)}   bin previews {C.get('bin.preview',0)}   shrink sheet {C.get('shrink.sheet',0)} cancel {C.get('shrink.cancel',0)} started {C.get('action.videos.shrink',0)} done {C.get('shrink.done',0)} failed {C.get('shrink.failed',0)} originalKept " + " ".join(f"{k.split('.')[-1]}={n}" for k,n in C.items() if k.startswith('shrink.originalKept.')) + f"   album cancel {C.get('album.cancel',0)}")
    print(f"  keep taps on already-kept: videos {C.get('keepTapOnAlreadyKept.videos',0)} photos {C.get('keepTapOnAlreadyKept.photos',0)}")
    print(f"  video: 2x holds {C.get('video.fastForwardHold',0)}  scrubs {C.get('video.scrub',0)}  mute {C.get('muteButton.muted',0)} unmute {C.get('muteButton.unmuted',0)}  fullscreen {C.get('video.rotatedToFullscreen',0)}")
    print(f"  live: on {C.get('liveSwitch.turnedOn',0)} off {C.get('liveSwitch.turnedOff',0)}  plays by tap {C.get('livePlay.tap',0)} auto {C.get('livePlay.auto',0)}")
    for m in ("videos","photos"):
        print(f"  seconds in {m}: {C.get(f'secondsIn.{m}',0)}   filters turned on: " + "  ".join(f"{k.split('.')[-1]}={n}" for k,n in C.items() if k.startswith(f"filterOn.{m}."))
              + "   turned off: " + "  ".join(f"{k.split('.')[-1]}={n}" for k,n in C.items() if k.startswith(f"filterOff.{m}."))
              + "   sort changed: " + "  ".join(f"{k.split('.')[-1]}={n}" for k,n in C.items() if k.startswith(f"sortChanged.{m}.")))
    print(f"  share sheet opened: videos {C.get('shareSheetOpened.videos',0)} photos {C.get('shareSheetOpened.photos',0)}   (finished on a target = action.<mode>.share above)")
    print(f"  network changes {C.get('networkChanges',0)}   audio route changes {C.get('audioRouteChanges',0)}")
    print()

    print("Duo and devices")
    def schema_ge(r, n):
        try: return int(r.get("schema") or 0) >= n
        except (TypeError, ValueError): return False
    D = [r for r in S if schema_ge(r, 4)]   # only sessions whose record carries pose data
    if not D:
        print("  no schema 4+ sessions this month\n")
    else:
        DC = collections.Counter()
        for r in D: DC.update(r["counts"])
        PC = collections.Counter()
        for r in D: PC.update(r["poseCounts"])
        DF = collections.defaultdict(collections.Counter)
        for r in D:
            for k, v in r["facts"].items(): DF[k][v] += 1
        POSES = ("1V", "1H", "tent", "3", "4", "5", "6", "splitL", "splitR")
        # `phone` is a real pose (a regular iPhone's whole session), but
        # it is never a twin suffix — `bump` never writes `<key>@phone`
        # — so it stays out of `POSES` itself and out of `by_pose`'s own
        # twin lookup below. `POSES_WITH_PHONE` adds it back only for
        # the session-share/minutes lines, which read `secondsInPose.*`
        # directly rather than a twin.
        POSES_WITH_PHONE = ("phone",) + POSES
        # The remainder after subtracting every known twin — the base
        # key itself is never incremented a second time for the twin,
        # so this is the only way to recover it. This is NOT the
        # regular-iPhone share: on the Duo, any event that bumps before
        # `poseReported` has ever fired once also gets no twin (there
        # is no `poseNow` yet — see `Usage.bump`'s own doc comment), so
        # this remainder mixes those Duo events in with real `phone`
        # sessions. Labelled `untagged`, not `phone`.
        def by_pose(key):
            twins = {p: PC.get(f"{key}@{p}", 0) for p in POSES}
            return {"untagged": DC.get(key, 0) - sum(twins.values()), **twins}
        ro = DF.get("runsOn", {}); t = sum(ro.values())
        if t: print("  runsOn: " + "  ".join(f"{k}={pct(n,t)}" for k, n in ro.most_common()))
        foldableN = DF.get("foldable", {}).get("1", 0)
        print(f"  Duo sessions (foldable=1): {foldableN}/{len(D)} ({pct(foldableN, len(D))})")
        poseSessions = collections.Counter(); poseMinutes = collections.defaultdict(float)
        for r in D:
            for p in POSES_WITH_PHONE:
                secs = r["counts"].get(f"secondsInPose.{p}", 0)
                if secs: poseSessions[p] += 1; poseMinutes[p] += secs / 60
        print("  pose share of sessions: " + "  ".join(f"{p}={pct(poseSessions.get(p,0), len(D))}" for p in POSES_WITH_PHONE))
        print("  pose minutes: " + "  ".join(f"{p}={poseMinutes.get(p,0):.0f}" for p in POSES_WITH_PHONE))
        transitions = collections.Counter({k[len("poseChange."):]: n for k, n in DC.items() if k.startswith("poseChange.")})
        if transitions: print("  top transitions: " + "  ".join(f"{k}={n}" for k, n in transitions.most_common(12)))
        nextBtn, prevBtn = DC.get("laptopPager.next", 0), DC.get("laptopPager.previous", 0)
        swipes6 = PC.get("swipes.videos@6", 0)
        moves6 = nextBtn + prevBtn + swipes6
        afterByButton = sum(n for k, n in DC.items() if k.startswith("afterDeleteByButton."))
        print(f"  pose 6 moves: next={nextBtn} previous={prevBtn} swipes={swipes6}   button share {pct(nextBtn+prevBtn, moves6)}   after-delete windows closed by a button: {afterByButton}")
        dayTaps, weekTaps, scrolls = DC.get("duoGrid.tap.day", 0), DC.get("duoGrid.tap.week", 0), DC.get("duoGrid.scroll", 0)
        postsSeen4 = PC.get("postsSeen.videos@4", 0)
        print(f"  book grid: day taps={dayTaps} week taps={weekTaps} scrolls={scrolls}   taps per post seen (pose 4): " + (f"{(dayTaps+weekTaps)/postsSeen4:.2f}" if postsSeen4 else "–"))
        # A session used Split View if it has split seconds or a change
        # into a split pose.
        def has_pose(r, p): return bool(r["counts"].get(f"secondsInPose.{p}")) or any(k.startswith("poseChange.") and k.endswith(f".{p}") for k in r["counts"])
        leftSessions = sum(1 for r in D if has_pose(r, "splitL"))
        rightSessions = sum(1 for r in D if has_pose(r, "splitR"))
        splitSessions = sum(1 for r in D if has_pose(r, "splitL") or has_pose(r, "splitR"))
        print(f"  Split View: sessions={splitSessions}   left={leftSessions} ({poseMinutes.get('splitL',0):.0f} min)   right={rightSessions} ({poseMinutes.get('splitR',0):.0f} min)")
        msOpened = by_pose("modeSwitcherOpened")
        print("  switcher opens by pose: " + "  ".join(f"{p}={n}" for p, n in msOpened.items() if n))
        msCancelled = by_pose("modeSwitcherCancelled")
        if sum(msCancelled.values()): print("    cancelled (same tab) by pose: " + "  ".join(f"{p}={n}" for p, n in msCancelled.items() if n))
        fsTotal = DC.get("video.rotatedToFullscreen", 0)
        # `video.rotatedToFullscreenIn.<pose>` is its own dedicated bump
        # (not a `@`-suffixed twin), written for Duo shapes only — a
        # regular iPhone's share is the total itself.
        fsByPose = {p: DC.get(f"video.rotatedToFullscreenIn.{p}", 0) for p in POSES}
        print(f"  fullscreen (sideways) total={fsTotal}   " + "  ".join(f"{p}={n}" for p, n in fsByPose.items() if n))
        # Fold playback: whether a video kept playing across a fold/
        # unfold, and, when it stopped, how long until it played again.
        fp = {k[len("foldPlayback."):]: n for k, n in DC.items() if k.startswith("foldPlayback.")}
        if fp:
            kept = sum(n for k, n in fp.items() if k.endswith(".kept"))
            stopped = sum(n for k, n in fp.items() if k.endswith(".stopped"))
            print(f"  fold playback: kept={kept} stopped={stopped} ({pct(kept, kept+stopped)} kept)   " + "  ".join(f"{k}={n}" for k, n in sorted(fp.items(), key=lambda kv: -kv[1])[:12]))
            rb = {k[len("foldResumeSeconds."):]: n for k, n in DC.items() if k.startswith("foldResumeSeconds.")}
            # Buckets start at 2 s: `stopped` above is itself decided 1 s
            # after the fold, so every bucket here is measured from the
            # fold too, one past that 1 s mark — see `ANALYTICS_DOC.md`.
            # `left` is a measurement cut short (swipe away, page gone,
            # app backgrounded) rather than one that ran to an outcome.
            # These five buckets add up to `stopped` above.
            if rb: print("    resume time (of the ones that stopped): " + "  ".join(f"{b}={rb.get(b,0)}" for b in ("lt2", "lt5", "ge5", "never", "left") if rb.get(b, 0)))
        # Start pose: the shape each session began in, and session
        # length by that start pose (from the existing `sessionSeconds`).
        startPoseN = collections.Counter(); startPoseMinutes = collections.defaultdict(float)
        for r in D:
            sp = r["facts"].get("startPose")
            if not sp: continue
            secsSession = r.get("sessionSeconds")
            if not isinstance(secsSession, int):
                v = r["facts"].get("sessionSeconds")
                secsSession = int(v) if v and v.lstrip("-").isdigit() else 0
            startPoseN[sp] += 1; startPoseMinutes[sp] += secsSession / 60
        if startPoseN:
            print("  start pose: " + "  ".join(f"{p}={n} ({pct(n, sum(startPoseN.values()))}, avg {startPoseMinutes[p]/n:.1f} min)" for p, n in startPoseN.most_common()))
        latestD = {}
        for r in sorted(D, key=lambda r: r["startedAt"] or ""): latestD[r["install"]] = r
        regularLatest = [r for r in latestD.values() if r["facts"].get("foldable") == "0" and r["facts"].get("runsOn") == "iPhone"]
        lh = sum(1 for r in regularLatest if r["facts"].get("leftHandedSetting") == "1")
        print(f"  left-handed (regular iPhones, latest session): {lh}/{len(regularLatest)} ({pct(lh, len(regularLatest))})   setting changes this month: {DC.get('setting.leftHandedControls', 0)}")
        iPadCompat = sum(1 for r in latestD.values() if r["facts"].get("runsOn") == "iPadCompat")
        print(f"  iPads in compatibility mode: {iPadCompat}/{len(latestD)} ({pct(iPadCompat, len(latestD))})")
        print()

    print("Paywall and plans")
    SENT = [r for r in S if "entitlement" in r["facts"]]
    skippedOld = len(S) - len(SENT)
    if skippedOld: print(f"  ({skippedOld} session{'s' if skippedOld != 1 else ''} skipped: no entitlement fact, pre-1.1)")
    if not SENT:
        print("  n/a (no sessions yet)\n")
    else:
        byInstall = collections.defaultdict(list)
        for r in SENT: byInstall[r["install"]].append(r)
        PRODUCTS, SOURCES = ("monthly", "lifetime"), ("keep", "unkeep", "delete", "share", "album", "shrink", "emptyBin", "settings", "onboarding", "onboardingEnd", "eachOpen", "hardGate", "hardReplay")
        def hasCount(rs, key): return any(r["counts"].get(key, 0) > 0 for r in rs)
        def hasPrefix(rs, prefix): return any(k.startswith(prefix) and v > 0 for r in rs for k, v in r["counts"].items())
        def hasPurchaseSuccess(rs): return any(k.startswith("purchase.") and k.endswith(".success") and v > 0 for r in rs for k, v in r["counts"].items())
        def factInt(rs, key):
            for r in rs:
                v = r["facts"].get(key)
                if v is not None and v.lstrip("-").isdigit(): return int(v)
            return None

        # 1. Funnel per install.
        nInst = len(byInstall)
        scrolled = scrolled_installs(byInstall)
        sawPaywall = sum(1 for rs in byInstall.values() if hasPrefix(rs, "paywall.shown."))
        boughtMonthly = sum(1 for rs in byInstall.values() if monthly_paid_install(rs))
        trialOnly = sum(1 for rs in byInstall.values() if monthly_trial_only_install(rs))
        boughtLifetime = sum(1 for rs in byInstall.values() if hasCount(rs, "purchase.lifetime.success"))
        earlyBuyers = sum(1 for rs in byInstall.values() if any(r["facts"].get("entitlement") == "legacy" or r["facts"].get("entitlementAtOpen") == "legacy" for r in rs))
        successByProduct = {p: C.get(f"purchase.{p}.success", 0) for p in PRODUCTS}
        print(f"  installs with plan data: {nInst}   scrolled: {scrolled} ({pct(scrolled, nInst)})   saw the paywall: {sawPaywall} ({pct(sawPaywall, nInst)})")
        print(f"  bought monthly: {boughtMonthly} installs ({successByProduct['monthly']} purchase events)   bought lifetime: {boughtLifetime} installs ({successByProduct['lifetime']} purchase events)   early buyers (legacy): {earlyBuyers}")
        print(f"  started a monthly trial, not charged yet: {trialOnly} installs (bought monthly counts a real charge, firstPaid.monthly, not a trial start)")

        startedPurchase = sum(1 for rs in byInstall.values() if any(k.startswith("purchase.") and k.endswith(".started") and v > 0 for r in rs for k, v in r["counts"].items()))
        print(f"  started a purchase: {startedPurchase} installs ({pct(startedPurchase, sawPaywall)} of those who saw the paywall)")

        # 2. Scroll-only installs: every session none/unknown, never a purchase success.
        def scrollOnly(rs): return all(r["facts"].get("entitlement") in ("none", "unknown") for r in rs) and not hasPurchaseSuccess(rs)
        soGroups = [rs for rs in byInstall.values() if scrollOnly(rs)]
        soLens = sorted(len(rs) for rs in soGroups)
        soSawPaywall = sum(1 for rs in soGroups if hasPrefix(rs, "paywall.shown."))
        print(f"  scroll-only installs: {len(soGroups)}   sessions per install: median {soLens[len(soLens)//2] if soLens else 0} max {soLens[-1] if soLens else 0}   saw the paywall: {soSawPaywall}   never saw it: {len(soGroups) - soSawPaywall}")

        # 3. Monthly/trial -> lifetime upgrades.
        def upgraded(rs):
            sawMonthlyOrTrial = False
            for r in sorted(rs, key=lambda r: r["startedAt"] or ""):
                ent = r["facts"].get("entitlement")
                if sawMonthlyOrTrial and (r["counts"].get("purchase.lifetime.success", 0) > 0 or ent == "lifetime"): return True
                if ent in ("monthly", "trial"): sawMonthlyOrTrial = True
            return False
        print(f"  monthly/trial -> lifetime upgrades: {sum(1 for rs in byInstall.values() if upgraded(rs))}")

        # 4. Sessions per week by plan (last 8 ISO weeks ending at the latest session day this pull has).
        sentDays = [r["day"] for r in SENT if r.get("day")]
        cols = ("none", "monthly", "lifetime", "legacy")
        if sentDays:
            monday = datetime.date.fromisoformat(max(sentDays))
            monday -= datetime.timedelta(days=monday.weekday())
            weekStarts = sorted(monday - datetime.timedelta(weeks=i) for i in range(8))
            print("  sessions per week by plan:")
            print("    " + f"{'week':10}" + "".join(f"{c:>14}" for c in cols))
            for ws in weekStarts:
                we = ws + datetime.timedelta(days=6)
                iso = ws.isocalendar()
                wc = collections.Counter()
                for r in SENT:
                    d = r.get("day")
                    if not d: continue
                    try: rd = datetime.date.fromisoformat(d)
                    except ValueError: continue
                    if ws <= rd <= we:
                        plan = r["facts"].get("entitlementAtOpen") or r["facts"].get("entitlement")
                        if plan in cols: wc[plan] += 1
                label = f"{iso[0]}-W{iso[1]:02d}"
                print("    " + f"{label:10}" + "".join(f"{wc.get(c,0):>14}" for c in cols))
        else:
            print("  sessions per week by plan: n/a (no sessions yet)")

        # 5. Paywall seen but never bought, vs. purchased, by days since install.
        buckets = ("0", "1", "2-3", "4-7", "8-14", "15+")
        def bucket(n):
            if n <= 1: return str(n)
            if n <= 3: return "2-3"
            if n <= 7: return "4-7"
            if n <= 14: return "8-14"
            return "15+"
        neverBought, bought = collections.Counter(), collections.Counter()
        for rs in byInstall.values():
            if hasPurchaseSuccess(rs):
                d = factInt(rs, "daysToFirst.purchase")
                if d is not None: bought[bucket(d)] += 1
            else:
                d = factInt(rs, "daysToFirst.paywall")
                if d is not None: neverBought[bucket(d)] += 1
        if sum(neverBought.values()) + sum(bought.values()):
            print("  days from install to first paywall (never bought) and to first purchase (bought):")
            print("    " + f"{'days':16}" + "".join(f"{b:>8}" for b in buckets))
            print("    " + f"{'never bought':16}" + "".join(f"{neverBought.get(b,0):>8}" for b in buckets))
            print("    " + f"{'bought':16}" + "".join(f"{bought.get(b,0):>8}" for b in buckets))
        else:
            print("  days from install to first paywall/purchase: n/a (no sessions yet)")

        # 6. Paywall funnel per source.
        shown = {s: C.get(f"paywall.shown.{s}", 0) for s in SOURCES}
        boughtBySource, boughtBySourceProduct = collections.Counter(), collections.defaultdict(dict)
        for p in PRODUCTS:
            for s in SOURCES:
                n = C.get(f"purchase.{p}.from.{s}", 0)
                if n: boughtBySource[s] += n; boughtBySourceProduct[s][p] = n
        if sum(shown.values()):
            print("  paywall funnel by source:")
            for s, n in sorted(shown.items(), key=lambda kv: -kv[1]):
                if not n and not boughtBySource.get(s): continue
                b = boughtBySource.get(s, 0)
                br = "  ".join(f"{p}={c}" for p, c in boughtBySourceProduct.get(s, {}).items())
                print(f"    {s:10} shown={n:<5} bought={b} ({pct(b, n)})" + (f"   {br}" if br else ""))
            print(f"  {TWO_MOMENTS_LINE}")
        else:
            print("  paywall funnel by source: n/a (no sessions yet)")
        pwBefore = [int(r["facts"]["postsSeenBeforeFirstPaywall"]) for r in SENT if r["facts"].get("postsSeenBeforeFirstPaywall", "").lstrip("-").isdigit()]
        afterDismiss = "  ".join(f"postsSeenAfterPaywallDismiss.{m}={C.get(f'postsSeenAfterPaywallDismiss.{m}', 0)}" for m in ("videos", "photos"))
        print(f"  posts seen before first paywall (locked sessions): median {sorted(pwBefore)[len(pwBefore)//2] if pwBefore else '–'} (n={len(pwBefore)})   dismissed {C.get('paywall.dismissed',0)}   reopened {C.get('paywall.reopened',0)}   {afterDismiss}")

        # 6b. Paywall time. `paywall.seconds.<k>` is a whole-second total per
        # session; `paywall.timedClose.<k>` counts the timed visits behind it.
        # Average = seconds sum / timedClose sum. Per-session range = that
        # session's seconds / its timedClose. Over S, so --channel applies.
        PW = (("dismissed", "before close"), ("purchased", "before buy"), ("restored", "before restore"), ("unlockedElsewhere", "before unlock elsewhere"),
              ("leftApp", "before leaving the app"), ("leftApp.viaLink", "before leaving via a link"))
        def _tc(r, k): return r["counts"].get("paywall.timedClose." + k.replace("leftApp.viaLink", "viaLink"), 0)
        timeRows = {k: [(r["counts"]["paywall.seconds." + k], _tc(r, k)) for r in S if "paywall.seconds." + k in r["counts"]] for k, _ in PW}
        if any(timeRows.values()):
            print("  paywall time (seconds on screen):")
            for k, label in PW:
                rows = timeRows[k]
                secs, n = sum(a for a, _ in rows), sum(b for _, b in rows)
                if not rows: continue
                print(f"    average {label:26} {secs / n:.1f} s   ({secs} s over {n} legs, {len(rows)} sessions)" if n else f"    average {label:26} n/a (no timed legs)")
            buckets = [("under 3 s", 0, 3), ("3-10 s", 3, 10), ("10-30 s", 10, 30), ("30-60 s", 30, 60), ("over 60 s", 60, float("inf"))]
            print("    per-session range (a session's seconds / its timed legs; a session with 2+ legs is averaged):")
            for k, label in PW:
                per = [a / b for a, b in timeRows[k] if b]
                if not per: continue
                cells = "  ".join(f"{name}={sum(1 for x in per if lo <= x < hi)}" for name, lo, hi in buckets)
                print(f"      {label:26} {cells}   (n={len(per)} sessions)")
            vl = {k.split("paywall.leftApp.viaLink.")[1]: v for k, v in C.items() if k.startswith("paywall.leftApp.viaLink.")}
            if vl: print("    left via a link: " + "  ".join(f"{n}={c}" for n, c in sorted(vl.items())))
            print(f"    restored visits: {C.get('paywall.timedClose.restored', 0)}   unlocked elsewhere: {C.get('paywall.timedClose.unlockedElsewhere', 0)}")
            print(f"    a leave and return splits one visit into two legs; returned-to legs: {C.get('paywall.returnedTo', 0)}")
        else:
            print("  paywall time: n/a (no sessions with paywall seconds yet)")
        print(f"  paywall returned to (came back to a paywall still up): {C.get('paywall.returnedTo', 0)}   lifetime bought by paid monthly subscribers: {C.get('purchase.lifetime.fromMonthly', 0)}   lifetime bought during trial: {C.get('purchase.lifetime.fromTrial', 0)}   tapped cancel-monthly in the upgrade prompt: {C.get('paywall.upgradePrompt.cancelTapped', 0)}   paywall Try again taps: {C.get('paywall.link.tryAgain', 0)}")

        # 7. Cancellers.
        cancellers = [r for r in SENT if r["facts"].get("subscription.autoRenew") == "false"]
        ages = [int(r["facts"]["subscription.ageDays"]) for r in cancellers if r["facts"].get("subscription.ageDays", "").lstrip("-").isdigit()]
        if cancellers:
            print(f"  cancellers (autoRenew=false): {len(cancellers)} sessions   subscription age in days: median {sorted(ages)[len(ages)//2] if ages else '–'}  max {max(ages) if ages else '–'}")
        else:
            print("  cancellers (autoRenew=false): n/a (no sessions yet)")
        print()

    if a.channel == "appStore": print_apple_ads(S, C)
    print("Health")
    print(f"  photo load failed {C.get('photoLoadFailedCount',0)}   video load failed {C.get('videoLoadFailedCount',0)}   slow downloads {C.get('slowDownloadCount',0)}   "
          f"stalls>250ms {sum(fnums('mainThreadStallsOver250ms'))}   ended by: " + "  ".join(f"{v}={n}" for v,n in F['endReason'].most_common()))
    cold = sum(1 for r in S if r["coldStart"]); print(f"  cold opens {cold} / {len(S)}")
    sch = collections.Counter(str(r.get("schema")) for r in S); print("  schema versions " + "  ".join(f"{k}={n}" for k, n in sch.most_common()))
    # Finds counts this script never names, so a new key is never silently dropped.
    named = set()
    import re as _re
    src = open(__file__).read()
    for lit in _re.findall(r"""C\.get\(f?['"]([^'"]+)['"]""", src): named.add(_re.sub(r"\{[^}]*\}", "*", lit))
    # Facts stored for lookups and not tabled. Their names appear in this file, so the
    # "facts not read" check below counts them as read.
    stored_only_facts = ("appleAds.adGroupId", "appleAds.claimType", "appleAds.conversionType", "appleAds.supplyPlacement",
                         "start.firstFilter", "savingsPath.prices")
    # Key families the script matches with `startswith`, instead of naming each key.
    scanned = ["setting.", "filterOn.", "filterOff.", "sortChanged.", "shareTarget", "shareTargetRaw.", "shareKind.", "shrink.originalKept.", "notificationTap.", "deleted.videos.res.", "deleted.photos.res.", "video.served.", "daysToFirst.", "settingsLink.", "tip.tapped.", "tip.outcome.", "tip.unavailable.", "bin.restore.",
               "secondsInPose.", "poseChange.", "afterDeleteByButton.", "video.rotatedToFullscreenIn.", "laptopPager.", "duoGrid.", "foldPlayback.", "foldResumeSeconds."]
    # `paywall.seconds.`, `paywall.timedClose.` and `paywall.leftApp` were prefixes here. They are
    # exact families now (EXACT_FAMILIES), with every name the app writes in ONBOARDING_KEY_PATTERNS.
    # The new onboarding families and the exact families (EXACT_FAMILIES): exact names only
    # (ONBOARDING_KEY_PATTERNS), never a wildcard or a prefix. See count_is_read().
    unread = sorted(k for k in C if not count_is_read(k, named, scanned))
    if unread: print("  counts not read by this script: " + "  ".join(f"{k}={C[k]}" for k in unread))
    # Lists the facts whose names do not appear in this file. A name
    # anywhere in the file counts as read.
    mentioned = set(_re.findall(r"""['"]([A-Za-z][A-Za-z0-9._]*)['"]""", src))
    mentioned.update(stored_only_facts)
    unreadFacts = sorted(k for k in F if not fact_is_exempt(k)
                         and (k not in mentioned or k.startswith("daysToFirst.")))
    if unreadFacts: print("  facts not read by this script: " + "  ".join(unreadFacts))
    # The onboarding change block (analytics list section 7), an addition after every older line.
    print()
    print_onboarding_change(onboardingS, report_asof(a.month), flow1_cut(pull_start(a.since, a.month)), onboardingScope, a.month)
    print_first_paywall_funnel(onboardingS, *funnel_asof(a.month))
    for line in start_path_lines(startS, report_asof(a.month), pull_start(a.since, a.month)): print(line)
    for line in new_b_lines(startS, report_asof(a.month), pull_start(a.since, a.month), *funnel_asof(a.month)): print(line)
    for line in savings_path_lines(startS, report_asof(a.month), pull_start(a.since, a.month)): print(line)
    for line in install_kind_lines(startS, pull_start(a.since, a.month)): print(line)

if __name__ == "__main__":
    main()
    # The usage dashboard is a private page. Only the maintainer can open it.
    # Set CLOUDFULL_DASHBOARD_URL to use a different page.
    dashboard = os.environ.get("CLOUDFULL_DASHBOARD_URL", "https://claude.ai/artifact/TME9cPtKC82fhePavDVhTJ")
    print(f"\nReminder: update the usage dashboard with these numbers: {dashboard}")
