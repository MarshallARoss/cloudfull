#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Builds the Cloudfull usage dashboard HTML page from one data pull, so
every number on the page agrees with every other number -- and with
scripts/usage_report.py's own text report, which it reuses for every
definition (actions, shrink funnel, after-delete windows, reminder funnel,
bin empties, bytes freed, first-deal timing, health).

Usage:
  CLOUDFULL_TEAM_ID=... python3 scripts/usage_dashboard.py --out ~/Desktop/usage-dashboard.html
  CLOUDFULL_TEAM_ID=... python3 scripts/usage_dashboard.py --env production --month 2026-10 --channel appStore --out ~/Desktop/usage-dashboard.html
  python3 scripts/usage_dashboard.py --from-json ~/Desktop/usage-pull.json --month 2026-10 --out ~/Desktop/usage-dashboard.html   # offline, no cktool call
  CLOUDFULL_TEAM_ID=... python3 scripts/usage_dashboard.py --dump-json ~/Desktop/usage-pull.json --out ~/Desktop/usage-dashboard.html   # save the pull for later --from-json runs

This script never hand-types a number onto the page. Every tile, bar,
funnel, and table cell is computed from the same list of session dicts
(`S`). Before the page is written, the script also runs
scripts/usage_report.py's own main() over that exact same session list
(by swapping in its fetch() so it never hits the network) and compares
its printed totals -- phones/sessions, the Q1 action lines, the shrink
funnel, and the bytes-freed total -- against the page's own numbers.
That is a real cross-check between two independently written scripts,
not just two code paths in this file re-deriving the same sum; the
script exits loudly if the two disagree about the same data, instead of
writing a page nobody can trust.

When --channel appStore is in effect (the default), a TestFlight tester
who later installs the real App Store build keeps the same installId,
so a plain per-session channel filter lets them leak onto the page. The
script instead pulls every month from APP_STORE_LAUNCH (or --launch)
through --month and drops an install -- not just a session -- the moment
any of its sessions in that whole pull was not an appStore session, or
any of its appStore sessions claims to be older than launch day allows.
"""
import argparse, collections, contextlib, datetime, html as html_mod, io, json, os, re, sys

# The day Cloudfull went live on the App Store. An install whose own
# appStore sessions claim to predate this (allowing a day of time-zone
# slack) was not a real customer for that whole stretch -- see
# determine_surviving_installs().
APP_STORE_LAUNCH = "2026-10-29"


def parse_args():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--env", default="production", choices=["development", "production"])
    ap.add_argument("--channel", default="appStore", choices=["appStore", "testFlight", "unknown", "all"],
                     help="Only sessions whose installChannel fact has this value. 'all' disables the filter.")
    ap.add_argument("--month", default=datetime.date.today().strftime("%Y-%m"), help="YYYY-MM")
    ap.add_argument("--launch", default=APP_STORE_LAUNCH, help="YYYY-MM-DD. Used only with --channel appStore.")
    ap.add_argument("--out", required=True, help="Where to write the HTML page.")
    ap.add_argument("--from-json", help="Read session dicts from this file instead of calling cktool (offline).")
    ap.add_argument("--dump-json", help="Save the pulled session dicts to this file.")
    ap.add_argument("--sources-from-json", help="Offline test: a JSON file {\"downloads\": [report text], \"purchases\": [report text]} read instead of calling Apple for the sources section.")
    return ap.parse_args()


ARGS = parse_args()

# usage_report.py sys.exit()s at import time if CLOUDFULL_TEAM_ID is unset --
# fine when we are about to hit the network, but it would needlessly block
# an offline --from-json run (which never calls fetch()) from even importing
# device_name()/pct()/avg(). Guard the real requirement ourselves, first.
if not ARGS.from_json and not os.environ.get("CLOUDFULL_TEAM_ID") and not os.environ.get("CLOUDKIT_KEY_ID"):
    sys.exit("Set CLOUDFULL_TEAM_ID (cktool on a Mac) or CLOUDKIT_KEY_ID + CLOUDKIT_KEY_PATH (server-to-server key).")
os.environ.setdefault("CLOUDFULL_TEAM_ID", "OFFLINE-FROM-JSON")

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import usage_report  # noqa: E402  (must come after the TEAM_ID guard above)
import appstore_sources  # noqa: E402  (where-downloads-come-from section -- Apple's own numbers, read-only)
import sales_report  # noqa: E402  (money banner -- App Store Connect, independent of the CloudKit usage pull above)

def esc(s):
    return html_mod.escape(str(s))

CHANNEL_LABEL = {
    "appStore": "App Store customers only",
    "testFlight": "TestFlight testers only",
    "unknown": "Install channel unknown",
    "all": "Every install channel",
}
CHANNEL_INTRO = {
    "appStore": "Only real App Store downloads. TestFlight, App Review, and the owner's debug builds are left out.",
    "testFlight": "Only TestFlight builds. App Store customers and the owner's debug builds are left out.",
    "unknown": "Only sessions whose install channel could not be determined.",
    "all": "Every install channel -- App Store, TestFlight, and unknown -- combined.",
}
CHANNEL_SAMPLE_WORD = {
    "appStore": "App Store",
    "testFlight": "TestFlight",
    "unknown": "install-channel-unknown",
    "all": "",
}

# Value -> display label for the small set of enum facts the Q2 panel
# shows. Anything not listed falls through to humanize().
SPECIAL_LABELS = {
    "iPhone": "iPhone", "iPadCompat": "iPad (compatibility mode)", "mac": "Mac", "other": "Other",
    "videos": "Videos", "photos": "Photos",
}


def humanize(v):
    """Turns a raw camelCase/boolean fact value into a short display label.
    Leaves acronyms and already-cased tokens (XL, US, iPhone) alone."""
    if v is None or v == "":
        return "None"
    if v in SPECIAL_LABELS:
        return SPECIAL_LABELS[v]
    if v in ("0", "1"):
        return {"0": "off", "1": "on"}[v]
    spaced = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", " ", v)
    if spaced == v:
        # No camelCase boundary found -- either a plain lowercase word
        # ("random") or an acronym/mixed token ("XL", "US"). Only the
        # former should be capitalized; leave the rest untouched.
        return v[0].upper() + v[1:] if v.islower() else v
    words = spaced.split()
    return " ".join([words[0][0].upper() + words[0][1:]] + [w.lower() for w in words[1:]])


def gb(b):
    return f"{b / 1e9:.2f} GB"


def largest_remainder_pcts(counts, total):
    """Rounds each count's share of `total` to a whole percent so the
    parts sum to exactly 100 (the largest-remainder / Hamilton method),
    instead of rounding each one separately with usage_report.pct(),
    which can drift a point or two off 100 once several parts are shown
    side by side. Returns one int per entry in `counts`, same order."""
    if not total:
        return [0] * len(counts)
    raw = [100 * c / total for c in counts]
    floors = [int(r) for r in raw]
    remainder = 100 - sum(floors)
    order = sorted(range(len(counts)), key=lambda i: raw[i] - floors[i], reverse=True)
    out = list(floors)
    for i in order[:remainder]:
        out[i] += 1
    return out


def month_name(month):
    y, m = int(month[:4]), int(month[5:7])
    return datetime.date(y, m, 1).strftime("%B %Y")


def render_dist(counter, label_fn=None, top_n=8):
    """"<b>62%</b> On this date · 38% None" -- most-common value bold, the
    rest in order, every label escaped."""
    label_fn = label_fn or (lambda v: v if v not in (None, "") else "None")
    total = sum(counter.values())
    if not total:
        return "<b>–</b>"
    parts = []
    for i, (v, n) in enumerate(counter.most_common(top_n)):
        p = usage_report.pct(n, total)
        lbl = esc(label_fn(v))
        parts.append(f"<b>{p}</b> {lbl}" if i == 0 else f"{p} {lbl}")
    return " · ".join(parts)


# ---------------------------------------------------------------------------
# Data loading and filtering -- the one data pull everything else reads from.
# ---------------------------------------------------------------------------

def month_range(launch_date, month):
    """Every "YYYY-MM" from the launch month through `month`, inclusive.
    If `launch_date` falls after `month` (viewing a month before launch),
    there is no real range -- just `month` itself."""
    ly, lm = int(launch_date[:4]), int(launch_date[5:7])
    ty, tm = int(month[:4]), int(month[5:7])
    y, m = (ly, lm) if (ly, lm) <= (ty, tm) else (ty, tm)
    months = []
    while (y, m) <= (ty, tm):
        months.append(f"{y:04d}-{m:02d}")
        y, m = (y + 1, 1) if m == 12 else (y, m + 1)
    return months


def load_sessions(args):
    if args.from_json:
        with open(args.from_json, "r", encoding="utf-8") as f:
            raw = json.load(f)
    elif args.channel == "appStore":
        # The per-install tester rule (see determine_surviving_installs)
        # needs every session an install has ever made, not just this
        # month's -- a tester's install can look spotless in isolation
        # in the one month we would otherwise have pulled.
        raw = []
        for m in month_range(args.launch, args.month):
            raw.extend(usage_report.fetch(args.env, m))
    else:
        raw = usage_report.fetch(args.env, args.month)
    if args.dump_json:
        with open(args.dump_json, "w", encoding="utf-8") as f:
            json.dump(raw, f, indent=2)
    return raw


def days_since_launch(day, launch_date):
    """Whole days from `launch_date` to a session's `day` (YYYY-MM-DD).
    None if `day` is missing, blank, or not a real date (a malformed
    pull record should never crash this, just fail to vote either way)."""
    if not day:
        return None
    try:
        return (datetime.date.fromisoformat(day) - datetime.date.fromisoformat(launch_date)).days
    except ValueError:
        return None


def tester_reason(sessions, launch_date):
    """None if this install's sessions, taken over the whole pull, look
    like a real App Store customer. Otherwise the reason to drop it:
    - "predates launch": one of its own appStore sessions claims a
      daysSinceInstall further back than launch day allows (plus a
      day of time-zone slack) -- the install existed before the App
      Store build did, so it was not using the App Store build then.
    - "non-appStore session": at least one of its sessions in the pull
      was not installChannel appStore at all (TestFlight, unknown, or
      the fact missing entirely)."""
    predates_launch = False
    has_non_app_store = False
    for r in sessions:
        if r.get("effectiveChannel", r["facts"].get("installChannel")) != "appStore":
            has_non_app_store = True
            continue
        dsi = r.get("daysSinceInstall")
        if not isinstance(dsi, int):
            continue
        elapsed = days_since_launch(r.get("day"), launch_date)
        if elapsed is None:
            continue
        if dsi > elapsed + 1:
            predates_launch = True
    if predates_launch:
        return "predates launch"
    if has_non_app_store:
        return "non-appStore session"
    return None


def determine_surviving_installs(raw, launch_date):
    """Applies the per-install tester rule over the WHOLE pull (every
    month from launch through the target month), not just the month
    being displayed. Returns (surviving install ids, [reason per
    dropped install worth reporting]).

    Every dropped install is excluded from `survivors` -- that part has
    to look at the whole pull regardless of whether the install ever
    had an appStore session. But an install with no appStore session
    anywhere in the pull (plain TestFlight/dev noise) was never a
    candidate to leak onto an App Store page in the first place, so it
    is left out of the reported reasons -- those are for the installs
    that could actually have been mistaken for a real customer."""
    by_install = collections.defaultdict(list)
    for r in raw:
        by_install[r["install"]].append(r)
    survivors, dropped = set(), []
    for install, sessions in by_install.items():
        reason = tester_reason(sessions, launch_date)
        if reason is None:
            survivors.add(install)
            continue
        if any(r.get("effectiveChannel", r["facts"].get("installChannel")) == "appStore" for r in sessions):
            dropped.append(reason)
    return survivors, dropped


def print_dropped(dropped):
    """stdout only, never the page, and never an install id -- just how
    many installs the tester rule dropped and why."""
    if not dropped:
        return
    n = len(dropped)
    reasons = collections.Counter(dropped)
    if len(reasons) == 1:
        why = next(iter(reasons))
    else:
        why = ", ".join(f"{cnt} {reason}" for reason, cnt in reasons.most_common())
    print(f"dropped {n} install{'s' if n != 1 else ''}: {why}")


def filter_sessions(raw, args):
    month, channel = args.month, args.channel
    usage_report.tag_channels(raw)   # effective channel per session, over the whole pull
    S_month = [r for r in raw if r["day"].startswith(month)]
    if channel == "appStore":
        survivors, dropped = determine_surviving_installs(raw, args.launch)
        print_dropped(dropped)
        S = [r for r in S_month if r["install"] in survivors]
    elif channel != "all":
        S = [r for r in S_month if r["effectiveChannel"] == channel]
    else:
        S = S_month
    if not S:
        sys.exit(f"no UsageSession records for {month}" + (f" with installChannel {channel}" if channel != "all" else ""))
    # Same Duo pose-twin split usage_report.py's main() does, so a Duo
    # session's `action.videos.keep@1V` twin never double-counts a plain
    # `action.videos.keep` the dashboard reads out of `counts`.
    for r in S:
        r["poseCounts"] = {k: v for k, v in r["counts"].items() if "@" in k}
        r["counts"] = {k: v for k, v in r["counts"].items() if "@" not in k}
    return S


def compute_core(S):
    """The shared aggregates every section below reads from -- one pass
    over S, exactly as usage_report.py's main() builds them."""
    M = {}
    M["n_phones"] = len({r["install"] for r in S})
    latest = {}
    for r in sorted(S, key=lambda r: r["startedAt"] or ""):
        latest[r["install"]] = r
    M["latest"] = latest
    C = collections.Counter()
    for r in S:
        C.update(r["counts"])
    M["C"] = C
    F = collections.defaultdict(collections.Counter)
    for r in S:
        for k, v in r["facts"].items():
            F[k][v] += 1
        for k in ("country", "photoPermissionAtStart", "endReason", "daysSinceInstall"):
            if r.get(k) is not None:
                F[k][str(r[k])] += 1
    M["F"] = F

    def fnums(key):
        return [int(r["facts"][key]) for r in S if key in r["facts"] and r["facts"][key].lstrip("-").isdigit()]
    M["fnums"] = fnums
    secs = [r["sessionSeconds"] for r in S if isinstance(r.get("sessionSeconds"), int)] or fnums("sessionSeconds")
    M["secs"] = secs
    return M


