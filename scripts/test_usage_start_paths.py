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
import datetime, os, sys, unittest

os.environ.setdefault("CLOUDFULL_TEAM_ID", "TEST")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import usage_report as U  # noqa: E402
from test_usage_onboarding import sess  # noqa: E402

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
    return [int(l[38 + 11 * i:49 + 11 * i].split()[0]) for i in range(6)]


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
        self.assertIn("price at each open (B only): a monthly sale that the keys cannot call trial or paid: A 0, B 1", text(S))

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


class Keys(unittest.TestCase):
    def test_every_new_key_counts_as_read(self):
        keys = [f"start.tip.{t}" for t in U.START_TIPS] + ["start.cleared.shown", "start.cleared.closed", "start.firstFilter.dropped",
                "paywall.shown.eachOpen", "purchase.monthly.from.eachOpen", "purchase.lifetime.from.eachOpen",
                "paywall.dismissed.from.eachOpen", "firstPaid.monthly.from.eachOpen"]
        for k in keys:
            self.assertTrue(U.count_is_read(k, set(), []), k)
        self.assertFalse(U.count_is_read("start.tip.swpie", set(), []))


if __name__ == "__main__":
    unittest.main()
