#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the start test table (start_path_lines) of scripts/usage_report.py. Fake sessions only.

Run: python3 -m unittest discover -s scripts -p 'test_usage_start_paths.py'
"""
import contextlib, datetime, io, os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import printed, sess, source_of  # noqa: E402

APP, DAY = "1.3.15 (1)", "2027-01-04"
ASOF = datetime.date(2027, 1, 20)   # installs of DAY are 16 days old
TRIAL = {"purchase.monthly.trialStart": 1, "purchase.monthly.success": 1}
VIEW = {"paywall.shown.onboardingEnd": 1}


def inst(name, letter="A", counts=None, facts=None, day=DAY, source="apple", app=APP, dsi=0):
    f = {"onboardingFlowVersion": "2"}
    if letter: f.update({"start.path": letter, "start.pathSource": source})
    f.update(facts or {})
    return sess(name, app=app, day=day, counts={**VIEW, **(counts or {})}, facts=f, dsi=dsi)


def many(prefix, letter, n, buyers, **kw):
    return [inst(f"{prefix}{i}", letter, TRIAL if i < buyers else None,
                 {"daysToFirst.purchase": "0"} if i < buyers else None, **kw) for i in range(n)]


def text(S, asof=ASOF, **kw):
    return "\n".join(U.start_path_lines(S, asof, **kw))


def row(S, label, **kw):
    """The [A, B] cells of the first row that starts with `label` (the first table comes first)."""
    l = next(l for l in text(S, **kw).splitlines() if l.strip().startswith(label))
    return l[46:64].strip(), l[64:].strip()


class StartPaths(unittest.TestCase):
    def test_zero_installs_is_one_line(self):
        for S in ([], [inst("old", None, app="1.3.14 (1)")]):
            lines = [l for l in U.start_path_lines(S, ASOF) if l]
            self.assertEqual(lines, ["Start test: path A against path B (new App Store installs): no install has a letter yet"])

    def test_one_path_empty_does_not_divide_by_zero(self):
        S = [inst("a", "A")]
        self.assertEqual(row(S, "new installs with a letter"), ("1", "0"))
        self.assertEqual(row(S, "started a trial"), ("0 (0%)", "0 (–)"))
        self.assertIn("No interval", text(S))
        self.assertIn("too early to say", text(S))

    def test_a_and_b_counts(self):
        S = [inst("a1", "A", {**TRIAL, "bin.emptiedCount": 1, "firstPaid.monthly": 1}, {"daysToFirst.purchase": "0", "savings.outcome": "shown"}),
             inst("a2", "A", {"purchase.lifetime.success": 1}, {"daysToFirst.purchase": "1", "savings.outcome": "skip.notReady"}),
             inst("b1", "B", {"paywall.dismissed.from.onboardingEnd": 1, "paywall.shown.eachOpen": 3, "start.tip.swipe": 1,
                              "start.tip.emptyBin": 1, "start.cleared.shown": 1, "bin.emptiedCount": 1},
                  {"onboardingPaywallResult": "dismissed"}),
             inst("b2", "B", {"firstPaid.monthly": 1, "purchase.monthly.success": 1}, {"daysToFirst.purchase": "2"})]
        # A second session of b1 on a later day.
        S.append(inst("b1", "B", day="2027-01-06", dsi=2))
        want = {"new installs with a letter": ("2", "2"), "saw the first price": ("2 (100%)", "2 (100%)"),
                "closed the first price": ("-", "1 (50%)"), "saw the price again": ("-", "1 (50%)"),
                "tip done: swipe": ("-", "1 (50%)"), "tip done: keep": ("-", "0 (0%)"), "emptied the bin": ("1 (50%)", "1 (50%)"),
                '"You cleared" shown': ("-", "1 (50%)"), "numbers screen shown": ("1 (50%)", "0 (0%)"),
                "numbers screen skipped: notReady": ("1 (50%)", "0 (0%)"), "used the app on a later day": ("0 (0%)", "1 (50%)"),
                "started a trial": ("1 (50%)", "0 (0%)"), "paid monthly without": ("0 (0%)", "1 (50%)"),
                "bought lifetime": ("1 (50%)", "0 (0%)"), "paid monthly after": ("1 (50%)", "0 (0%)"),
                "first 7 days": ("100.0 (2/2)", "50.0 (1/2)")}
        for label, cells in want.items():
            self.assertEqual(row(S, label), cells, label)

    def test_coin_installs_are_counted_and_left_out_of_the_check(self):
        S = many("a", "A", 2, 0) + [inst("c", "A", TRIAL, {"daysToFirst.purchase": "0"}, source="coin")] + many("b", "B", 2, 1)
        self.assertEqual(row(S, "of these, letter from a coin"), ("1", "0"))
        t = text(S)
        main, check = t.split("CHECK:")
        self.assertIn("33.3 (1/3)", main)
        self.assertIn("0.0 (0/2)", check)
        self.assertIn("50.0 (1/2)", check)

    def test_incomplete_7_days(self):
        S = [inst("old", "A"), inst("new", "A", TRIAL, {"daysToFirst.purchase": "0"}, day="2027-01-18")]
        self.assertEqual(row(S, "first 7 days")[0], "0.0 (0/1)")
        self.assertEqual(row(S, "all installs so far")[0], "50.0 (1/2)")
        self.assertIn("NOT COMPLETE YET", text(S))

    def test_a_purchase_after_day_6_is_not_in_the_main_line(self):
        S = [inst("late", "A", TRIAL, {"daysToFirst.purchase": "7"}),
             inst("nofact", "B"), inst("nofact", "B", TRIAL, day="2027-01-13", dsi=9)]
        self.assertEqual(row(S, "first 7 days"), ("0.0 (0/1)", "0.0 (0/1)"))
        self.assertEqual(row(S, "all installs so far"), ("100.0 (1/1)", "100.0 (1/1)"))

    def test_no_letter_is_a_separate_count(self):
        S = [inst("a", "A"), inst("none", None),
             inst("oldbuild", None, app="1.3.14 (1)"),       # a version with no test
             inst("updated", None, dsi=30)]                  # not a new install
        T = U.start_path_counts(S, ASOF)
        self.assertEqual((len(T["A"]), len(T["B"]), T["noLetter"]), (1, 0, 1))
        self.assertIn("with NO letter (in neither column): 1", text(S))

    def test_testflight_simulator_debug_and_owner_are_left_out(self):
        sim = inst("sim", "B"); sim["device"] = "arm64"
        S = [inst("a", "A"),
             inst("tf", "B", facts={"installChannel": "testFlight"}),
             inst("dbg", "B", facts={"installChannel": "debug"}),
             sim,
             inst("owner", "B", facts={"entitlementAtOpen": "legacy"}),
             # a tester: one App Store session and one TestFlight session
             inst("tester", "B"), inst("tester", "B", facts={"installChannel": "testFlight"}, day="2027-01-05", dsi=1)]
        U.tag_channels(S)
        T = U.start_path_counts(S, ASOF)
        self.assertEqual((len(T["A"]), len(T["B"])), (1, 0))

    def test_installs_older_than_the_pull_are_left_out(self):
        S = [inst("a", "A", day="2027-01-02", dsi=5), inst("b", "B")]
        T = U.start_path_counts(S, ASOF, start="2027-01-01")
        self.assertEqual((len(T["A"]), len(T["B"]), T["beforePull"]), (0, 1, 1))


def shown(*screens): return {f"onboarding.screen.{s}.shown": 1 for s in screens}


def person(name, letter, counts=None, facts=None):
    """An install with exactly these counts (no price unless given)."""
    s = inst(name, letter, facts=facts)
    s["counts"] = dict(counts or {})
    s["photoPermissionAtStart"] = "notAsked"
    return s


PRICE = {"paywall.shown.onboardingEnd": 1}
CLOSED = {**PRICE, "paywall.dismissed.from.onboardingEnd": 1}
def tips(*names): return {**CLOSED, **{f"start.tip.{t}": 1 for t in names}}


class Stops(unittest.TestCase):
    # one path B person for each step
    B = {"early": shown("welcome"),
         "denied": {**shown("welcome", "allowAccess"), "photoPermission.denied": 1},
         "allowed": {"photoPermission.full": 1},
         "notifications": {"photoPermission.full": 1, **shown("notifications")},
         "keepBest": shown("notifications", "subscribe"),
         "numbers": shown("subscribe", "savings"),
         "price": {**shown("subscribe", "savings"), **PRICE},
         "noPrice": {**shown("subscribe"), "onboarding.completed": 1},
         "closed": CLOSED,
         "swiped": tips("swipe"),
         "someTools": tips("swipe", "keep", "share", "delete"),
         "allTools": tips("swipe", "keep", "share", "shrink", "delete"),
         "filter": tips("swipe", "keep", "filter"),
         "bin": tips("swipe", "filter", "bin"),
         "cleared": {**tips("bin", "emptyBin"), "bin.emptiedCount": 1, "start.cleared.shown": 1, "start.cleared.closed": 1},
         "priceAfterBin": {**tips("bin", "emptyBin"), "bin.emptiedCount": 1, "paywall.shown.hardGate": 1},
         "bought": {**tips("swipe"), **TRIAL}}

    def test_one_b_person_for_each_stop(self):
        self.assertEqual(set(self.B), {s for s, _, _ in U.START_STOPS})
        for step, counts in self.B.items():
            self.assertEqual(U.start_stop([person("b", "B", counts)], step == "bought"), step, step)

    def test_rows_add_up_to_the_installs(self):
        S = [person(f"b{i}", "B", c) for i, c in enumerate(self.B.values())]
        S += [person("a1", "A", shown("walkthrough")), person("a2", "A", PRICE), person("a3", "A", {**PRICE, **TRIAL})]
        T = U.start_path_counts(S, ASOF)
        lines = U.start_stop_lines(T["A"], T["B"], 0, 0)
        rows = [l for l in lines if any(l.strip().startswith(label) for _, label, _ in U.START_STOPS)]
        self.assertEqual(len(rows), len(U.START_STOPS))
        count = lambda c: 0 if c.strip() == "-" else int(c.split()[0])
        self.assertEqual(sum(count(l[46:64]) for l in rows), 3)
        self.assertEqual(sum(count(l[64:]) for l in rows), len(self.B))
        for l in rows: self.assertNotEqual(l[64:].strip(), "0 (0%)", l)

    def test_an_a_person(self):
        # path A has no B steps: a price it could not close is the end, whatever else was counted
        S = [person("a", "A", {**PRICE, "start.tip.swipe": 1, "bin.emptiedCount": 1})]
        self.assertEqual(U.start_stop(S), "price")
        self.assertEqual(row(S, "stopped at the first price"), ("1 (100%)", "0 (–)"))
        self.assertEqual(row(S, "closed the price, no swipe"), ("-", "0 (–)"))

    def test_the_furthest_step_over_all_sessions(self):
        S = [person("b", "B", tips("swipe")), inst("b", "B", {"start.tip.filter": 1}, day="2027-01-06", dsi=2)]
        self.assertEqual(U.start_path_counts(S, ASOF)["B"][0]["stop"], "filter")

    def test_a_person_without_a_letter(self):
        S = [inst("a", "A"), person("quit", None, shown("welcome")), person("later", None, shown("notifications"))]
        T = U.start_path_counts(S, ASOF)
        self.assertEqual((T["noLetter"], T["noLetterEarly"], len(T["A"]) + len(T["B"])), (2, 1, 1))
        self.assertIn("NO letter, not in the table: 2; of these, stopped before answering Allow access: 1.", text(S))


def buys(S, label):
    """The six cells (A trial, monthly, lifetime, B the same) of one row of the second table."""
    part = text(S).split("Where they started a trial or bought")[1]
    l = next(l for l in part.splitlines() if l.strip().startswith(label))
    cells = l[-66:]   # six cells of 11, after a label column as wide as the longest label
    return [int(cells[11 * i:11 * i + 11].split()[0]) for i in range(6)]


def trial_from(src): return {**TRIAL, f"purchase.monthly.from.{src}": 1}
def monthly_from(src): return {"purchase.monthly.success": 1, f"purchase.monthly.from.{src}": 1}
def lifetime_from(src): return {"purchase.lifetime.success": 1, f"purchase.lifetime.from.{src}": 1}


class Buys(unittest.TestCase):
    def test_a_purchase_from_each_source(self):
        for where, label in U.START_BUY_ROWS:
            src = "keep" if where == "other" else where
            for i, counts in enumerate((trial_from(src), monthly_from(src), lifetime_from(src))):
                want = [0] * 6
                want[3 + i] = 1
                self.assertEqual(buys([inst("b", "B", counts)], label), want, (where, i))

    def test_a_sale_with_no_source_is_unknown(self):
        S = [inst("a", "A", TRIAL), inst("b", "B", {"firstPaid.lifetime": 1})]
        self.assertEqual(buys(S, "other or unknown"), [1, 0, 0, 0, 0, 1])

    def test_a_trial_and_a_paid_month_in_one_session_are_not_guessed(self):
        S = [inst("b", "B", {"purchase.monthly.success": 2, "purchase.monthly.trialStart": 1,
                             "purchase.monthly.from.eachOpen": 1, "purchase.monthly.from.hardGate": 1})]
        for _, label in U.START_BUY_ROWS:
            self.assertEqual(buys(S, label), [0] * 6, label)
        self.assertIn("price at each open (old B; new B after price 8): a monthly sale that the keys cannot call trial or paid: A 0, B 1", text(S))

    def test_a_trial_and_a_later_paid_month_in_two_sessions(self):
        S = [inst("b", "B", trial_from("eachOpen")), inst("b", "B", monthly_from("hardGate"), day="2027-01-19", dsi=15)]
        self.assertEqual(buys(S, "price at each open"), [0, 0, 0, 1, 0, 0])
        self.assertEqual(buys(S, "no-close price"), [0, 0, 0, 0, 1, 0])

    def test_after_the_numbers_screen(self):
        S = [inst("a", "A", {**trial_from("onboardingEnd"), "purchase.monthly.trialStart.afterSavings": 1}),
             inst("b", "B", {**lifetime_from("onboardingEnd"), "purchase.lifetime.success.afterSavings": 1})]
        self.assertIn("trial starts A 1, B 0; lifetime A 0, B 1", text(S))

    def test_keys_of_the_tables_are_read(self):
        keys = [f"purchase.{p}.from.{s}" for p in U.PLAN_NAMES for s, _ in U.START_BUY_ROWS if s != "other"]
        keys += ["paywall.shown.hardGate", "purchase.monthly.trialStart.afterSavings", "onboarding.screen.savings.shown",
                 "purchase.monthly.trialStart", "purchase.monthly.100.trialStart"]
        for k in keys:
            self.assertTrue(U.count_is_read(k, set(), []), k)


class Verdict(unittest.TestCase):
    def test_under_100_complete_is_too_early_even_with_a_clear_gap(self):
        self.assertEqual(U.start_verdict(0, 99, 50, 500), "too early to say")
        self.assertIn("too early to say", text(many("a", "A", 99, 0) + many("b", "B", 100, 50)))

    def test_interval_with_zero_is_too_early(self):
        self.assertEqual(U.start_verdict(10, 200, 12, 200), "too early to say")

    def test_a_clear_gap_names_the_higher_path(self):
        self.assertEqual(U.start_verdict(5, 200, 40, 200), "B is higher than A")
        self.assertEqual(U.start_verdict(40, 200, 5, 200), "A is higher than B")
        self.assertIn("Result: B is higher than A.", text(many("a", "A", 100, 2) + many("b", "B", 100, 30)))

    def test_incomplete_installs_do_not_count_toward_100(self):
        S = many("a", "A", 100, 0) + many("b", "B", 100, 50, day="2027-01-18")
        self.assertIn("too early to say", text(S))

    def test_newcombe(self):
        lo, hi = U.newcombe_diff(48, 80, 56, 70)   # Newcombe 1998 example: 56/70 - 48/80
        self.assertAlmostEqual(lo, 0.0524, places=4)
        self.assertAlmostEqual(hi, 0.3339, places=4)
        self.assertIsNone(U.newcombe_diff(0, 0, 1, 10))


class SeenEverything(unittest.TestCase):
    def test_counts_installs_not_visits(self):
        new = "1.3.16 (1)"
        S = [inst("a", app=new, counts={"postsSeen.videos": 9, "seenAllPage.videos.reached": 3, "seenAllPage.videos.startAgain": 1}),
             inst("a", app=new, counts={"postsSeen.videos": 2, "seenAllPage.videos.reached": 1}),
             inst("b", app=new, counts={"postsSeen.videos": 5}),
             inst("c", app=new, counts={"postsSeen.photos": 5, "seenAllPage.photos.reached": 1, "seenAllPage.photos.toVideos": 1}),
             inst("old", app="1.3.15 (1)", counts={"postsSeen.videos": 5})]
        videos, photos = U.seen_everything_lines(S)
        self.assertIn("videos: 1 of 2 installs", videos)
        self.assertIn("4 times", videos)
        self.assertIn("Start again: 1 installs", videos)
        self.assertIn("other feed: 0 installs", videos)
        self.assertIn("photos: 1 of 1 installs", photos)
        self.assertIn("other feed: 1 installs", photos)

    def test_nobody_yet(self):
        self.assertEqual(U.seen_everything_lines([inst("a", counts={"postsSeen.videos": 5})]), ["  seen everything: nobody yet"])


class Keys(unittest.TestCase):
    def test_every_new_key_counts_as_read(self):
        keys = [f"start.tip.{t}" for t in U.START_TIPS] + ["start.cleared.shown", "start.cleared.closed", "start.firstFilter.dropped",
                "start.firstFilter.finished",
                "seenAllPage.videos.reached", "seenAllPage.videos.startAgain",
                "seenAllPage.photos.reached", "seenAllPage.photos.startAgain",
                "seenAllPage.videos.toPhotos", "seenAllPage.photos.toVideos",
                "paywall.shown.eachOpen", "purchase.monthly.from.eachOpen", "purchase.lifetime.from.eachOpen",
                "paywall.dismissed.from.eachOpen", "firstPaid.monthly.from.eachOpen"]
        for k in keys:
            self.assertTrue(U.count_is_read(k, set(), []), k)
        self.assertFalse(U.count_is_read("start.tip.swpie", set(), []))


# ---------------------------------------------------------------------------
# A next to new B (1.3.15)
# ---------------------------------------------------------------------------
def nb(name, counts=None, facts=None, **kw):
    """A new B install with exactly these counts."""
    s = inst(name, "B", facts=facts, source="all", **kw)
    s["counts"] = dict(counts or {})
    s["photoPermissionAtStart"] = "notAsked"
    return s


def old_a(name, app="1.3.9 (1)", counts=None, facts=None, **kw):
    return inst(name, None, counts, facts, app=app, **kw)


def day0(facts=None): return {"daysToFirst.purchase": "0", **(facts or {})}


class NewBGroups(unittest.TestCase):
    def test_a_is_letter_a_and_new_installs_of_134_to_1313(self):
        S = [inst("a", "A"), old_a("first", "1.3.4 (1)"), old_a("last", "1.3.13 (1)"),
             old_a("early", "1.3.3 (1)"), old_a("test", "1.3.14 (1)"),
             old_a("later", dsi=2, day="2027-01-06"),                 # the first session is not on day 0
             old_a("cut", day="2027-01-02", dsi=5),                   # older than the pull
             old_a("owner", facts={"entitlementAtOpen": "legacy"})]
        T = U.start_path_counts(S, ASOF, start="2027-01-01")
        self.assertEqual((len(T["A"]), len(T["oldA"]), len(T["newB"]), T["beforePullNew"]), (1, 2, 0, 1))
        self.assertEqual([len(G) for _, G in U.ab_columns(T)], [3, 0, 0])
        t = "\n".join(U.new_b_lines(S, ASOF, "2027-01-01"))
        self.assertIn("A: 3 installs (versions 1.3.13=1, 1.3.15=1, 1.3.4=1); with a letter: 1; median age 16 days", t)
        self.assertIn("left out: 1 install(s) older than the first day of this pull", t)
        self.assertIn("this pull starts on 2027-01-01", t)

    def test_new_b_has_its_own_column_and_mixed_is_in_none(self):
        S = [inst("a", "A"), inst("old", "B"), nb("new"), nb("mixed", app="1.3.14 (1)")]
        T = U.start_path_counts(S, ASOF)
        self.assertEqual([len(T[k]) for k in ("A", "B", "newB", "mixedB")], [1, 1, 1, 1])
        self.assertEqual(row(S, "new installs with a letter"), ("1", "1"))      # the old table: B is old B
        self.assertIn("B here is old B (1.3.14)", text(S))
        t = "\n".join(U.new_b_lines(S, ASOF))
        self.assertIn("Mixed installs (new B whose first session is below 1.3.15), in no column: 1.", t)
        self.assertIn("  new B: 1 installs (versions 1.3.15=1)", t)
        self.assertIn("New B only (1 installs", t)

    def test_new_b_does_not_add_a_no_letter_version(self):
        S = [inst("a", "A", app="1.3.14 (1)"), nb("new"), old_a("fork", "1.3.15 (1)")]
        self.assertEqual(U.start_path_counts(S, ASOF)["noLetter"], 0)

    def test_no_new_b_and_no_a(self):
        self.assertEqual([l for l in U.new_b_lines([], ASOF) if l],
                         ["A next to new B. A = letter A plus new installs of 1.3.4 to 1.3.13 (before the test): no install yet"])


FEED = {"onboarding.completed": 1}
def bin_done(**more): return {**FEED, "bin.emptiedCount": 1, "start.tip.emptyBin": 1, "start.cleared.shown": 1, **more}
ALL3 = {"start.tip.share": 1, "start.tip.shrink": 1, "start.tip.delete": 1}


class NewBSteps(unittest.TestCase):
    # one new B person for each row: (counts, facts)
    P = {"early": (shown("welcome"), {}),
         "denied": ({"photoPermission.denied": 1}, {}),
         "allowed": ({"photoPermission.full": 1}, {}),
         "noSwipe": (FEED, {}),
         "swiped": ({**FEED, "swipes.videos": 3}, {}),
         "someTools": ({**FEED, "start.tip.keep": 1, "start.tip.share": 1, "start.tip.delete": 1}, {}),
         "allTools": ({**FEED, **ALL3}, {}),
         "filter": ({**FEED, "start.tip.filter": 1}, {}),
         "bin": ({**FEED, **ALL3, "start.tip.bin": 1}, {}),
         "noPrice48": ({**FEED, "start.tip.swipe": 1, "start.noBin.hardPrice.shown": 2, "paywall.shown.hardGate": 1}, {}),
         "noPricePlan": ({**FEED, "paywall.shown.hardGate": 1}, {}),
         "cleared": (bin_done(), {}),
         "notifications": (bin_done(**{"start.later.started": 1}), {"start.later.stage": "notifications"}),
         "keepBest": ({"photoPermission.full": 1, "onboarding.screen.subscribe.shown": 1}, {}),
         "moneyStep": (bin_done(), {"start.later.stage": "subscribe"}),
         "savings": (bin_done(), {"start.later.stage": "savings"}),
         "tailDone": (bin_done(**{"start.later.done": 1}), {"start.later.stage": "done"}),
         "price8": (bin_done(**{"paywall.shown.onboardingEnd": 1}), {"start.later.stage": "price"}),
         "closed8": (bin_done(**{"start.later.done": 1, "paywall.shown.onboardingEnd": 1}),
                     {"start.later.stage": "done", "onboardingPaywallResult": "dismissed"}),
         "priceAgain": (bin_done(**{"paywall.shown.onboardingEnd": 1, "paywall.shown.eachOpen": 2}), {"start.later.stage": "price"}),
         "hardAfterBin": (bin_done(**{"paywall.shown.onboardingEnd": 1, "paywall.shown.eachOpen": 1, "paywall.shown.hardGate": 1,
                                      "start.afterBin.over": 1}), {"start.later.stage": "done", "onboardingPaywallResult": "dismissed"}),
         "hadPlan": (bin_done(), {"onboardingPaywallResult": "autoSkipped"}),
         "bought": ({**bin_done(), **TRIAL}, {})}

    def people(self):
        return [nb(step, counts, facts) for step, (counts, facts) in self.P.items()]

    def test_every_row_once_and_the_rows_add_up(self):
        self.assertEqual(set(self.P), {s for s, _ in U.NEW_B_STEPS})
        for step, (counts, facts) in self.P.items():
            self.assertEqual(U.new_b_step([nb("x", counts, facts)], step == "bought"), step, step)
        T = U.start_path_counts(self.people(), ASOF)
        B = U.new_b_step_table(T, datetime.date(2027, 1, 5))
        self.assertEqual(B["names"], ["yesterday", "last 7 days", "month to date", "all"])
        self.assertEqual(B["n"], [len(self.P)] * 4)
        main = [cells for _, cells, part in B["rows"] if not part]
        self.assertEqual(len(main), len(U.NEW_B_STEPS))
        self.assertEqual(main, [[1, 1, 1, 1]] * len(U.NEW_B_STEPS))
        self.assertIn("): PASS", "\n".join(U.new_b_step_lines(T, datetime.date(2027, 1, 5))))
        # outside the day windows: only "all"
        self.assertEqual(U.new_b_step_table(T, datetime.date(2027, 3, 1))["n"], [0, 0, 0, len(self.P)])

    def test_the_sum_check_can_fail(self):
        T = U.start_path_counts([nb("x", FEED)], ASOF)
        T["newB"][0]["newStep"] = "bogus"
        with self.assertRaises(ValueError): U.new_b_step_table(T, ASOF)

    def test_the_48_hour_row_is_split(self):
        S = [nb("x", {**FEED, "start.tip.share": 1, "start.noBin.hardPrice.shown": 1}),
             nb("y", FEED)]
        rows = {label.strip(): cells[-1] for label, cells, part in
                U.new_b_step_table(U.start_path_counts(S, ASOF), ASOF)["rows"] if part}
        self.assertEqual(rows, {"of these: used 1 to 3 tools": 1})

    def test_restored_and_a_plan(self):
        for counts, facts in (({"restore.restored.from.hardGate": 1}, {}), ({}, {"onboardingPaywallResult": "restored"}),
                              ({}, {"onboardingPaywallResult": "unlockedElsewhere"}), ({}, {"entitlementAtOpen": "monthly"})):
            self.assertEqual(U.new_b_step([nb("x", {**FEED, "paywall.shown.hardGate": 1, **counts}, facts)]), "hadPlan", (counts, facts))

    def test_no_step_waits_for_the_keep_tip(self):
        self.assertEqual(U.new_b_step([nb("x", {**FEED, **ALL3})]), "allTools")
        old = person("b", "B", tips("swipe", "share", "shrink", "delete"))
        self.assertEqual(U.start_stop([old]), "allTools")                       # 1.3.15: there is no Keep tip
        self.assertEqual(U.start_stop([{**old, "app": "1.3.14 (1)"}]), "someTools")   # 1.3.14 had it


# The counters of one new B install at each place it can stop, as the app writes them from 1.3.15: they add up
# along the way. (counts, facts, the one row of the step table)
def _upto(*screens):
    """Each screen shown, and left with Continue except the last."""
    c = {f"onboarding.screen.{s}.shown": 1 for s in screens}
    c.update({f"onboarding.screen.{s}.continue": 1 for s in screens[:-1]})
    return c

PART_ONE = ("welcome", "whatItDoes", "allowAccess", "subscribe")
ALLOWED = {**_upto(*PART_ONE), "photoPermission.full": 1}
IN_FEED = {**ALLOWED, "onboarding.screen.subscribe.continue": 1, "onboarding.completed": 1, "onboarding.feedRevealed.videos.ready": 1}
IN_BIN = {**IN_FEED, "start.tip.swipe": 1, "start.tip.delete": 1, "start.tip.bin": 1}
CLEARED = {**IN_BIN, "bin.emptiedCount": 1, "start.tip.emptyBin": 1, "start.cleared.shown": 1}
NOTIFY = {**CLEARED, "start.cleared.closed": 1, "start.later.started": 1, "onboarding.screen.notifications.shown": 1}
MONEY = {**NOTIFY, "onboarding.screen.notifications.skip": 1}
CHAT = {**MONEY, "savingsPath.due": 1, "savingsPath.shown": 1, **_upto("savingsPay", "savingsGoal", "savingsChat")}
PILE = {**MONEY, "savingsPath.due": 1, "savingsPath.shown": 1, **_upto("savingsPay", "savingsGoal", "savingsAmount", "savingsPile")}
PRICE = {**MONEY, "paywall.shown.onboardingEnd": 1}
STAGE = lambda word: {"start.later.stage": word}
JOURNEYS = {
    "Welcome": (_upto("welcome"), {}, "early"),
    "What it does": (_upto("welcome", "whatItDoes"), {}, "early"),
    "Allow access": (_upto("welcome", "whatItDoes", "allowAccess"), {}, "early"),
    "denied": ({**_upto("welcome", "whatItDoes", "allowAccess"), "photoPermission.denied": 1}, {}, "denied"),
    "Keep the best": (ALLOWED, {}, "keepBest"),
    "feed, no swipe": (IN_FEED, {}, "noSwipe"),
    "swiped": ({**IN_FEED, "start.tip.swipe": 1}, {}, "swiped"),
    "bin": (IN_BIN, {}, "bin"),
    "You cleared": (CLEARED, {}, "cleared"),
    "Notifications": (NOTIFY, STAGE("notifications"), "notifications"),
    "money step": (MONEY, STAGE("subscribe"), "moneyStep"),
    "Savings chat": (CHAT, STAGE("savings"), "savings"),
    "Savings pile": (PILE, STAGE("savings"), "savings"),
    "price": (PRICE, STAGE("price"), "price8"),
    "bought": ({**PRICE, "purchase.lifetime.success": 1}, STAGE("price"), "bought"),
    "a payer": ({**MONEY, "onboarding.autoSkip.subscribe": 1, "start.later.done": 1},
                {**STAGE("done"), "onboardingPaywallResult": "autoSkipped"}, "hadPlan"),
}


class KeepTheBestFirst(unittest.TestCase):
    def test_each_place_to_stop_is_in_one_right_row(self):
        labels = dict(U.NEW_B_STEPS)
        for name, (counts, facts, step) in JOURNEYS.items():
            T = U.start_path_counts([nb("x", counts, facts)], ASOF)
            rows = [(label.strip(), cells[-1]) for label, cells, part in U.new_b_step_table(T, ASOF)["rows"] if not part]
            self.assertEqual([label for label, n in rows if n], [labels[step]], name)
            self.assertEqual(sum(n for _, n in rows), 1, name)
        S = [nb(name, counts, facts) for name, (counts, facts, _) in JOURNEYS.items()]
        B = U.new_b_step_table(U.start_path_counts(S, ASOF), ASOF)
        self.assertEqual(sum(cells[-1] for _, cells, part in B["rows"] if not part), len(JOURNEYS))

    def test_the_order_of_the_rows(self):
        order = [s for s, _ in U.NEW_B_STEPS]
        self.assertEqual(order[:5], ["early", "denied", "allowed", "keepBest", "noSwipe"])
        self.assertEqual(order[order.index("cleared"):order.index("cleared") + 4], ["cleared", "notifications", "moneyStep", "savings"])

    def test_a_price_or_a_savings_screen_wins_over_the_money_step(self):
        self.assertEqual(U.new_b_step([nb("x", CHAT, STAGE("subscribe"))]), "savings")
        self.assertEqual(U.new_b_step([nb("x", PRICE, STAGE("subscribe"))]), "price8")

    def test_allowed_with_no_keep_the_best(self):
        self.assertEqual(U.new_b_step([nb("x", {"photoPermission.full": 1})]), "allowed")

    def test_a_post_behind_keep_the_best_is_not_scrolled(self):
        by = {"stopped": [nb("stopped", {**ALLOWED, "postsSeen.videos": 1})],
              "no swipe": [nb("no swipe", {**IN_FEED, "postsSeen.videos": 1})],
              "swiped": [nb("swiped", {**IN_FEED, "postsSeen.videos": 1}), nb("swiped", {"swipes.videos": 2, "postsSeen.videos": 3})],
              "photos": [inst("photos", "A", {"swipes.photos": 1})]}
        self.assertEqual(U.scrolled_installs(by), 2)
        self.assertEqual(U.new_b_step(by["stopped"]), "keepBest")

    def test_when_is_the_first_session_of_the_last_step(self):
        def at(name, counts, day, dsi, before, facts=None):
            return nb(name, counts, {"sessionsBefore": str(before), **(facts or {})}, day=day, dsi=dsi)
        S = [at("a", IN_FEED, DAY, 0, 0), at("a", {"bin.emptiedCount": 1, "start.cleared.shown": 1}, "2027-01-06", 2, 3),
             at("a", {"start.cleared.shown": 1}, "2027-01-09", 5, 8),
             at("b", IN_FEED, DAY, 0, 0), at("b", {"bin.emptiedCount": 1, "start.cleared.shown": 1}, "2027-01-08", 4, 4),
             at("c", ALLOWED, DAY, 0, 0), at("c", {}, "2027-01-10", 6, 1)]
        T = U.start_path_counts(S, ASOF)
        B = U.new_b_step_table(T, ASOF)
        when = {label: w for (label, _, _), w in zip(B["rows"], B["when"])}
        labels = dict(U.NEW_B_STEPS)
        self.assertEqual(when[labels["cleared"]], ("3", "4.5"))   # day 2 and day 4; sessions 4 and 5
        self.assertEqual(when[labels["keepBest"]], ("0", "1"))
        self.assertEqual(when[labels["bought"]], ("-", "-"))
        line = line_of(U.new_b_step_lines(T, ASOF), "  " + labels["cleared"])
        self.assertEqual(line.split()[-2:], ["3", "4.5"])

    def test_every_step_has_keys_for_when(self):
        self.assertEqual(set(U.NEW_B_STEP_KEYS), {s for s, _ in U.NEW_B_STEPS})
        for name, (counts, facts, step) in JOURNEYS.items():
            self.assertEqual(U.new_b_step_when([nb("x", counts, {"sessionsBefore": "0", **facts})], step), (0, 1), name)

    def test_onboarding_funnel_has_one_block_per_group(self):
        a = {**_upto("welcome", "whatItDoes", "howItWorks", "allowAccess", "walkthrough", "notifications", "subscribe")}
        S = [inst("a", "A", a), inst("o", "B", a), nb("n", CHAT)]
        out = funnel(S)
        blocks = {}
        for l in out.splitlines():
            if l.startswith("  -- "): blocks[l[5:].split(" (")[0]] = seen = []
            elif blocks and " went on=" in l: seen.append(l.split(":")[0].strip())
            elif blocks and l.strip() == "after the first Empty Bin:": seen.append("BIN")
        old = ["welcome", "whatItDoes", "howItWorks", "allowAccess", "walkthrough", "notifications", "subscribe"]
        self.assertEqual(blocks, {"A and no letter": old, "old B": old,
                                  "new B": ["welcome", "whatItDoes", "allowAccess", "subscribe", "BIN", "notifications",
                                            "savingsPay", "savingsGoal", "savingsChat"]})
        self.assertEqual(out.count("For new B, Keep the best comes before the feed. Notifications and savings come after the first Empty Bin."), 1)

    def test_onboarding_funnel_with_one_old_group_has_no_group_line(self):
        out = funnel([inst("a", "A", _upto("welcome"))])
        self.assertNotIn("  -- ", out)
        self.assertNotIn("after the first Empty Bin", out)


def funnel(S):
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf): U.print_onboarding_funnel(S)
    return buf.getvalue()


def nb_buys(S, label):
    """The three cells (trial, monthly, lifetime) of one row of the new B buy table."""
    part = "\n".join(U.new_b_lines(S, ASOF)).split("New B, where they started a trial or bought")[1]
    l = next(l for l in part.splitlines() if l.strip().startswith(label))
    return [int(l[-33:][11 * i:11 * i + 11].split()[0]) for i in range(3)]


class NewBBuys(unittest.TestCase):
    def test_three_sources_and_the_price_that_lost_its_x(self):
        S = [nb("open", trial_from("eachOpen")), nb("tail", lifetime_from("onboardingEnd")),
             nb("hard", monthly_from("hardGate")),
             nb("turned", {**lifetime_from("eachOpen"), "start.afterBin.over": 1}),
             nb("turned8", {**monthly_from("onboardingEnd"), "start.afterBin.over": 1}),
             nb("both", {**monthly_from("eachOpen"), "start.afterBin.over": 1, "paywall.shown.hardGate": 1})]
        labels = dict(U.START_BUY_ROWS)
        self.assertEqual(nb_buys(S, labels["onboardingEnd"]), [0, 0, 1])
        self.assertEqual(nb_buys(S, labels["eachOpen"]), [1, 1, 0])
        self.assertEqual(nb_buys(S, labels["hardGate"]), [0, 1, 0])
        self.assertEqual(nb_buys(S, U.TURNED_BUY_ROW[1]), [0, 1, 1])
        # the old table has no such row, and it does not hold new B
        self.assertNotIn(U.TURNED_BUY_ROW[1], text(S + [inst("a", "A")]))


def line_of(lines, start): return next(l for l in lines if l.startswith(start))


class NewBMainLines(unittest.TestCase):
    def test_both_main_lines(self):
        S = [inst("a1", "A", {**TRIAL, "onboarding.completed": 1}, day0()), inst("a2", "A", FEED),
             nb("n1", {**FEED, **TRIAL}, day0()), nb("n2", FEED), nb("n3", shown("welcome")), nb("n4", shown("welcome"))]
        S_ = U.ab_summary(U.start_path_counts(S, ASOF))
        self.assertEqual((S_["A"]["week"]["won"], S_["A"]["week"]["n"], S_["new B"]["week"]["won"], S_["new B"]["week"]["n"]), (1, 2, 1, 4))
        self.assertEqual((S_["new B"]["week"]["wonAllowed"], S_["new B"]["week"]["allowed"]), (1, 2))
        lines = U.new_b_lines(S, ASOF)
        first = line_of(lines, "    per 100 installs ")
        self.assertIn("50.0 (1/2)", first)
        self.assertIn("25.0 (1/4)", first)
        self.assertIn("50.0 (1/2)", line_of(lines, "    per 100 installs that allowed Photos"))
        self.assertIn("    new B minus A: -25.0 per 100", "\n".join(lines))
        self.assertIn("    Result: too early to say.", lines)

    def test_the_result_names_new_b(self):
        self.assertEqual(U.start_verdict(5, 200, 40, 200, "A", "new B"), "new B is higher than A")
        self.assertEqual(U.start_verdict(40, 200, 5, 200, "A", "new B"), "A is higher than new B")

    def test_block_1_has_days_0_to_6_of_complete_installs_only(self):
        late = {"swipes.videos": 1, "bin.emptiedCount": 1, "paywall.shown.hardGate": 1}
        S = [nb("n", FEED), nb("n", late, day="2027-01-11", dsi=7), nb("young", {**FEED, **late}, day="2027-01-18")]
        N = U.ab_summary(U.start_path_counts(S, ASOF))["new B"]
        self.assertEqual((N["installs"], N["complete"], N["week"]["n"], N["ever"]["n"]), (2, 1, 1, 2))
        self.assertEqual([N["week"]["rows"][k] for k in ("feed", "swiped", "emptied", "price", "later")], [1, 0, 0, 0, 0])
        self.assertEqual([N["ever"]["rows"][k] for k in ("feed", "swiped", "emptied", "price", "later")], [2, 2, 2, 2, 1])

    def test_a_price_from_settings_is_a_price(self):
        self.assertFalse(U.ab_flags([sess("s", app=APP, day=DAY, counts=FEED)])["price"])
        self.assertTrue(U.ab_flags([sess("s", app=APP, day=DAY, counts={**FEED, "paywall.shown.settings": 1})])["price"])

    def test_a_payment_on_day_9_after_a_trial_is_in_the_14_day_line_only(self):
        paid = {"firstPaid.monthly": 1}
        S = [nb("d9", TRIAL, day0()), nb("d9", paid, day0({"daysToFirst.paid": "9"}), day="2027-01-13", dsi=9),
             nb("d14", TRIAL, day0()), nb("d14", paid, day0({"daysToFirst.paid": "14"}), day="2027-01-18", dsi=14)]
        N = U.ab_summary(U.start_path_counts(S, ASOF))["new B"]
        self.assertEqual((N["paidBy13"], N["mature14"]), (1, 2))
        self.assertEqual((N["week"]["rows"]["trial"], N["week"]["rows"]["paidNoTrial"], N["ever"]["paid"]), (2, 0, 2))
        self.assertIn("50.0 (1/2)", line_of(U.new_b_lines(S, ASOF), "  paid monthly after a trial (14+ days old)"))


class NewBElsewhere(unittest.TestCase):
    def test_new_b_only_lines(self):
        S = [nb("x", {**FEED, "start.freeTime.over": 1, "start.noBin.hardPrice.shown": 1}),
             nb("y", bin_done(**{"paywall.shown.onboardingEnd": 1, "paywall.dismissed.from.onboardingEnd": 1,
                                 "paywall.shown.eachOpen": 1, "start.afterBin.over": 1, "paywall.shown.hardGate": 1,
                                 "start.later.started": 1, "start.later.resumedAt.subscribe": 2, "savings.paywallDue": 1,
                                 "savings.skip.notReady": 1, "onboarding.screen.notifications.shown": 1,
                                 "onboarding.notifications.timePicked": 1, "ads.sent.meta.firstItemInBin": 1,
                                 "ads.sent.google.firstEmptyBin": 1, **lifetime_from("onboardingEnd"),
                                 "firstPaid.lifetime": 1, "firstPaid.lifetime.from.onboardingEnd": 1}),
                {"start.later.stage": "price", "savings.outcome": "skip.notReady", "savings.estimateMs": "900",
                 "daysToFirst.purchase": "3"})]
        t = "\n".join(U.new_b_lines(S, ASOF))
        for part in ("saw a price with an X at a later open (after price 8): 1 (50%)",
                     "price 8 shown to 1, closed 1; 48 h after price 8 over 1; saw the no-X price for that reason 1", "48 h over, bin not emptied: 1 (50%)",
                     "saw the price with no X for that reason: 1 (50%)", "tail started: 1 (50%)", "price=1  done=0",
                     "tail continued after a relaunch: 1 installs (times: notifications=0  at the money step=2)",
                     "shown to 1, moved the time wheel 1", "savings: due 1  shown 0", "notReady=1", "estimate median 900 ms (n=1)",
                     "Message-me sheet (shown once", "payers: 1   monthly=0  lifetime=1", "onboardingEnd=1",
                     "meta firstItemInBin=1 firstEmptyBin=0", "google firstItemInBin=0 firstEmptyBin=1"):
            self.assertIn(part, t, part)
        self.assertNotIn("BEFORE (no sheet)", t)

    def test_payers_money_and_paid_events_still_hold_new_b(self):
        paid = {"firstPaid.monthly": 1, "firstPaid.monthly.100": 1, "purchase.monthly.success": 1, "ads.sent.meta.paid": 1,
                "ads.paid.accepted": 1, "paywall.shown.onboardingEnd": 1, "onboarding.shown": 1, "onboarding.completed": 1}
        S = [nb("n", paid, {"daysToFirst.paid": "2", "daysToFirst.purchase": "2", "onboardingPaywallResult": "purchased"})]
        asof = datetime.date(2027, 3, 1)
        O = U.onboarding_change(S, asof)
        P = O["per"]["2"]
        self.assertEqual((P["payers"], P["within7Mature"], P["mature30"], P["moneyPayers"]), (1, 1, 1, 1))
        self.assertGreater(P["money"], 0)
        self.assertEqual((O["pay"]["firstPaidInstalls"]["monthly"], O["pay"]["metaPaid"], O["pay"]["accepted"]), (1, 1, 1))
        self.assertEqual((O["paywall"]["shown"], O["cost"]["past"], O["newB"]["n"]), (0, 0, 1))
        self.assertEqual((O["newB"]["per"]["new B"]["payers"], O["newB"]["per"]["all others"]["n"]), (1, 0))
        out = printed(S, asof)
        self.assertIn("flow 2, new B: payers within 7 days: 1/1", out)
        self.assertIn("flow 2, all others: n/a", out)
        self.assertIn("new B installs: 1. They count in payers", out)

    def test_numbers_screen_tables_leave_new_b_out(self):
        other = inst("a", "A", {"savings.paywallDue": 1})
        t = "\n".join(U.numbers_screen_lines([other, nb("n", {"savings.paywallDue": 1})]))
        self.assertIn("new B installs left out of these tables: 1", t)
        self.assertIn("installs   1", t)
        self.assertNotIn("installs   2", t)
        self.assertIn("no before / after table", "\n".join(U.numbers_screen_lines([nb("n", {"savings.paywallDue": 1})])))

    def test_streak_path(self):
        S = [nb("n", {"streak.pill.shown": 1}), inst("o", "B", {"streak.pill.shown": 1})]
        self.assertEqual(sorted(g["path"] for g in U.streak_installs(S)), ["B", "new B"])

    def test_new_keys_are_read_and_a_wrong_spelling_is_not(self):
        keys = ["start.freeTime.over", "start.afterBin.over", "start.noBin.hardPrice.shown", "start.later.started", "start.later.done",
                "start.later.resumedAt.notifications", "start.later.resumedAt.subscribe", "onboarding.notifications.timePicked"]
        keys += [f"ads.sent.{n}.{e}" for n in U.AD_NETWORKS for e in ("firstItemInBin", "firstEmptyBin")]
        for k in keys:
            self.assertTrue(U.count_is_read(k, set(), []), k)
        for k in ("start.freetime.over", "start.afterBin.done", "start.noBin.hardPrice.show", "start.later.begun", "start.later.resumedAt.savings",
                  "onboarding.notifications.timepicked"):
            self.assertFalse(U.count_is_read(k, set(), []), k)
        self.assertIn('"start.later.stage"', source_of("usage_report.py"))     # the fact counts as read



class SavingsPathInTheStartTables(unittest.TestCase):
    def test_a_path_screen_counts_as_the_numbers_screen(self):
        for screen in U.SAVINGS_PATH_SCREENS:
            rs = [inst("a", "A", {f"onboarding.screen.{screen}.shown": 1}, app="1.3.15 (1)")]
            rs[0]["counts"].pop("paywall.shown.onboardingEnd")
            self.assertEqual(U.start_stop(rs), "numbers", screen)
        rs = [inst("a", "A", facts={"savingsPath.outcome": "shown"})]
        rs[0]["counts"].pop("paywall.shown.onboardingEnd")
        self.assertEqual(U.start_stop(rs), "numbers")
        rs = [inst("b", "B", {"start.later.started": 1, "onboarding.screen.savingsGoal.shown": 1})]
        rs[0]["counts"].pop("paywall.shown.onboardingEnd")
        self.assertEqual(U.new_b_step(rs), "savings")

    def test_the_path_outcome_wins_over_the_numbers_screen_outcome(self):
        g = U.start_install([inst("a", "A", facts={"savings.outcome": "shown", "savingsPath.outcome": "skip.underTwoTB"})], ASOF)
        self.assertFalse(g["screen"])
        self.assertTrue(g["skip.underTwoTB"])
        g = U.start_install([inst("a", "A", facts={"savings.outcome": "skip.notReady"})], ASOF)
        self.assertTrue(g["skip.notReady"])

if __name__ == "__main__":
    unittest.main()