ACTION_CATS = ("delete", "shrink", "keep", "share", "album")


# ---------------------------------------------------------------------------
# Money -- App Store Connect sales, completely independent of the CloudKit
# usage pull above. A failure here (missing credentials, a network error,
# Apple's API being down) never blocks or corrupts the usage page: it just
# means this one banner is left off, with a one-line reason on stdout.
# ---------------------------------------------------------------------------

def build_money(args):
    """Pulls every day's Daily Sales Summary report from launch through
    yesterday, the same way scripts/sales_report.py does, and renders the
    lifetime total plus a per-day downloads chart for the top of the page.
    Returns (html, warning); html is "" and warning is a short, key-free
    reason when ASC credentials are missing or the pull failed."""
    key_id = os.environ.get("ASC_KEY_ID")
    issuer_id = os.environ.get("ASC_ISSUER_ID")
    vendor_number = os.environ.get("ASC_VENDOR_NUMBER")
    if not (key_id and issuer_id and vendor_number):
        return "", "money banner skipped: ASC_KEY_ID / ASC_ISSUER_ID / ASC_VENDOR_NUMBER not set"
    lo = datetime.date.fromisoformat(args.launch)
    hi = datetime.date.today() - datetime.timedelta(days=1)
    if hi < lo:
        return "", None

    cache, d = {}, lo
    try:
        while d <= hi:
            raw = sales_report._fetch_report_day(key_id, issuer_id, vendor_number, d.isoformat())
            if raw is not None:
                cache[d] = sales_report._day_stats(sales_report._rows_for_sku(sales_report._parse_tsv(raw), sales_report.DEFAULT_SKU))
            elif sales_report._is_pending_day(d):
                cache[d] = None
            else:
                cache[d] = sales_report._empty_day_stats()
            d += datetime.timedelta(days=1)
    except RuntimeError as e:
        return "", f"money banner skipped: {e}"

    days = list(cache.keys())
    totals, pending = sales_report._aggregate(cache, days)
    downloads_n = sales_report._num(totals["downloads"])
    redownloads_n = sales_report._num(totals["redownloads"])
    proceeds = "  ".join(
        (f"${v:,.2f}" if c == "USD" else f"{v:,.2f} {c}") for c, v in sorted(totals["proceeds"].items())
    ) or "$0.00"

    bits = [f"{downloads_n} paid download{'s' if downloads_n != 1 else ''}"]
    if redownloads_n:
        bits.append(f"{redownloads_n} re-download{'s' if redownloads_n != 1 else ''}")
    pending_note = f" Apple has not posted {esc(pending[-1].isoformat())} yet." if pending else ""
    note = f"{' · '.join(bits)} · {lo.isoformat()} through {hi.isoformat()}.{pending_note}"

    # Per-day downloads chart. A pending day (Apple hasn't posted it) gets
    # its own bar style instead of being drawn as zero, so "no report yet"
    # is never visually confused with "zero downloads, final answer".
    day_vals = [(day, cache[day]) for day in days]
    max_n = max((sales_report._num(st["downloads"]) for _, st in day_vals if st is not None), default=0) or 1
    bars = []
    for day, st in day_vals:
        if st is None:
            bars.append(f'<div class="dbar pending" style="height:6%"><div class="dbar-n">?</div></div>')
            continue
        n = sales_report._num(st["downloads"])
        h = max(4, round(100 * n / max_n))
        bars.append(f'<div class="dbar" style="height:{h}%"><div class="dbar-n">{n}</div></div>')
    labels = "".join(f'<span>{day.day}</span>' for day, _ in day_vals)
    chart = f"""
    <div class="panel">
      <h3>Downloads per day <small style="font-weight:400;color:var(--ink-3)">{esc(lo.strftime("%b %Y"))}{" – " + esc(hi.strftime("%b %Y")) if hi.strftime("%b %Y") != lo.strftime("%b %Y") else ""}, day of month shown below each bar; "?" means Apple has not posted that day yet</small></h3>
      <div class="daychart">{''.join(bars)}</div>
      <div class="daychart-labels">{labels}</div>
    </div>"""

    html = f"""
  <section>
    <div class="tile money">
      <div class="q">Lifetime proceeds, since launch</div>
      <div class="big">{esc(proceeds)}</div>
      <div class="note">{esc(note)}</div>
    </div>
    {chart}
  </section>"""
    return html, None


# ---------------------------------------------------------------------------
# Tiles
# ---------------------------------------------------------------------------

def build_tiles(M, S):
    C = M["C"]
    deleted_b, shrunk_b, total_b = C.get("bytesFreed.byDelete", 0), C.get("bytesFreed.byShrink", 0), C.get("bytesFreed.total", 0)

    binLatest = {}
    for r in sorted(S, key=lambda r: r["startedAt"] or ""):
        if "binItemsAtEnd" in r["facts"]:
            binLatest[r["install"]] = r
    never = [r for r in binLatest.values() if int(r["facts"].get("binItemsAtEnd", "0") or 0) > 0
             and not any(x["counts"].get("bin.emptiedCount") for x in S if x["install"] == r["install"])]
    # Bytes waiting is summed only over the phones actually counted in
    # `never` below -- summing every phone with a binBytesAtEnd fact (most
    # of which DID empty the bin this month) would report more bytes than
    # the "N phones that..." sentence is about.
    never_bin_waiting = sum(int(r["facts"].get("binBytesAtEnd", "0") or 0) for r in never)
    empties = C.get("bin.emptiedCount", 0)
    saved_note = f"{gb(deleted_b)} deleted + {gb(shrunk_b)} shrunk. "
    if empties:
        saved_note += f"The bin has been emptied {empties} time{'s' if empties != 1 else ''} this month. "
    else:
        saved_note += "Nobody emptied the bin this month. "
    if never:
        saved_note += f"{gb(never_bin_waiting)} waits in the bin on {len(never)} phone{'s' if len(never) != 1 else ''} that did not empty it this month."
    else:
        saved_note += "No bytes are waiting in the bin."

    cat_totals = {cat: sum(C.get(f"action.{m}.{cat}", 0) for m in ("videos", "photos")) for cat in ACTION_CATS}
    grand = sum(cat_totals.values())
    ranked = sorted(cat_totals.items(), key=lambda kv: -kv[1])
    top_cat, _ = ranked[0]
    if grand == 0:
        action_note = "No actions recorded yet."
    else:
        # Largest-remainder rounding so these percentages add up to
        # exactly 100, instead of each one rounding independently.
        pcts = largest_remainder_pcts([n for _, n in ranked], grand)
        action_note = (
            f"{pcts[0]}% of all actions. " +
            ", ".join(f"{humanize(c)} {p}%" for (c, _), p in zip(ranked[1:], pcts[1:])) + "."
        )

    dels = C.get("action.videos.delete", 0) + C.get("action.photos.delete", 0)
    restores = C.get("bin.restore", 0)

    return f"""
  <div class="tiles">
    <div class="tile">
      <div class="q">Total space saved</div>
      <div class="big">{gb(total_b)}</div>
      <div class="note">{esc(saved_note)}</div>
    </div>
    <div class="tile">
      <div class="q">Most used action</div>
      <div class="big">{esc(humanize(top_cat)) if grand else "–"}</div>
      <div class="note">{esc(action_note)}</div>
    </div>
    <div class="tile">
      <div class="q">Bin restores</div>
      <div class="big">{restores}</div>
      <div class="note">{esc(usage_report.pct(restores, dels))} of deletes.</div>
    </div>
  </div>""", {"cat_totals": cat_totals}


# ---------------------------------------------------------------------------
# Q1 -- action bars, shrink funnel, after-delete split
# ---------------------------------------------------------------------------

def build_q1(M, S):
    C = M["C"]
    rows = []
    for cat in ACTION_CATS:
        v, p = C.get(f"action.videos.{cat}", 0), C.get(f"action.photos.{cat}", 0)
        rows.append((cat, v, p))
    rows.sort(key=lambda r: -(r[1] + r[2]))
    max_cell = max([v for _, v, p in rows] + [p for _, v, p in rows]) or 0

    bar_rows_html = []
    for cat, v, p in rows:
        wv = f"{100 * v / max_cell:.0f}" if max_cell else "0"
        wp = f"{100 * p / max_cell:.0f}" if max_cell else "0"
        bar_rows_html.append(
            f'<div class="row"><div class="label">{esc(humanize(cat))}</div>'
            f'<div class="track"><div class="bar v" style="width:{wv}%"></div><div class="bar p" style="width:{wp}%"></div></div>'
            f'<div class="num"><b class="v">{v}</b><b class="p">{p}</b></div></div>'
        )

    unknownV, unknownP = C.get("deleted.videos.sizeUnknown", 0), C.get("deleted.photos.sizeUnknown", 0)
    share_targets = {k[len("shareTarget."):]: n for k, n in C.items() if k.startswith("shareTarget.") and k != "shareTarget.cancelled"}
    top_share = max(share_targets.items(), key=lambda kv: kv[1]) if share_targets else None
    if max_cell:
        top_cat, top_v, top_p = rows[0]
        top_mode, top_n = ("videos", top_v) if top_v >= top_p else ("photos", top_p)
        note = f"Bar length uses one scale for all rows: the longest bar ({humanize(top_cat).lower()} {top_mode}, {top_n}) is 100%."
    else:
        note = "No actions recorded yet."
    if unknownV or unknownP:
        note += f" Size unknown at tap: {unknownV} videos, {unknownP} photos."
    if top_share:
        note += f" Most shares went to {esc(top_share[0])}, {top_share[1]}."

    action_bars_html = f"""
    <div class="panel">
      <div class="legend"><span class="v">Videos</span><span class="p">Photos</span></div>
      <div class="bars">
        {''.join(bar_rows_html)}
      </div>
      <p>{note}</p>
    </div>"""

    sheet = C.get("shrink.sheet", 0)
    started = C.get("action.videos.shrink", 0) + C.get("action.photos.shrink", 0)
    done = C.get("shrink.done", 0)
    failed = C.get("shrink.failed", 0)
    funnel_html = f"""
    <div class="panel">
      <h3>Shrink funnel</h3>
      <div class="funnel">
        <div class="step"><div class="n">{sheet}</div><div class="t">Opened the shrink sheet</div><div class="pct">&nbsp;</div></div>
        <div class="step"><div class="n">{started}</div><div class="t">Started a shrink</div><div class="pct">{esc(usage_report.pct(started, sheet))} of sheets opened</div></div>
        <div class="step"><div class="n">{done}</div><div class="t">Finished</div><div class="pct">{esc(usage_report.pct(done, started))} of starts</div></div>
        <div class="step"><div class="n">{failed}</div><div class="t">Failed</div><div class="pct">{esc(usage_report.pct(failed, started))} of starts</div></div>
      </div>
    </div>"""

    split_cols = []
    for m in ("videos", "photos"):
        ad = {k: C.get(f"afterDelete.{m}.{k}", 0) for k in ("back", "swipe", "stay")}
        t = sum(ad.values())
        title = f'<h3 style="margin-bottom:0">{m.capitalize()}' + (f' <small style="font-weight:400">(n={t})</small>' if t else "") + "</h3>"
        if not t:
            split_cols.append(f'<div>{title}<p style="margin-top:8px">No {m} deletes yet.</p></div>')
            continue
        stay, swipe, back = usage_report.pct(ad["stay"], t), usage_report.pct(ad["swipe"], t), usage_report.pct(ad["back"], t)

        def w(n):
            return f"{100 * n / t:.0f}"
        split_cols.append(
            f'<div>{title}<div class="stack {"vid" if m == "videos" else "pho"}" style="margin-top:8px">'
            f'<div class="a" style="width:{w(ad["stay"])}%">Stay · {stay}</div>'
            f'<div class="b" style="width:{w(ad["swipe"])}%">On · {swipe}</div>'
            f'<div class="c" style="width:{w(ad["back"])}%">Back · {back}</div>'
            f"</div></div>"
        )
    after_delete_html = f"""
    <div class="panel">
      <h3>After a delete, the next 5 seconds</h3>
      <div class="split">
        {''.join(split_cols)}
      </div>
      <p>Stay: the person stays on the next item. On: the person swipes forward to another item within 5 seconds. Back: the person goes back within 5 seconds.</p>
    </div>"""

    return f"""
  <section>
    <h2>Q1 · Which actions get used</h2>{action_bars_html}{funnel_html}{after_delete_html}
  </section>""", {
        "sheet": sheet, "cancel": C.get("shrink.cancel", 0), "started": started,
        "done": done, "failed": failed,
    }


# ---------------------------------------------------------------------------
# Q2 -- settings and device defaults
# ---------------------------------------------------------------------------

def build_q2(M, S):
    F, latest = M["F"], M["latest"]

    def row(label, small, value_html):
        small_html = f" <small>{esc(small)}</small>" if small else ""
        return f'<div class="def"><div class="k">{esc(label)}{small_html}</div><div class="v">{value_html}</div></div>'

    phone_groups = order_phone_groups(S)
    per_phone = [phone_facts(g, latest[g[0]["install"]]) for g in phone_groups]
    on_groups = [g for g, f in zip(phone_groups, per_phone) if f["reminder_on"]]
    hours = collections.Counter(latest[g[0]["install"]]["facts"].get("dailyReminderHourSetting", "?") for g in on_groups)
    hour_txt = f" · {hours.most_common(1)[0][0]}:00" if hours and hours.most_common(1)[0][0] != "?" else ""
    reminders_on = len(on_groups)
    n_phones = len(per_phone)
    reminder_html = f'<b>{reminders_on} of {n_phones}</b> phones ({usage_report.pct(reminders_on, n_phones)}){hour_txt}'

    rows = [
        row("Default tab", "Settings → Playback", render_dist(F.get("defaultTabSetting", collections.Counter()), humanize)),
        row("Open muted", None, render_dist(F.get("openMutedSetting", collections.Counter()), humanize)),
        row("Live Photos on entry", None, render_dist(F.get("liveDefaultSetting", collections.Counter()), humanize)),
        row("Daily reminder", None, reminder_html),
        row("Video sort", None, render_dist(F.get("sort.videos", collections.Counter()), humanize)),
        row("Video filters", "per session", render_dist(F.get("filters.videos", collections.Counter()), humanize)),
        row("Photo filters", "per session", render_dist(F.get("filters.photos", collections.Counter()), humanize)),
        row("Text size", None, render_dist(F.get("textSize", collections.Counter()), humanize)),
        row("Dark mode", None, render_dist(F.get("darkModeSetting", collections.Counter()), humanize)),
        row("Low Power Mode at start", None, render_dist(F.get("lowPowerAtStart", collections.Counter()), humanize)),
        row("Left-handed controls", None, render_dist(F.get("leftHandedSetting", collections.Counter()), humanize)),
        row("Runs on", None, render_dist(F.get("runsOn", collections.Counter()), humanize)),
    ]

    html = f"""
  <section>
    <h2>Q2 · Settings people have</h2>
    <div class="panel">
      <div class="defaults">
        {''.join(rows)}
      </div>
      <p>Each row counts sessions, not people, except Daily reminder, which counts phones. One phone that opens the app many times counts many sessions.</p>
    </div>
  </section>"""
    return html, {"reminders_on": reminders_on, "n_phones": n_phones}


# ---------------------------------------------------------------------------
# Reminder funnel
# ---------------------------------------------------------------------------

def build_reminder(M, S):
    C, F = M["C"], M["F"]
    y = C.get("dailyReminderAsk.firstDelete.yes", 0)
    n = C.get("dailyReminderAsk.firstDelete.notNow", 0)
    asked = y + n
    allowed = C.get("notificationPermission.allowed", 0)
    denied = C.get("notificationPermission.denied", 0)
    yes_pct = usage_report.pct(y, asked)
    ios_txt = f" · iOS allowed {allowed} of {allowed + denied}" if (allowed + denied) else ""
    fromNote = F.get("openedFromNotification", {}).get("1", 0)
    reached = C.get("onThisDateEndPage.videos.reached", 0)

    return f"""
  <section>
    <h2>Reminder · from the first delete to the end page</h2>
    <div class="panel">
      <div class="funnel">
        <div class="step"><div class="n">{asked}</div><div class="t">Asked at first delete</div><div class="pct">&nbsp;</div></div>
        <div class="step"><div class="n">{y}</div><div class="t">Said yes</div><div class="pct">{esc(yes_pct)}{esc(ios_txt)}</div></div>
        <div class="step"><div class="n">{fromNote}/{len(S)}</div><div class="t">Sessions opened from a notification</div><div class="pct">{esc(usage_report.pct(fromNote, len(S)))} of sessions</div></div>
        <div class="step"><div class="n">{reached}</div><div class="t">Reached the end page (videos)</div><div class="pct">&nbsp;</div></div>
      </div>
    </div>
  </section>"""


# ---------------------------------------------------------------------------
# Paywall -- how many installs reach the paywall and where they stop.
# Same definitions as the "Paywall and plans" block of usage_report.py:
# per INSTALL, over the sessions that carry an `entitlement` fact.
# ---------------------------------------------------------------------------

PAYWALL_PRODUCTS = ("monthly", "lifetime")
PAYWALL_SOURCES = ("keep", "unkeep", "delete", "share", "album", "shrink", "emptyBin", "settings", "onboarding", "onboardingEnd", "eachOpen", "hardGate", "hardReplay")
PAYWALL_SOURCE_LABELS = {
    "keep": "Keep", "unkeep": "Undo a keep", "delete": "Delete", "share": "Share", "album": "Album",
    "shrink": "Shrink", "emptyBin": "Empty the bin", "settings": "Settings", "onboarding": "Onboarding", "onboardingEnd": "Onboarding end", "eachOpen": "Price at each open", "hardGate": "Hard paywall", "hardReplay": "Onboarding again (hard)",
}
PAYWALL_DAY_BUCKETS = ("0", "1", "2-3", "4-7", "8-14", "15+")


def paywall_day_bucket(n):
    if n <= 1:
        return str(n)
    if n <= 3:
        return "2-3"
    if n <= 7:
        return "4-7"
    if n <= 14:
        return "8-14"
    return "15+"


def build_paywall(M, S):
    """The Paywall section. Returns (html, check) where `check` holds the
    numbers run_cross_checks() compares with usage_report.py's printed
    "Paywall and plans" lines."""
    C = M["C"]
    NO_DATA = "no data yet"
    SENT = [r for r in S if "entitlement" in r["facts"]]
    if not SENT:
        html = f"""
  <section>
    <h2>Paywall · who sees it and who stops</h2>
    <div class="panel"><p>{NO_DATA}. The paywall numbers start with the build that has the paywall.</p></div>
  </section>"""
        return html, None

    by_install = collections.defaultdict(list)
    for r in SENT:
        by_install[r["install"]].append(r)
    groups = list(by_install.values())

    def has_count(rs, key):
        return any(r["counts"].get(key, 0) > 0 for r in rs)

    def has_prefix(rs, prefix):
        return any(k.startswith(prefix) and v > 0 for r in rs for k, v in r["counts"].items())

    def has_success(rs):
        return any(k.startswith("purchase.") and k.endswith(".success") and v > 0 for r in rs for k, v in r["counts"].items())

    def has_started(rs):
        return any(k.startswith("purchase.") and k.endswith(".started") and v > 0 for r in rs for k, v in r["counts"].items())

    def fact_int(rs, key):
        for r in rs:
            v = r["facts"].get(key)
            if v is not None and v.lstrip("-").isdigit():
                return int(v)
        return None

    n_inst = len(groups)
    saw = [rs for rs in groups if has_prefix(rs, "paywall.shown.")]
    n_saw = len(saw)
    n_started = sum(1 for rs in groups if has_started(rs))
    # "Bought" is a real charge: firstPaid.monthly (not a trial start) or a lifetime success (1.3.5).
    n_monthly = sum(1 for rs in groups if usage_report.monthly_paid_install(rs))
    n_trial = sum(1 for rs in groups if usage_report.monthly_trial_only_install(rs))
    n_bought = sum(1 for rs in groups if usage_report.monthly_paid_install(rs) or has_count(rs, "purchase.lifetime.success"))
    n_lifetime = sum(1 for rs in groups if has_count(rs, "purchase.lifetime.success"))

    def step(n, label, prev, prev_label, first=False):
        if first:
            return f'<div class="step"><div class="n">{n}</div><div class="t">{esc(label)}</div><div class="pct">&nbsp;</div></div>'
        if not prev:
            return (f'<div class="step"><div class="n">{n}</div><div class="t">{esc(label)}</div>'
                    f'<div class="pct">{NO_DATA}</div></div>')
        stopped = max(0, prev - n)
        return (f'<div class="step"><div class="n">{n}</div><div class="t">{esc(label)}</div>'
                f'<div class="pct">{esc(usage_report.pct(n, prev))} of {esc(prev_label)} · {stopped} stopped here</div></div>')

    funnel_html = f"""
    <div class="panel">
      <h3>From install to purchase</h3>
      <div class="funnel">
        {step(n_inst, "Installs", None, "", first=True)}
        {step(n_saw, "Saw the paywall", n_inst, "installs")}
        {step(n_started, "Started a purchase", n_saw, "those who saw it")}
        {step(n_bought, "Bought", n_started, "those who started")}
      </div>
      <p>Bought: {n_monthly} monthly · {n_lifetime} lifetime. Started a free trial, not charged: {n_trial}. Each number counts installs, not sessions. One install counts once.</p>
    </div>"""

    # Of the installs that saw the paywall.
    closed = sum(1 for rs in saw if not has_success(rs) and has_count(rs, "paywall.dismissed"))
    came_back = sum(1 for rs in saw if has_count(rs, "paywall.reopened"))
    bought_saw = sum(1 for rs in saw if has_success(rs))
    if n_saw:
        outcome_html = f"""
    <div class="panel">
      <h3>Of the {n_saw} install{'s' if n_saw != 1 else ''} that saw the paywall</h3>
      <div class="funnel">
        <div class="step"><div class="n">{closed}</div><div class="t">Closed it and never bought</div><div class="pct">{esc(usage_report.pct(closed, n_saw))}</div></div>
        <div class="step"><div class="n">{came_back}</div><div class="t">Came back to it later</div><div class="pct">{esc(usage_report.pct(came_back, n_saw))}</div></div>
        <div class="step"><div class="n">{bought_saw}</div><div class="t">Bought</div><div class="pct">{esc(usage_report.pct(bought_saw, n_saw))}</div></div>
      </div>
      <p>An install that came back can also be in one of the other two. The three numbers do not add up to the total.</p>
    </div>"""
    else:
        outcome_html = f'<div class="panel"><h3>After the paywall</h3><p>{NO_DATA}. Nobody has seen the paywall.</p></div>'

    # By what raised the paywall. Same counters as usage_report.py.
    shown = {s: C.get(f"paywall.shown.{s}", 0) for s in PAYWALL_SOURCES}
    bought_by = collections.Counter()
    for p in PAYWALL_PRODUCTS:
        for s in PAYWALL_SOURCES:
            bought_by[s] += C.get(f"purchase.{p}.from.{s}", 0)
    src_rows = [(s, n, bought_by.get(s, 0)) for s, n in sorted(shown.items(), key=lambda kv: -kv[1]) if n or bought_by.get(s, 0)]
    if sum(shown.values()):
        body = "".join(
            f"<tr><td>{esc(PAYWALL_SOURCE_LABELS.get(s, s))}</td><td>{n}</td><td>{b}</td><td>{esc(usage_report.pct(b, n))}</td></tr>"
            for s, n, b in src_rows)
        source_html = f"""
    <div class="panel">
      <h3>What raised the paywall</h3>
      <div class="tablewrap"><table><thead><tr><th>What the person tapped</th><th>Paywall shown</th><th>Bought</th><th>Bought, of shown</th></tr></thead><tbody>{body}</tbody></table></div>
      <p>This counts times the paywall showed, not installs.</p>
      <p>{esc(usage_report.TWO_MOMENTS_LINE.replace("`", ""))}</p>
    </div>"""
    else:
        source_html = f'<div class="panel"><h3>What raised the paywall</h3><p>{NO_DATA}.</p></div>'

    # Days from install to the first paywall / first purchase.
    never_bought, bought = collections.Counter(), collections.Counter()
    for rs in groups:
        if has_success(rs):
            d = fact_int(rs, "daysToFirst.purchase")
            if d is not None:
                bought[paywall_day_bucket(d)] += 1
        else:
            d = fact_int(rs, "daysToFirst.paywall")
            if d is not None:
                never_bought[paywall_day_bucket(d)] += 1
    if sum(never_bought.values()) + sum(bought.values()):
        head = "".join(f"<th>{b}</th>" for b in PAYWALL_DAY_BUCKETS)
        r1 = "".join(f"<td>{never_bought.get(b, 0)}</td>" for b in PAYWALL_DAY_BUCKETS)
        r2 = "".join(f"<td>{bought.get(b, 0)}</td>" for b in PAYWALL_DAY_BUCKETS)
        days_html = f"""
    <div class="panel">
      <h3>Days from install</h3>
      <div class="tablewrap"><table><thead><tr><th>Days</th>{head}</tr></thead><tbody>
        <tr><td>To the first paywall (never bought)</td>{r1}</tr>
        <tr><td>To the first purchase (bought)</td>{r2}</tr>
      </tbody></table></div>
    </div>"""
    else:
        days_html = f'<div class="panel"><h3>Days from install</h3><p>{NO_DATA}.</p></div>'

    html = f"""
  <section>
    <h2>Paywall · who sees it and who stops</h2>{funnel_html}{outcome_html}{source_html}{days_html}
  </section>"""
    check = {"installs": n_inst, "saw": n_saw, "started": n_started, "monthly": n_monthly, "lifetime": n_lifetime, "trial": n_trial,
             "sources": {s: (n, b) for s, n, b in src_rows}}
    return html, check



# ---------------------------------------------------------------------------
# Onboarding change -- flow 1 (the old onboarding) against flow 2 (the new one).
# The installs come from usage_report.onboarding_scope() and the numbers from
# usage_report.onboarding_change(), the same two functions the text report
# uses, so the page and the report apply one tester rule and one set of
# definitions. The pulls can differ: this page pulls from launch, the report
# from its --since month. A tester whose other-channel sessions are all older
# than the report's --since month is seen only here.
# ---------------------------------------------------------------------------

def onboarding_sessions(raw, args):
    """The sessions the "Onboarding change" panel reads, and what the tester rule
    left out: every month the page pulled (from --launch for appStore, else only
    --month) through the end of --month. usage_report.onboarding_scope() picks
    the installs (an install with a session on another channel is left out), as
    in the text report. A cohort and its payments span months, so one month alone
    would cut them. Copies with the Duo pose twins split off, so `raw` is not
    changed. Returns (sessions, scope)."""
    rows, scope = usage_report.onboarding_scope(raw, args.channel, args.launch)
    rows = [r for r in rows if (r.get("day") or "")[:7] <= args.month]
    return [dict(r, counts={k: v for k, v in r["counts"].items() if "@" not in k}) for r in rows], scope


def onboarding_cut(args):
    """The first day of this page's pull when that day is after flow 1 began
    (the panel then warns), else None. The App Store page pulls from --launch."""
    return usage_report.flow1_cut(usage_report.pull_start(args.launch if args.channel == "appStore" else None, args.month))


def build_onboarding_change(M, S, OS=None, asof=None, scope=None, cut_from=None):
    """The "Onboarding change" section: payers and the feed by flow, the
    onboarding paywall funnel, the six walk-through steps, the plan mix,
    list-price money in the first 30 days per 100 installs, and whether the walk-through costs
    paywall views. `OS`, `scope` = onboarding_sessions() (all months pulled);
    `S` alone is one month. `cut_from` = onboarding_cut()."""
    NO_DATA = "no data yet"
    NO_INSTALLS = "no installs yet"
    TOO_EARLY = "too early"
    O = usage_report.onboarding_change(OS if OS is not None else S, asof)
    n1, n2 = O["per"]["1"]["n"], O["per"]["2"]["n"]
    if not (n1 or n2):
        return f"""
  <section>
    <h2>Onboarding change · old flow against new flow</h2>
    <div class="panel"><p>{NO_DATA}. The numbers start with installs that began the first-run onboarding on version 1.2 or later.</p></div>
  </section>"""

    def bar_row(label, a, da, b, db, empty=NO_INSTALLS):
        """One row with a bar for each flow. A flow with an empty group shows words and
        no bar: never 0/0, which reads as zero. The words are `empty` for a flow that
        has installs (its group is empty for now), else "no installs yet"."""
        wa = f"{100 * a / da:.0f}" if da else "0"
        wb = f"{100 * b / db:.0f}" if db else "0"
        ca = f"{a}/{da}" if da else (empty if n1 else NO_INSTALLS)
        cb = f"{b}/{db}" if db else (empty if n2 else NO_INSTALLS)
        return (f'<div class="row"><div class="label">{esc(label)}</div>'
                f'<div class="track"><div class="bar v" style="width:{wa}%"></div><div class="bar p" style="width:{wb}%"></div></div>'
                f'<div class="num"><b class="v">{esc(ca)}</b><b class="p">{esc(cb)}</b></div></div>')

    P1, P2 = O["per"]["1"], O["per"]["2"]
    B = O["returners"]
    cut_html = (f'<p><b>Warning: these numbers are wrong.</b> This page pulled from {esc(cut_from)}, but flow 1 began on {usage_report.FLOW1_START}. '
                f'Use the App Store page, which pulls from launch.</p>') if cut_from else ""
    bars_html = f"""
    <div class="panel">
      <h3>Payers and the feed, by flow</h3>{cut_html}
      <div class="legend"><span class="v">Flow 1 · old</span><span class="p">Flow 2 · new</span></div>
      <div class="bars">
        {bar_row("Paid in 7 days (installs 7+ days old)", P1["within7Mature"], P1["mature7"], P2["within7Mature"], P2["mature7"], TOO_EARLY)}
        {bar_row("Reached the feed (all installs)", P1["completed"], P1["n"], P2["completed"], P2["n"])}
      </div>
      <p>Flow 1 = started the onboarding on 1.2 ({n1} installs, {esc(P1["dates"])}). Flow 2 = new installs that started it on the new build ({n2} installs, {esc(P2["dates"])}). "Too early" = no install of that flow is 7 days old yet. Each number counts installs, over every month the page pulled (from launch on the App Store page; only this month on other pages). A big change shows at this volume; a small one does not.</p>
      <p>Cross-check: the flow 1 formula on flow 2 (each unlock counts as a purchase) gives {esc(usage_report.rate_7(P2["crossWithin7Mature"], P2["mature7"]))}.</p>
      <p>In neither flow: installs that were mid-flow at the update: {O['flows']['1.5']}; installs with another flow value: {O['flows']['other']}. Returners (the install began on an older build and got the new onboarding later): {B['n']}. Paid after the return: {B['payers']}. A returner is never in flow 2. Returners that count in flow 1 because they saw the 1.2 welcome: {B['inFlow1']}.</p>
      <p>Limits: {esc(usage_report.limits_text(O, scope))}</p>
    </div>"""

    W = O["paywall"]
    def step(n, label, prev, prev_label, first=False):
        if first:
            return f'<div class="step"><div class="n">{n}</div><div class="t">{esc(label)}</div><div class="pct">&nbsp;</div></div>'
        if not prev:
            return f'<div class="step"><div class="n">{n}</div><div class="t">{esc(label)}</div><div class="pct">{NO_DATA}</div></div>'
        return (f'<div class="step"><div class="n">{n}</div><div class="t">{esc(label)}</div>'
                f'<div class="pct">{esc(usage_report.pct(n, prev))} of {esc(prev_label)}</div></div>')
    dismissed = W["results"].get("dismissed", 0)
    funnel_html = f"""
    <div class="panel">
      <h3>The paywall at the end of the onboarding</h3>
      <div class="funnel">
        {step(W["shown"], "Saw it", None, "", first=True)}
        {step(dismissed, "Just closed it", W["shown"], f"the {W['shown']} who saw it")}
        {step(W["boughtOnIt"], "Paid on it", W["shown"], f"the {W['shown']} who saw it")}
        {step(W["reopened"], "Closed, then opened a paywall again from a rail button", W["closers"], f"the {W['closers']} closers")}
      </div>
      <p>New B installs left out of this panel and of the walk-through cost: {O["newB"]["n"]}. They are in "A and new B".</p>
      <p>Closes at a dead end (no plans loaded: {W["results"].get("dismissedNoPlans", 0)}, Ask to Buy: {W["results"].get("dismissedPending", 0)}) are kept apart from real closes.</p>
    </div>"""

    K = O["walk"]
    if K["n"]:
        step_rows = "".join(
            f"<tr><td>{esc(humanize(s))}</td><td>{K['reached'][s]}</td><td>{K['last'].get(s, 0)}</td><td>{K['leftAt'][s]}</td></tr>"
            for s in usage_report.WT_ORDER)
        walk_html = f"""
    <div class="panel">
      <h3>The walk-through, step by step</h3>
      <div class="tablewrap"><table><thead><tr><th>Step</th><th>Reached (installs)</th><th>Last one reached (installs)</th><th>Left the app here (count)</th></tr></thead><tbody>{step_rows}</tbody></table></div>
      <p>Shown to {K["n"]} installs. {K["noContinue"]} left before Continue, not counting Skip ({esc(usage_report.pct(K["noContinue"], K["n"]))}). {K["skipped"]} tapped Skip ({esc(usage_report.pct(K["skipped"], K["n"]))}, onboarding.walkthrough.skip). Planned length {usage_report.WT_PLANNED_SECONDS} s; real length on average {esc(usage_report.avg_of(K["secondsToEnd"], " s"))}.</p>
    </div>"""
    else:
        walk_html = f'<div class="panel"><h3>The walk-through, step by step</h3><p>{NO_DATA}. Nobody has seen it yet.</p></div>'

    def mixrow(f, P):
        money = usage_report.money_per_100(P) if P["mature30"] else (TOO_EARLY if P["n"] else NO_INSTALLS)
        return (f"<tr><td>{f}</td><td>{P['mix']['monthly']}</td><td>{P['mix']['lifetime']}</td><td>{P['n']}</td>"
                f"<td>{esc(money)}</td><td>{P['mature30']}</td><td>{P['moneyPayers']}</td></tr>")
    mix_html = f"""
    <div class="panel">
      <h3>Plan mix and money</h3>
      <div class="tablewrap"><table><thead><tr><th>Flow</th><th>Monthly payers (ever)</th><th>Lifetime payers (ever)</th><th>Installs</th><th>List-price money in the first {usage_report.MONEY_DAYS} days per 100 installs (installs {usage_report.MONEY_DAYS}+ days old only)</th><th>Installs 30+ days old</th><th>Payers counted</th></tr></thead><tbody>
        {mixrow("Flow 1 · old", P1)}{mixrow("Flow 2 · new", P2)}
      </tbody></table></div>
      <p>Money: {esc(usage_report.money_rule())}. "Too early" = no install of that flow is 30 days old yet. It is US list price, not what Apple pays out. The sales report has the real proceeds. "Ever" has no time limit, and flow 1 is older.</p>
    </div>"""

    c = O["cost"]
    def pc(n, d): return f"{n}/{d} ({esc(usage_report.pct(n, d))})" if d else NO_DATA
    cost_html = f"""
    <div class="panel">
      <h3>Does the walk-through cost paywall views?</h3>
      <div class="tablewrap"><table><thead><tr><th>Group</th><th>Reached the paywall</th></tr></thead><tbody>
        <tr><td>Flow 2, walk-through shown</td><td>{pc(c["withWalkReached"], c["withWalk"])}</td></tr>
        <tr><td>Flow 2, walk-through auto-skipped (fewer than 3 videos)</td><td>{pc(c["skipWalkReached"], c["skipWalk"])}</td></tr>
        <tr><td>Flow 1, last old screen shown or skipped as unlocked</td><td>{pc(c["f1reached"], c["f1past"])}</td></tr>
      </tbody></table></div>
      <p>Phones with fewer than 3 videos skip the walk-through, so the two flow 2 groups are not a random split. A person who is unlocked already skips the last screen in both flows and counts as reached.</p>
    </div>"""
    return f"""
  <section>
    <h2>Onboarding change · old flow against new flow</h2>{bars_html}{funnel_html}{walk_html}{mix_html}{cost_html}
  </section>"""

def build_first_paywall_funnel(OS, asof=None, closed=False, start=None, age_asof=None):
    """The "First paywall funnel" section: new installs on the 1.3+ onboarding, in five exclusive
    rows plus the side rows, for yesterday, the last 7 days and the month to date (Los Angeles days).
    One definition with usage_report.first_paywall_funnel(). Stops the run if the rows of a window
    do not sum to its total (the page's own check). New B is not in this table: its count is printed, and
    directly below it the step table of usage_report.new_b_step_table(). `start` = the first day of the pull,
    `age_asof` = the day install ages are measured at (usage_report.report_asof)."""
    F = usage_report.first_paywall_funnel(OS, asof, closed)
    def lab(n):
        lo, hi = F["ranges"][n]
        return f"{n} ({lo.isoformat() if lo == hi else lo.isoformat() + '..' + hi.isoformat()})"
    heads = "".join(f"<th>{esc(lab(n))}</th>" for n in F["windows"])
    rows = []
    for key, label in usage_report.FUNNEL_ROWS:
        cells = "".join(
            f"<td>{W['rows'][key]} ({esc(usage_report.pct(W['rows'][key], W['n']))})</td>" if W["n"] else "<td>no installs yet</td>"
            for W in F["windows"].values())
        rows.append(f"<tr><td>{esc(label)}</td>{cells}</tr>")
    totals = "".join(f"<td><b>{W['n']}</b></td>" for W in F["windows"].values())
    rows.append(f"<tr><td><b>All new installs</b></td>{totals}</tr>")
    for name, W in F["windows"].items():
        if W["sum"] != W["n"]:
            sys.exit(f"first paywall funnel: rows sum to {W['sum']} but {W['n']} installs ({name})")
    mtd = F["windows"]["month to date"]
    drop = "  ".join(f"{s}={mtd['drop'].get(s, 0)}" for s in usage_report.ONB_SCREENS + ("none",))
    secs = "  ".join(f"{o}={a:.1f} s (of {t})" for o, (a, t) in mtd["seconds"].items()) or "no timed visits yet"
    try:
        B = usage_report.new_b_step_table(usage_report.start_path_counts(OS, age_asof or asof, start), asof, closed)
    except ValueError as e:
        sys.exit(str(e))
    new_heads = "".join(f"<th>{esc(name)}</th>" for name in B["names"]) + "<th>Median day</th><th>Median session</th>"
    new_rows = "".join(
        f"<tr><td>{'&nbsp;&nbsp;&nbsp;' if part else ''}{esc(label)}</td>"
        + "".join(f"<td>{c} ({esc(usage_report.pct(c, n))})</td>" for c, n in zip(cells, B["n"]))
        + "".join(f"<td>{esc(w)}</td>" for w in when) + "</tr>"
        for (label, cells, part), when in zip(B["rows"], B["when"]))
    new_rows += "<tr><td><b>All new B installs</b></td>" + "".join(f"<td><b>{n}</b></td>" for n in B["n"]) + "<td></td><td></td></tr>"
    new_html = f"""
    <div class="panel">
      <h3>New B · the furthest step of each install</h3>
      <p>New B installs, not in the table above: {F["newB"]}.</p>
      <div class="tablewrap"><table><thead><tr><th>Step</th>{new_heads}</tr></thead><tbody>{new_rows}</tbody></table></div>
      <p>Each new B install is in exactly one row; the indented rows are parts of the row above and are not added again. Median day after install and median session number (all installs): the first session that shows the last step.</p>
    </div>"""
    return f"""
  <section>
    <h2>First paywall funnel · new installs on 1.3+</h2>
    <div class="panel">
      <div class="tablewrap"><table><thead><tr><th>Row</th>{heads}</tr></thead><tbody>{"".join(rows)}</tbody></table></div>
      <p>Each new install is in exactly one row; the rows add up to the total (checked). Los Angeles days, by the install's first session. Left out: {F["excludedLegacy"]} early-buyer installs.</p>
      <p>Month to date, last onboarding screen shown by the installs that dropped off before the paywall: {esc(drop)}.</p>
      <p>Month to date, average seconds on the onboarding paywall by outcome: {esc(secs)}.</p>
    </div>{new_html}
  </section>"""

def build_a_and_new_b(OS, asof=None, start=None):
    """The small "A and new B" panel. The numbers come from usage_report.ab_summary(), as in the report:
    installs, complete installs, and for the complete installs (days 0 to 6) reached the feed, saw any price,
    emptied the bin and the main line."""
    T = usage_report.start_path_counts(OS, asof, start)
    S = usage_report.ab_summary(T)
    names = [name for name, _ in usage_report.ab_columns(T)]
    def rate(x, n): return usage_report.rate_100(x, n)
    lines = (("Installs", lambda c: str(c["installs"])),
             ("Complete installs (7 days or older)", lambda c: str(c["complete"])),
             ("Reached the feed", lambda c: rate(c["week"]["rows"]["feed"], c["week"]["n"])),
             ("Saw any price", lambda c: rate(c["week"]["rows"]["price"], c["week"]["n"])),
             ("Emptied the bin", lambda c: rate(c["week"]["rows"]["emptied"], c["week"]["n"])),
             ("Main line: trial or purchase in 7 days", lambda c: rate(c["week"]["won"], c["week"]["n"])))
    heads = "".join(f"<th>{esc(n)}</th>" for n in names)
    rows = "".join(f"<tr><td>{esc(label)}</td>" + "".join(f"<td>{esc(cell(S[n]))}</td>" for n in names) + "</tr>" for label, cell in lines)
    return f"""
  <section>
    <h2>A and new B</h2>
    <div class="panel">
      <div class="tablewrap"><table><thead><tr><th>Per 100 complete installs, days 0 to 6</th>{heads}</tr></thead><tbody>{rows}</tbody></table></div>
      <p>A = letter A plus new installs of 1.3.4 to 1.3.13. The groups are not random: dates, ad budgets and ads differ. The text report has the full table. A small number is not proof.</p>
    </div>
  </section>"""

# ---------------------------------------------------------------------------
# Apple Ads -- which campaign and keyword brought the people who paid.
# Same definitions as usage_report.apple_ads_tables(). App Store only.
# ---------------------------------------------------------------------------

def build_apple_ads(args, S):
    if args.channel != "appStore":
        return ""
    A = usage_report.apple_ads_tables(S)

    def table(title, data):
        if not data:
            return f"<p>No Apple Ads installs with a {esc(title)} yet.</p>"
        rows = "".join(
            f"<tr><td>{esc(key)}</td><td>{row['installs']}</td><td>{row['buyers']}</td><td>{row['monthly']}</td><td>{row['lifetime']}</td></tr>"
            for key, row in sorted(data.items(), key=lambda kv: (-kv[1]["buyers"], -kv[1]["installs"], kv[0])))
        return (f'<div class="tablewrap"><table><thead><tr><th>{esc(title)}</th><th>Installs</th><th>Buyers</th>'
                f'<th>Monthly</th><th>Lifetime</th></tr></thead><tbody>{rows}</tbody></table></div>')

    return f"""
  <section>
    <h2>Apple Ads · who paid, by campaign and keyword</h2>
    <div class="panel">
      <p><b>{A['attributed']}</b> of {A['installs']} installs with a session: Apple returned attribution ({A['buyersAttributed']} paid;
      {A['redownloads']} are reinstalls and {A['views']} are views, not taps).
      Apple returned no attribution: {A['notAttributed']} ({A['buyersNotAttributed']} paid).
      Apple has not answered yet: {A['unanswered']} ({A['buyersUnanswered']} paid).
      Older build that never asks Apple: {A['notAsked']} ({A['buyersNotAsked']} paid).</p>
      {table("campaignId", A["byCampaign"])}
      {table("keywordId", A["byKeyword"])}
      <p>A buyer is an install that bought the monthly plan or the lifetime unlock this month. Apple's record holds no user or device identifier.
      Keyword ids need Apple Ads Advanced with exact keywords.</p>
    </div>
  </section>"""


# ---------------------------------------------------------------------------
# Where downloads come from -- Apple's own aggregate numbers (App Store
# Connect Analytics Reports). Read-only; independent of the CloudKit pull.
# ---------------------------------------------------------------------------

SOURCE_LABEL = {
    "app store search": "App Store search",
    "app store browse": "App Store browse (Today, Apps, Games tabs)",
    "app referrer": "Another app",
    "web referrer": "A website link",
    "app clip": "App Clip",
    "unavailable": "Apple does not say",
    "institutional purchase": "Business or school purchase",
}


def build_sources(args):
    if args.channel != "appStore":
        return ""
    if args.sources_from_json:
        with open(args.sources_from_json, encoding="utf-8") as f:
            d = json.load(f)
        res = {"status": "ok", "reason": "", "summary": appstore_sources.summarize_texts(d.get("downloads", []), d.get("purchases", []))}
    else:
        res = appstore_sources.fetch_sources()
    title = "Where downloads come from (Apple's numbers)"
    intro = ('These are Apple\'s totals, not people. Apple hides small numbers. A tagged link looks like '
             '<code>https://apps.apple.com/app/id6816547769?pt=&lt;provider token&gt;&amp;ct=&lt;name of the ad&gt;</code>')
    head = f"""
  <section>
    <h2>{esc(title)}</h2>
    <div class="panel">
      <p>{intro}</p>"""
    if res["status"] != "ok":
        label = "Not set up yet" if res["status"] == "not_set_up" else "No data yet"
        return f"{head}\n      <p><b>{label}.</b> {esc(res['reason'])}</p>\n    </div>\n  </section>"
    s = res["summary"]
    span = f"{esc(s['date_from'])} to {esc(s['date_to'])}" if s["date_from"] else ""
    if s["by_source"]:
        rows = "".join(f"<tr><td>{esc(SOURCE_LABEL.get(k.lower(), k))}</td><td>{v}</td></tr>"
                       for k, v in sorted(s["by_source"].items(), key=lambda kv: (-kv[1], kv[0])))
        src = (f'<div class="tablewrap"><table><thead><tr><th>Where they found the app</th><th>Downloads</th></tr></thead>'
               f'<tbody>{rows}</tbody></table></div>')
    else:
        src = "<p>No downloads by source yet.</p>"
    if s["by_campaign"]:
        rows = "".join(
            f"<tr><td>{esc(k)}</td><td>{v['downloads']}</td><td>{v['purchases']}</td><td>${v['proceeds']:,.2f}</td><td>{v['paying_users']}</td></tr>"
            for k, v in sorted(s["by_campaign"].items(), key=lambda kv: (-kv[1]["downloads"], kv[0])))
        camp = (f'<div class="tablewrap"><table><thead><tr><th>Ad name (ct)</th><th>Downloads</th><th>Purchases</th>'
                f'<th>Proceeds</th><th>Paying users</th></tr></thead><tbody>{rows}</tbody></table></div>'
                '<p>Paying users are added up across days, so one person can count twice.</p>')
    elif s["has_campaign_column"]:
        camp = "<p>No downloads with an ad name yet. Apple hides a row until at least 5 people are in it.</p>"
    else:
        camp = "<p>No ad names yet. Apple lists them only in its Detailed reports, which are not available yet.</p>"
    return f"""{head}
      <p>{span}. {s['redownloads']} re-downloads are not counted.</p>
      {src}
      {camp}
    </div>
  </section>"""


# ---------------------------------------------------------------------------
# Health
# ---------------------------------------------------------------------------

def build_health(M, S):
    C, F, fnums = M["C"], M["F"], M["fnums"]
    photoFail, videoFail, slow = C.get("photoLoadFailedCount", 0), C.get("videoLoadFailedCount", 0), C.get("slowDownloadCount", 0)
    # mainThreadStallsOver250ms is DEBUG-only instrumentation and is
    # always 0 in an App Store build -- no row for it, and it never
    # enters the clean/not-clean summary below.
    midPlayStalls = C.get("video.stalledMidPlay", 0)
    crashKill = F.get("endReason", {}).get("crashOrKill", 0)
    cold = sum(1 for r in S if r["coldStart"])

    def first_shown(mode):
        xs = fnums(f"firstLoadMs.{mode}")
        if not xs:
            return "–", 0
        return f"{(sum(xs) / len(xs)) / 1000:.2f} s", len(xs)
    vid_s, vid_n = first_shown("videos")
    pho_s, pho_n = first_shown("photos")

    tipTap = {k[len("tip.tapped."):]: n for k, n in C.items() if k.startswith("tip.tapped.")}
    tipOut = {k[len("tip.outcome."):]: n for k, n in C.items() if k.startswith("tip.outcome.")}
    tipUn = {k[len("tip.unavailable."):]: n for k, n in C.items() if k.startswith("tip.unavailable.")}
    if not (tipTap or tipOut or tipUn):
        tips_html = "none yet."
    else:
        parts = []
        if tipTap:
            parts.append("taps " + ", ".join(f"{esc(k)}={n}" for k, n in sorted(tipTap.items())))
        if tipOut:
            parts.append("outcomes " + ", ".join(f"{esc(k)}={n}" for k, n in sorted(tipOut.items())))
        if tipUn:
            parts.append("unavailable " + ", ".join(f"{esc(k)}={n}" for k, n in sorted(tipUn.items())))
        tips_html = "; ".join(parts)

    rows = [
        ("Photo load failed", f"<b>{photoFail}</b>"),
        ("Video load failed", f"<b>{videoFail}</b>"),
        ("Slow downloads", f"<b>{slow}</b>"),
        ("Mid-play video stalls", f"<b>{midPlayStalls}</b>"),
        ("Sessions ended by crash or kill", f"<b>{crashKill} of {len(S)}</b> ({esc(usage_report.pct(crashKill, len(S)))})"),
        ("Cold opens", f"<b>{cold} of {len(S)}</b> ({esc(usage_report.pct(cold, len(S)))})"),
        ("First video shown, average", f"<b>{esc(vid_s)}</b> (n={vid_n})"),
        ("First photo shown, average", f"<b>{esc(pho_s)}</b> (n={pho_n})"),
        ("Tips", tips_html),
    ]
    rows_html = "".join(f'<div class="def"><div class="k">{esc(label)}</div><div class="v">{value}</div></div>' for label, value in rows)

    if crashKill == 0 and midPlayStalls == 0 and slow == 0 and photoFail == 0 and videoFail == 0:
        summary = f"All {len(S)} session{'s' if len(S) != 1 else ''} end cleanly. No crashes, no slow downloads, and no mid-play stalls."
    else:
        bits = []
        if crashKill: bits.append(f"{crashKill} ended by crash or kill")
        if slow: bits.append(f"{slow} slow download{'s' if slow != 1 else ''}")
        if midPlayStalls: bits.append(f"{midPlayStalls} mid-play stall{'s' if midPlayStalls != 1 else ''}")
        if photoFail or videoFail: bits.append(f"{photoFail + videoFail} load failure{'s' if (photoFail + videoFail) != 1 else ''}")
        summary = "Out of " + f"{len(S)} sessions this month: " + ", ".join(bits) + "."

    return f"""
  <section>
    <h2>Health</h2>
    <div class="panel">
      <div class="defaults">
        {rows_html}
      </div>
      <p>{esc(summary)}</p>
    </div>
  </section>"""


# ---------------------------------------------------------------------------
# Location
# ---------------------------------------------------------------------------

def build_location(M, S):
    F, latest = M["F"], M["latest"]
    rows = [
        ('<div class="def"><div class="k">Country</div><div class="v">' + render_dist(F.get("country", collections.Counter())) + "</div></div>"),
        ('<div class="def"><div class="k">Time zone</div><div class="v">' + render_dist(F.get("timeZone", collections.Counter())) + "</div></div>"),
        ('<div class="def"><div class="k">Language</div><div class="v">' + render_dist(F.get("language", collections.Counter())) + "</div></div>"),
    ]

    tz_by_phone = collections.Counter(r["facts"].get("timeZone", "?") for r in latest.values())
    tz_rows = "".join(
        f'<div class="def"><div class="k">{esc(tz)}</div><div class="v"><b>{n}</b> phone{"s" if n != 1 else ""}</div></div>'
        for tz, n in tz_by_phone.most_common()
    )

    return f"""
  <section>
    <h2>Location</h2>
    <div class="panel">
      <div class="defaults">
        {''.join(rows)}
      </div>
      <p>Per session, not per phone.</p>
    </div>
    <div class="panel">
      <h3>Phones per time zone</h3>
      <div class="defaults">
        {tz_rows}
      </div>
    </div>
  </section>""", {"tz_by_phone": tz_by_phone}


# ---------------------------------------------------------------------------
# Customers -- one line per phone, every phone in the same order, every
# phone showing the same fields in the same order, "0" / "off" / "-"
# where nothing happened. Replaces the old hand-written summary, where
# one phone showed shrinks, another showed the reminder setting, and a
# third showed seconds -- whatever that one phone happened to do.
# ---------------------------------------------------------------------------

def num_secs(group):
    return [r["sessionSeconds"] for r in group if isinstance(r.get("sessionSeconds"), int)]


def order_phone_groups(S):
    """Every phone's sessions, grouped by install and ordered by that
    phone's first session. Both the Customers section and the raw field
    table use this exact ordering, so "Phone N" means the same phone in
    both places."""
    by_install = collections.OrderedDict()
    for r in S:
        by_install.setdefault(r["install"], []).append(r)
    order = sorted(by_install.items(), key=lambda kv: min(x["startedAt"] or "" for x in kv[1]))
    return [sess for _, sess in order]


# facts.timeZone -> a short, friendly name. Anything not listed here
# falls through to the city part of the id itself (see tz_label()).
TZ_LABELS = {
    "America/Los_Angeles": "Pacific",
    "America/New_York": "Eastern",
    "America/Chicago": "Central",
    "America/Denver": "Mountain",
    "America/Phoenix": "Arizona",
    "Pacific/Honolulu": "Hawaii",
    "America/Anchorage": "Alaska",
}


def tz_label(tz):
    """A short, friendly name for a facts `timeZone` id -- the city part
    of the id (its last path segment, underscores turned to spaces) for
    a zone not in TZ_LABELS, and "-" when there is no zone fact at all."""
    if not tz:
        return "–"
    if tz in TZ_LABELS:
        return TZ_LABELS[tz]
    if tz.startswith("America/Indiana/"):
        return "Eastern"
    return tz.rsplit("/", 1)[-1].replace("_", " ")


def fmt_short_day(day):
    return datetime.date.fromisoformat(day).strftime("%-d %b")


def fmt_minutes(total_seconds):
    m = total_seconds / 60
    return f"{m:.1f}" if m < 10 else f"{m:.0f}"


def fmt_saved(b):
    """Same definition as the "Total space saved" tile: deleted bytes at
    bin empty plus shrink bytes. MB under 1 GB, else GB to 2 decimals --
    and plainly "0 MB", not "0.0 MB", when there is nothing."""
    if not b:
        return "0 MB"
    if b < 1e9:
        return f"{b / 1e6:.1f} MB"
    return f"{b / 1e9:.2f} GB"


def phone_facts(group, latest_session):
    """One phone's Customers numbers. Every phone computes every one of
    these fields the same way, whether or not it ever did any of them."""
    deletes = sum(r["counts"].get("action.videos.delete", 0) + r["counts"].get("action.photos.delete", 0) for r in group)
    shrinks = sum(r["counts"].get("shrink.done", 0) for r in group)
    keeps = sum(r["counts"].get("action.videos.keep", 0) + r["counts"].get("action.photos.keep", 0) for r in group)
    shares = sum(r["counts"].get("action.videos.share", 0) + r["counts"].get("action.photos.share", 0) for r in group)
    saved = sum(r["counts"].get("bytesFreed.byDelete", 0) + r["counts"].get("bytesFreed.byShrink", 0) for r in group)
    crashes = sum(1 for r in group if r.get("endReason") == "crashOrKill")
    asked_yes = any(
        k.startswith("dailyReminderAsk.") and k.endswith(".yes") and v > 0
        for k, v in latest_session["counts"].items()
    )
    return {
        "n": len(group), "secs": sum(num_secs(group)), "deletes": deletes, "shrinks": shrinks,
        "keeps": keeps, "shares": shares, "saved": saved, "crashes": crashes,
        "reminder_on": latest_session["facts"].get("dailyReminderSetting") == "1" or asked_yes,
    }


def customer_value_line(f, reminder_text=None):
    """The " · "-joined value line, in the one fixed order every phone
    row (and the All row) uses. Only the sessions number is bold."""
    n = f["n"]
    reminder = reminder_text if reminder_text is not None else ("reminder on" if f["reminder_on"] else "reminder off")
    return " · ".join([
        f'<b>{n}</b> session{"s" if n != 1 else ""}',
        f'{fmt_minutes(f["secs"])} min in app',
        f'{f["deletes"]} deletes',
        f'{f["shrinks"]} shrinks',
        f'{f["keeps"]} keeps',
        f'{f["shares"]} shares',
        f'{fmt_saved(f["saved"])} saved',
        reminder,
        f'{f["crashes"]} crashes',
    ])


def build_customers(M, S):
    latest = M["latest"]
    phone_groups = order_phone_groups(S)
    per_phone = [phone_facts(g, latest[g[0]["install"]]) for g in phone_groups]

    rows = []
    for i, (g, f) in enumerate(zip(phone_groups, per_phone), start=1):
        l = latest[g[0]["install"]]
        device = esc(usage_report.device_name(l["device"]))
        tz = esc(tz_label(l["facts"].get("timeZone")))
        since = esc(fmt_short_day(min(r["day"] for r in g)))
        k_html = f"Phone {i} <small>{device} · {tz} · since {since}</small>"
        rows.append(f'<div class="def"><div class="k">{k_html}</div><div class="v">{customer_value_line(f)}</div></div>')

    all_f = {k: sum(f[k] for f in per_phone) for k in ("n", "secs", "deletes", "shrinks", "keeps", "shares", "saved", "crashes")}
    reminders_on = sum(1 for f in per_phone if f["reminder_on"])
    all_line = customer_value_line(all_f, reminder_text=f"{reminders_on} of {len(per_phone)} reminders on")
    rows.append(f'<div class="def"><div class="k">All customers</div><div class="v">{all_line}</div></div>')

    html = f"""
  <section>
    <h2>Customers</h2>
    <div class="panel">
      <div class="defaults">
        {''.join(rows)}
      </div>
      <p>Every phone shows the same facts. A 0 means it did not happen.</p>
    </div>
  </section>"""

    check_info = {"n_phones": len(per_phone), "per_phone": per_phone, "all": all_f, "reminders_on": reminders_on}
    return html, check_info


# ---------------------------------------------------------------------------
# Raw fields -- the old "every customer, every field" table. It is just
# the DB readout, so it now lives tucked away at the end of the page
# (see build_raw_fields_details below) instead of being the main view.
# ---------------------------------------------------------------------------

def fmt_values(vals):
    vals = [v if v is not None else "–" for v in vals]
    if not vals:
        return "–"
    c = collections.Counter(vals)
    if len(c) == 1:
        return next(iter(c))
    return " · ".join(f"{v} ×{n}" for v, n in c.most_common())


def facts_val(group, key):
    vals = [r["facts"][key] for r in group if key in r["facts"]]
    return fmt_values(vals)


def with_mb(k, v):
    s = str(v)
    if "bytes" in k or "Bytes" in k:
        s += f" ({v / 1e6:.1f} MB)"
    return s


def build_phone_table(S, M):
    phone_groups = order_phone_groups(S)
    labels = [f"Phone {i}" for i in range(1, len(phone_groups) + 1)]
    n = len(phone_groups)

    rows = []
    rows.append(("group", "Phone"))
    rows.append(("row", "Device",
                 [fmt_values([usage_report.device_name(r["device"]) for r in g]) for g in phone_groups],
                 fmt_values([usage_report.device_name(r["device"]) for r in S])))
    rows.append(("row", "iOS", [fmt_values([r["ios"] for r in g]) for g in phone_groups], fmt_values([r["ios"] for r in S])))
    rows.append(("row", "App build", [fmt_values([r["app"] for r in g]) for g in phone_groups], fmt_values([r["app"] for r in S])))
    rows.append(("row", "Country", [fmt_values([r["country"] for r in g]) for g in phone_groups], fmt_values([r["country"] for r in S])))

    rows.append(("group", "Sessions"))
    rows.append(("row", "Sessions", [str(len(g)) for g in phone_groups], str(len(S))))
    rows.append(("row", "Total seconds", [str(sum(num_secs(g))) for g in phone_groups], str(sum(num_secs(S)))))

    def avg_secs(g):
        xs = num_secs(g)
        return f"{sum(xs) / len(xs):.0f}" if xs else "–"
    rows.append(("row", "Avg seconds", [avg_secs(g) for g in phone_groups], avg_secs(S)))
    rows.append(("row", "Cold starts", [str(sum(1 for r in g if r["coldStart"])) for g in phone_groups], str(sum(1 for r in S if r["coldStart"]))))
    rows.append(("row", "First day", [min(r["day"] for r in g) for g in phone_groups], min(r["day"] for r in S)))
    rows.append(("row", "Last day", [max(r["day"] for r in g) for g in phone_groups], max(r["day"] for r in S)))

    def dsi_max(g):
        xs = [r["daysSinceInstall"] for r in g if isinstance(r.get("daysSinceInstall"), int)]
        return str(max(xs)) if xs else "–"
    rows.append(("row", "Days since install (max)", [dsi_max(g) for g in phone_groups], dsi_max(S)))

    def lib_latest(g):
        v = M["latest"][g[0]["install"]].get("libraryCount")
        return str(v) if isinstance(v, int) else "–"

    def lib_latest_sum(groups):
        # The All column for a per-phone "latest session" field can
        # never be one phone's own value -- sum each phone's own latest
        # count instead, and say plainly that it is a sum.
        vals = [M["latest"][g[0]["install"]].get("libraryCount") for g in groups]
        vals = [v for v in vals if isinstance(v, int)]
        return f"sum {sum(vals)}" if vals else "–"
    rows.append(("row", "Library count (latest session)", [lib_latest(g) for g in phone_groups], lib_latest_sum(phone_groups)))
    rows.append(("row", "Photo permission at start",
                 [fmt_values([r["photoPermissionAtStart"] for r in g]) for g in phone_groups],
                 fmt_values([r["photoPermissionAtStart"] for r in S])))
    rows.append(("row", "End reason", [fmt_values([r["endReason"] for r in g]) for g in phone_groups], fmt_values([r["endReason"] for r in S])))
    rows.append(("row", "Schema", [fmt_values([r["schema"] for r in g]) for g in phone_groups], fmt_values([r["schema"] for r in S])))

    rows.append(("group", "Counts (summed)"))
    count_keys = sorted({k for r in S for k in r["counts"]})
    count_all_vals, count_phone_vals = {}, {k: [] for k in count_keys}
    for k in count_keys:
        for g in phone_groups:
            count_phone_vals[k].append(sum(r["counts"].get(k, 0) for r in g))
        count_all_vals[k] = sum(r["counts"].get(k, 0) for r in S)
    for k in count_keys:
        rows.append(("row", k, [with_mb(k, v) for v in count_phone_vals[k]], with_mb(k, count_all_vals[k])))

    rows.append(("group", "Facts"))
    fact_keys = sorted({k for r in S for k in r["facts"]} - {"onboarding.trail"})
    for k in fact_keys:
        rows.append(("row", k, [facts_val(g, k) for g in phone_groups], facts_val(S, k)))

    ncols = n + 2
    thead = "<tr><th>Field</th>" + "".join(f"<th>{esc(l)}</th>" for l in labels) + "<th>All</th></tr>"
    body_parts = []
    for item in rows:
        if item[0] == "group":
            body_parts.append(f'<tr class="group"><td colspan="{ncols}">{esc(item[1])}</td></tr>')
        else:
            _, label, phone_vals, all_val = item
            tds = "".join(f"<td>{esc(v)}</td>" for v in phone_vals)
            body_parts.append(f'<tr><td>{esc(label)}</td>{tds}<td class="all">{esc(all_val)}</td></tr>')
    table_html = f"<table><thead>{thead}</thead><tbody>{''.join(body_parts)}</tbody></table>"

    section_html = f"""
  <details>
    <summary>Raw fields (every count and fact)</summary>
    <p>Built by a script from the pulled sessions. Each phone column adds up to the All column. Counts are summed over the month. Facts show each value and how many sessions had it.</p>
    <div class="tablewrap">
      {table_html}
    </div>
  </details>"""

    check_info = {
        "count_keys": count_keys,
        "count_all_vals": count_all_vals,
        "n_phones": n,
        "session_total": sum(len(g) for g in phone_groups),
    }
    return section_html, check_info


# ---------------------------------------------------------------------------
# Static sections (sample-size line computed)
# ---------------------------------------------------------------------------

def build_static_sections(args, n_phones):
    channel_word = CHANNEL_SAMPLE_WORD[args.channel]
    sample_line = f"Much from a tiny sample. Only {n_phones} {channel_word + ' ' if channel_word else ''}phone{'s' if n_phones != 1 else ''} so far."
    return f"""
  <section>
    <h2>How the numbers get here</h2>
    <div class="panel">
      <div class="flow">
        <div class="box"><b>1 · On the phone</b><small>The phone keeps counters in memory during a session.</small></div>
        <div class="box"><b>2 · CloudKit public database</b><small>One <code>UsageSession</code> record per session, written when the app goes to background. Random install ID. No name, email, or Apple Account.</small></div>
        <div class="box"><b>3 · scripts/usage_report.py</b><small>Pulls the month on the Mac and computes the splits.</small></div>
        <div class="box"><b>4 · scripts/usage_dashboard.py</b><small>Builds this whole page from the same pull, so every number agrees.</small></div>
      </div>
      <h3>What a record holds</h3>
<pre>UsageSession                             <span class="c">// record type, public database</span>
  installId                              <span class="c">// random id per phone, made once</span>
  startedAt / endedAt                    <span class="c">// session start and end time</span>
  coldStart                              <span class="c">// true if launched from a cold start</span>
  schema                     3 or 4
  app / ios / device                     <span class="c">// build number, iOS version, device model</span>
  libraryCount                           <span class="c">// size of the photo library</span>
  sessionSeconds                         <span class="c">// length of the session</span>
  daysSinceInstall
  country                                <span class="c">// from the device locale</span>
  photoPermissionAtStart                 <span class="c">// full, limited, or not asked</span>
  endReason                              <span class="c">// background, crashOrKill, or reopen</span>
  counts        {{ }}                      <span class="c">// JSON, action and event counts</span>
  facts         {{ }}                      <span class="c">// JSON, settings and device facts</span></pre>
      <p>About 3 KB per session.</p>
    </div>
  </section>

  <section>
    <h2>What this cannot tell you</h2>
    <div class="panel">
      <ul class="plain">
        <li>Which photo or video anything happened to. This is never sent.</li>
        <li>Who a person is. The install ID is a random number. A reinstall makes a new one.</li>
        <li>Devices not signed into iCloud. Their writes fail quietly and they are simply missing.</li>
        <li>Anything in real time. The script runs when you run it.</li>
        <li>{esc(sample_line)}</li>
        <li>Phones that ran a TestFlight build, or that installed before launch day, are left out.</li>
      </ul>
    </div>
  </section>"""


# ---------------------------------------------------------------------------
# Cross-checks -- run scripts/usage_report.py's own, independently written
# aggregation over the exact same session list, and fail loudly if it
# disagrees with this script's own numbers, rather than write a page
# nobody can trust.
# ---------------------------------------------------------------------------

def run_cross_checks(args, S, M, q1_check, pw_check=None):
    """Monkeypatches usage_report.fetch() to hand back this exact session
    list `S`, fakes sys.argv to match this run's --env/--month/--channel,
    and runs usage_report.main() for real, capturing its stdout. Parses
    that output and compares it to the numbers already on the page. This
    is a genuine cross-check against a second, separately maintained
    implementation of the same aggregation -- not two code paths in this
    file re-deriving the same sum from the same loop."""
    C = M["C"]
    orig_fetch, orig_argv = usage_report.fetch, sys.argv
    argv = ["usage_report.py", "--env", args.env, "--month", args.month]
    if args.channel != "all":
        argv += ["--channel", args.channel]
    usage_report.fetch = lambda env, month: S if month == args.month else []
    sys.argv = argv
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            usage_report.main()
    finally:
        usage_report.fetch, sys.argv = orig_fetch, orig_argv
    out = buf.getvalue()

    problems = []

    m = re.search(r"phones:\s*(\d+).*?sessions:\s*(\d+)", out)
    if not m:
        problems.append("usage_report.py printed no 'phones: N ... sessions: N' line to check against")
    else:
        rphones, rsessions = int(m.group(1)), int(m.group(2))
        if rphones != M["n_phones"]:
            problems.append(f"phones: usage_report.py printed {rphones} but the page has {M['n_phones']}")
        if rsessions != len(S):
            problems.append(f"sessions: usage_report.py printed {rsessions} but the page has {len(S)}")

    found_action_line = False
    for line in out.splitlines():
        lm = re.match(r"\s*(videos|photos)\s+((?:\w+=\d+\s*)+)$", line)
        if not lm:
            continue
        found_action_line = True
        mode = lm.group(1)
        for k, v in re.findall(r"(\w+)=(\d+)", lm.group(2)):
            expect, got = C.get(f"action.{mode}.{k}", 0), int(v)
            if expect != got:
                problems.append(f"action.{mode}.{k}: usage_report.py printed {got} but the page has {expect}")
    if not found_action_line:
        problems.append("usage_report.py printed no Q1 'videos ...' / 'photos ...' action line to check against")

    m = re.search(r"shrink sheet (\d+) cancel (\d+) started (\d+) done (\d+) failed (\d+)", out)
    if not m:
        problems.append("usage_report.py printed no shrink funnel line to check against")
    else:
        rsheet, rcancel, rstarted, rdone, rfailed = (int(x) for x in m.groups())
        for label, got, expect in (
            ("shrink sheet", rsheet, q1_check["sheet"]), ("shrink cancel", rcancel, q1_check["cancel"]),
            ("shrink started", rstarted, q1_check["started"]), ("shrink done", rdone, q1_check["done"]),
            ("shrink failed", rfailed, q1_check["failed"]),
        ):
            if got != expect:
                problems.append(f"{label}: usage_report.py printed {got} but the page has {expect}")

    m = re.search(r"TOTAL ([\d.]+) GB", out)
    if not m:
        problems.append("usage_report.py printed no 'TOTAL X GB' line to check against")
    else:
        rtotal, page_total = float(m.group(1)), C.get("bytesFreed.total", 0) / 1e9
        if abs(rtotal - page_total) > 0.005:
            problems.append(f"bytes freed TOTAL: usage_report.py printed {rtotal:.2f} GB but the page has {page_total:.2f} GB")

    if pw_check is not None:
        m = re.search(r"installs with plan data: (\d+)\s+scrolled: \d+ \([^)]*\)\s+saw the paywall: (\d+)", out)
        if not m:
            problems.append("usage_report.py printed no 'installs with plan data ... saw the paywall' line to check against")
        else:
            for label, got, expect in (("paywall installs", int(m.group(1)), pw_check["installs"]),
                                       ("paywall saw", int(m.group(2)), pw_check["saw"])):
                if got != expect:
                    problems.append(f"{label}: usage_report.py printed {got} but the page has {expect}")
        m = re.search(r"started a purchase: (\d+) installs", out)
        if not m:
            problems.append("usage_report.py printed no 'started a purchase' line to check against")
        elif int(m.group(1)) != pw_check["started"]:
            problems.append(f"paywall started: usage_report.py printed {m.group(1)} but the page has {pw_check['started']}")
        m = re.search(r"bought monthly: (\d+) installs.*?bought lifetime: (\d+) installs", out)
        if not m:
            problems.append("usage_report.py printed no 'bought monthly ... bought lifetime' line to check against")
        else:
            for label, got, expect in (("bought monthly", int(m.group(1)), pw_check["monthly"]),
                                       ("bought lifetime", int(m.group(2)), pw_check["lifetime"])):
                if got != expect:
                    problems.append(f"{label}: usage_report.py printed {got} but the page has {expect}")
        printed = {}
        for sm in re.finditer(r"^\s+(\w+)\s+shown=(\d+)\s+bought=(\d+) ", out, re.M):
            printed[sm.group(1)] = (int(sm.group(2)), int(sm.group(3)))
        if printed != pw_check["sources"]:
            problems.append(f"paywall by source: usage_report.py printed {printed} but the page has {pw_check['sources']}")

    if problems:
        sys.exit("CROSS-CHECK FAILED against usage_report.py -- not writing the dashboard:\n  " + "\n  ".join(problems))
    print(f"self-check: PASS (cross-checked against usage_report.py)   phones: {M['n_phones']}   sessions: {len(S)}")


def check_customers(M, S, customers_check, q1_check, tiles_check, q2_check):
    """Checks the Customers section's "All customers" row two ways:
    (1) it equals the sum of the individual phone rows, field by field,
    and (2) each field agrees with the matching total already shown
    elsewhere on the page (Q1's action bars, the shrink funnel's
    "Finished" step, the "Total space saved" tile, Health's crash/kill
    count, and the session count in the header). Also checks that Q2's
    "Daily reminder" phone count matches the Customers "x of N
    reminders on" count. Fails loudly, before the page is written,
    rather than publish numbers that disagree with themselves."""
    C, F = M["C"], M["F"]
    per_phone, all_f = customers_check["per_phone"], customers_check["all"]
    problems = []

    for key in ("n", "secs", "deletes", "shrinks", "keeps", "shares", "saved", "crashes"):
        summed = sum(f[key] for f in per_phone)
        if summed != all_f[key]:
            problems.append(f"Customers: All customers' {key} is {all_f[key]} but the phone rows sum to {summed}")

    for label, got, expect in (
        ("sessions", all_f["n"], len(S)),
        ("deletes", all_f["deletes"], tiles_check["cat_totals"]["delete"]),
        ("shrinks", all_f["shrinks"], q1_check["done"]),
        ("keeps", all_f["keeps"], tiles_check["cat_totals"]["keep"]),
        ("shares", all_f["shares"], tiles_check["cat_totals"]["share"]),
        ("bytes saved", all_f["saved"], C.get("bytesFreed.total", 0)),
        ("crashes", all_f["crashes"], F.get("endReason", {}).get("crashOrKill", 0)),
    ):
        if got != expect:
            problems.append(f"Customers {label}: All customers has {got} but the matching total on the page is {expect}")

    if q2_check["reminders_on"] != customers_check["reminders_on"] or q2_check["n_phones"] != customers_check["n_phones"]:
        problems.append(
            f"Q2 daily reminder is {q2_check['reminders_on']} of {q2_check['n_phones']} phones but "
            f"Customers has {customers_check['reminders_on']} of {customers_check['n_phones']} reminders on"
        )

    if problems:
        sys.exit("CUSTOMERS SELF-CHECK FAILED -- not writing the dashboard:\n  " + "\n  ".join(problems))
    print(f"customers self-check: PASS   phones: {customers_check['n_phones']}   sessions: {all_f['n']}")


# ---------------------------------------------------------------------------
# Page assembly
# ---------------------------------------------------------------------------

PAGE_CSS = """
  :root {
    --bg: #F6F5F1;
    --panel: #FFFFFF;
    --ink: #17191E;
    --ink-2: #5A5F6B;
    --ink-3: #8C919C;
    --line: #E1E0DA;
    --videos: #2F8F86;
    --photos: #C98A2B;
    --videos-soft: #D8ECE9;
    --photos-soft: #F3E6D0;
    --good: #2F8F86;
    --warn: #C98A2B;
    --sample: #B4462F;
    --sample-soft: #F7E2DC;
    color-scheme: light;
  }
  @media (prefers-color-scheme: dark) {
    :root:not([data-theme="light"]) {
      --bg: #0F1114;
      --panel: #171A1F;
      --ink: #EDEDEA;
      --ink-2: #A7ABB4;
      --ink-3: #6E737D;
      --line: #262A31;
      --videos: #5FC1B6;
      --photos: #E0A64B;
      --videos-soft: #1B3532;
      --photos-soft: #3A2C14;
      --good: #5FC1B6;
      --warn: #E0A64B;
      --sample: #E27A5F;
      --sample-soft: #3A1F18;
      color-scheme: dark;
    }
  }
  :root[data-theme="dark"] {
    --bg: #0F1114;
    --panel: #171A1F;
    --ink: #EDEDEA;
    --ink-2: #A7ABB4;
    --ink-3: #6E737D;
    --line: #262A31;
    --videos: #5FC1B6;
    --photos: #E0A64B;
    --videos-soft: #1B3532;
    --photos-soft: #3A2C14;
    --good: #5FC1B6;
    --warn: #E0A64B;
    --sample: #E27A5F;
    --sample-soft: #3A1F18;
    color-scheme: dark;
  }

  * { box-sizing: border-box; }
  body {
    margin: 0;
    background: var(--bg);
    color: var(--ink);
    font-family: "IBM Plex Sans", "Helvetica Neue", Arial, sans-serif;
    font-size: 15px;
    line-height: 1.5;
    padding-inline: 20px;
    padding-block: 32px 64px;
    font-variant-numeric: tabular-nums;
  }
  .wrap { max-width: 920px; margin: 0 auto; display: grid; gap: 28px; }

  h1, h2, h3 { font-family: "Sora", "IBM Plex Sans", sans-serif; text-wrap: balance; margin: 0; }
  h1 { font-size: 30px; font-weight: 700; letter-spacing: -0.01em; }
  h2 { font-size: 18px; font-weight: 600; }
  h3 { font-size: 14px; font-weight: 600; color: var(--ink-2); }
  p { margin: 0; max-width: 62ch; color: var(--ink-2); }
  .eyebrow { font-size: 11px; letter-spacing: 0.12em; text-transform: uppercase; color: var(--ink-3); font-weight: 600; }

  header { display: grid; gap: 10px; }
  .meta { display: flex; flex-wrap: wrap; gap: 8px 18px; color: var(--ink-2); font-size: 13px; align-items: center; }
  .sample {
    display: inline-flex; align-items: center; gap: 6px;
    background: var(--sample-soft); color: var(--sample);
    font-size: 11px; font-weight: 600; letter-spacing: 0.1em; text-transform: uppercase;
    padding: 4px 9px; border-radius: 4px;
  }
  .chip {
    display: inline-flex; align-items: center;
    background: var(--photos-soft); color: var(--warn);
    font-family: "IBM Plex Mono", monospace;
    font-size: 12px; font-weight: 600;
    padding: 2px 8px; border-radius: 4px;
  }

  .tiles { display: grid; grid-template-columns: repeat(3, 1fr); gap: 12px; }
  .tile { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; display: grid; gap: 6px; }
  .tile .q { font-size: 12px; color: var(--ink-3); font-weight: 500; }
  .tile .big { font-family: "Sora", sans-serif; font-size: 30px; font-weight: 600; line-height: 1.1; }
  .tile .note { font-size: 13px; color: var(--ink-2); }

  section { display: grid; gap: 14px; }
  .panel { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 18px 20px; display: grid; gap: 14px; }

  .legend { display: flex; gap: 16px; font-size: 12px; color: var(--ink-2); }
  .legend span::before { content: ""; display: inline-block; width: 10px; height: 10px; border-radius: 2px; margin-right: 6px; vertical-align: -1px; }
  .legend .v::before { background: var(--videos); }
  .legend .p::before { background: var(--photos); }

  .bars { display: grid; gap: 10px; }
  .row { display: grid; grid-template-columns: 96px 1fr 64px; gap: 12px; align-items: center; font-size: 13px; }
  .row .label { color: var(--ink); font-weight: 500; }
  .row .track { display: grid; gap: 3px; }
  .row .bar { height: 10px; border-radius: 3px; }
  .row .bar.v { background: var(--videos); }
  .row .bar.p { background: var(--photos); }
  .row .num { text-align: right; font-family: "IBM Plex Mono", monospace; font-size: 11px; line-height: 1.4; display: grid; gap: 0; }
  .row .num b { display: block; font-weight: 600; }
  .row .num b.v { color: var(--videos); }
  .row .num b.p { color: var(--photos); }

  .split { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
  .stack { display: flex; height: 26px; border-radius: 6px; overflow: hidden; }
  .stack div { display: flex; align-items: center; padding-inline: 10px; font-size: 12px; font-weight: 600; color: #0F1114; white-space: nowrap; }
  .stack .b { color: var(--ink); }
  .stack .c { background: var(--line); color: var(--ink-2); }
  .stack.vid .a { background: var(--videos); }
  .stack.vid .b { background: var(--videos-soft); }
  .stack.pho .a { background: var(--photos); }
  .stack.pho .b { background: var(--photos-soft); }

  .defaults { display: grid; gap: 8px; }
  .def { display: grid; grid-template-columns: 1fr auto; gap: 10px; align-items: center; font-size: 13px; padding: 8px 0; border-bottom: 1px solid var(--line); }
  .def:last-child { border-bottom: 0; }
  .def .k { color: var(--ink); }
  .def .k small { display: block; color: var(--ink-3); font-size: 12px; }
  .def .v { font-family: "IBM Plex Mono", monospace; font-size: 12px; color: var(--ink-2); }
  .def .v b { color: var(--ink); font-weight: 600; }

  .funnel { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; }
  .step { border: 1px solid var(--line); border-radius: 8px; padding: 12px; display: grid; gap: 4px; }
  .step .n { font-family: "Sora", sans-serif; font-size: 22px; font-weight: 600; }
  .step .t { font-size: 12px; color: var(--ink-2); }
  .step .pct { font-size: 11px; color: var(--ink-3); }

  .flow { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; align-items: stretch; }
  .flow .box { border: 1px dashed var(--line); border-radius: 8px; padding: 12px; font-size: 13px; display: grid; gap: 4px; }
  .flow .box b { font-weight: 600; }
  .flow .box small { color: var(--ink-3); font-size: 12px; }

  pre {
    margin: 0; background: var(--bg); border: 1px solid var(--line); border-radius: 8px;
    padding: 14px 16px; font-family: "IBM Plex Mono", monospace; font-size: 12.5px; line-height: 1.55;
    overflow-x: auto; color: var(--ink);
  }
  pre .c { color: var(--ink-3); }

  ul.plain { margin: 0; padding-left: 18px; color: var(--ink-2); display: grid; gap: 4px; }
  ul.plain li { max-width: 62ch; }

  .tablewrap { overflow-x: auto; }
  table { border-collapse: collapse; width: 100%; font-size: 12px; }
  th, td { padding: 6px 10px; border-bottom: 1px solid var(--line); text-align: left; vertical-align: top; }
  td { font-family: "IBM Plex Mono", monospace; color: var(--ink-2); }
  td:first-child, th:first-child { position: sticky; left: 0; background: var(--panel); color: var(--ink); font-family: inherit; }
  tr.group td { font-family: "Sora", sans-serif; font-weight: 600; color: var(--ink); background: var(--bg); }
  td.all { color: var(--ink); font-weight: 600; }

  details { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 18px 20px; display: grid; gap: 14px; }
  details > summary { cursor: pointer; font-family: "Sora", "IBM Plex Sans", sans-serif; font-size: 14px; font-weight: 600; color: var(--ink); }

  .tile.money { border-color: var(--good); }

  .daychart { display: flex; align-items: flex-end; gap: 3px; height: 120px; padding-top: 20px; }
  .dbar { flex: 1; min-width: 4px; background: var(--videos); border-radius: 3px 3px 0 0; position: relative; }
  .dbar.pending { background: repeating-linear-gradient(45deg, var(--line), var(--line) 3px, transparent 3px, transparent 6px); }
  .dbar-n { position: absolute; top: -18px; left: 0; right: 0; text-align: center; font-size: 10px; color: var(--ink-2); font-family: "IBM Plex Mono", monospace; }
  .daychart-labels { display: flex; gap: 3px; margin-top: 4px; }
  .daychart-labels span { flex: 1; min-width: 4px; text-align: center; font-size: 10px; color: var(--ink-3); }

  @media (max-width: 640px) {
    .tiles, .split, .funnel, .flow { grid-template-columns: 1fr; }
    .row { grid-template-columns: 84px 1fr 56px; }
    h1 { font-size: 26px; }
    .daychart, .daychart-labels { gap: 2px; }
    .dbar-n { font-size: 8px; }
  }
"""


def build_page(args, S, M, money_html, n_lifetime, tiles_html, q1_html, q2_html, reminder_html, apple_ads_html, health_html, location_html, customers_html, static_html, raw_fields_html, paywall_html="", sources_html="", onboarding_html=""):
    channel_label = CHANNEL_LABEL[args.channel]
    intro = CHANNEL_INTRO[args.channel]
    pulled = datetime.datetime.now(datetime.timezone.utc).strftime("%-d %b %Y %H:%M UTC")
    n_phones, n_sessions = M["n_phones"], len(S)
    lifetime_chip = (
        f'<span>{n_lifetime} customer{"s" if n_lifetime != 1 else ""} ever</span>'
        if n_lifetime is not None else ""
    )

    header = f"""
  <header>
    <div class="eyebrow">Cloudfull · anonymous usage · CloudKit public database</div>
    <h1>Cloudfull Usage Report</h1>
    <div class="meta">
      <span>{esc(channel_label)}</span>
      <span>{esc(month_name(args.month))}</span>
      <span>{n_phones} phone{'s' if n_phones != 1 else ''} this month</span>
      <span>{n_sessions} session{'s' if n_sessions != 1 else ''} this month</span>
      {lifetime_chip}
      <span>Pulled {esc(pulled)}</span>
    </div>
    <p>{esc(intro)}</p>
  </header>"""

    return f"""<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>Cloudfull Usage Report</title>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Sora:wght@500;600;700&family=IBM+Plex+Sans:wght@400;500;600&family=IBM+Plex+Mono:wght@400;500&display=swap">
<style>:root{{color-scheme:light;box-sizing:border-box;padding-top:env(safe-area-inset-top,0px);padding-bottom:env(safe-area-inset-bottom,0px)}}html{{scroll-padding-top:env(safe-area-inset-top,0px)}}body{{margin:0;padding:0;font:14px -apple-system,BlinkMacSystemFont,sans-serif}}img{{max-width:100%}}[hidden]:not([hidden=until-found i]){{display:none!important}}</style>
<style>{PAGE_CSS}</style>
</head>
<body>
<div class="wrap">{header}{money_html}{tiles_html}{q1_html}{q2_html}{reminder_html}{paywall_html}{onboarding_html}{apple_ads_html}{sources_html}{health_html}{location_html}{customers_html}{static_html}{raw_fields_html}
</div>
</body>
</html>
"""


def main():
    args = ARGS
    raw = load_sessions(args)
    S = filter_sessions(raw, args)
    M = compute_core(S)

    n_lifetime = None
    if args.channel == "appStore":
        lifetime_survivors, _ = determine_surviving_installs(raw, args.launch)
        n_lifetime = len(lifetime_survivors)

    money_html, money_warning = build_money(args)
    if money_warning:
        print(money_warning)

    tiles_html, tiles_check = build_tiles(M, S)
    q1_html, q1_check = build_q1(M, S)
    q2_html, q2_check = build_q2(M, S)
    reminder_html = build_reminder(M, S)
    paywall_html, pw_check = build_paywall(M, S)
    onboarding_rows, onboarding_scope = onboarding_sessions(raw, args)
    onboarding_html = build_onboarding_change(M, S, onboarding_rows, usage_report.report_asof(args.month), onboarding_scope, onboarding_cut(args))
    # The funnel filters by Los Angeles date itself, so it must not get the UTC day[:7] cut.
    funnel_rows, _ = usage_report.onboarding_scope(raw, args.channel, args.launch)
    funnel_rows = [dict(r, counts={k: v for k, v in r["counts"].items() if "@" not in k}) for r in funnel_rows]
    pull_start = usage_report.pull_start(args.launch if args.channel == "appStore" else None, args.month)
    age_asof = usage_report.report_asof(args.month)
    onboarding_html += build_first_paywall_funnel(funnel_rows, *usage_report.funnel_asof(args.month), start=pull_start, age_asof=age_asof)
    onboarding_html += build_a_and_new_b(funnel_rows, age_asof, pull_start)
    apple_ads_html = build_apple_ads(args, S)
    sources_html = build_sources(args)
    health_html = build_health(M, S)
    location_html, _loc_check = build_location(M, S)
    customers_html, customers_check = build_customers(M, S)
    raw_fields_html, _table_check = build_phone_table(S, M)
    static_html = build_static_sections(args, M["n_phones"])

    run_cross_checks(args, S, M, q1_check, pw_check)
    check_customers(M, S, customers_check, q1_check, tiles_check, q2_check)

    page = build_page(args, S, M, money_html, n_lifetime, tiles_html, q1_html, q2_html, reminder_html, apple_ads_html, health_html, location_html, customers_html, static_html, raw_fields_html, paywall_html, sources_html, onboarding_html)
    with open(args.out, "w", encoding="utf-8") as f:
        f.write(page)

    print(f"wrote {args.out}   phones: {M['n_phones']}   sessions: {len(S)}")


if __name__ == "__main__":
    main()
